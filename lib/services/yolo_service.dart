import 'dart:io';

import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';
import '../models/yolo_detection.dart';

class YoloService {
  static final YoloService _instance = YoloService._internal();
  factory YoloService() => _instance;
  YoloService._internal();

  Interpreter? _interpreter;
  final int _inputSize = 640;
  final int _numClasses = 2; // 0=Cardamom, 1=Coin
  final int _numMasks = 32;

  bool get isLoaded => _interpreter != null;

  Future<void> loadModel() async {
    if (_interpreter != null) return;
    try {
      final options = InterpreterOptions()..threads = 4;
      _interpreter = await Interpreter.fromAsset(
        'assets/models/best_float16.tflite',
        options: options,
      );
      debugPrint("✅ YOLOv8-seg model loaded!");
      for (int i = 0; i < _interpreter!.getOutputTensors().length; i++) {
        debugPrint("  [$i] shape=${_interpreter!.getOutputTensors()[i].shape}");
      }
    } catch (e) {
      debugPrint("❌ YOLO load error: $e");
      rethrow;
    }
  }

  Future<List<YoloDetection>> detect(String imagePath) async {
    if (!isLoaded) await loadModel();
    if (_interpreter == null) return [];

    // ── 1. Load & letterbox image ──────────────────────────────────────────────
    final bytes = await File(imagePath).readAsBytes();
    final image = img.decodeImage(bytes);
    if (image == null) return [];

    final int origW = image.width;
    final int origH = image.height;
    debugPrint("🖼️ Image: ${origW}x${origH}");

    // Compute letterbox scale
    final double scale = min(_inputSize / origW, _inputSize / origH);
    final int newW = (origW * scale).round();
    final int newH = (origH * scale).round();

    // Resize and embed in gray-padded 640×640 canvas
    final resized = img.copyResize(image, width: newW, height: newH,
        interpolation: img.Interpolation.linear);
    final padded = img.Image(
        width: _inputSize, height: _inputSize, numChannels: 3);
    img.fill(padded, color: img.ColorRgb8(114, 114, 114));
    img.compositeImage(padded, resized, dstX: 0, dstY: 0);

    // ── 2. Build Float32 input buffer efficiently in a separate isolate ────────
    final inputBuffer = await compute(_buildInputBuffer, padded);
    debugPrint("✅ Input buffer: ${inputBuffer.length} floats");

    // ── 3. Prepare output buffers ──────────────────────────────────────────────
    final outputTensors = _interpreter!.getOutputTensors();
    int detectIdx = -1, protoIdx = -1;
    List<int> detectShape = [], protoShape = [];
    for (int i = 0; i < outputTensors.length; i++) {
      if (outputTensors[i].shape.length == 3) {
        detectIdx = i; detectShape = outputTensors[i].shape;
      } else if (outputTensors[i].shape.length == 4) {
        protoIdx = i; protoShape = outputTensors[i].shape;
      }
    }
    if (detectIdx == -1 || protoIdx == -1) {
      debugPrint("❌ Cannot find output tensors!"); return [];
    }

    final int detectSize = detectShape[0] * detectShape[1] * detectShape[2];
    final int protoSize  = protoShape[0] * protoShape[1] * protoShape[2] * protoShape[3];
    final rawDetect = Float32List(detectSize);
    final rawProto  = Float32List(protoSize);

    // ── 4. Run inference ───────────────────────────────────────────────────────
    final Map<int, Object> outputs = {
      detectIdx: rawDetect.buffer,
      protoIdx:  rawProto.buffer,
    };
    final t0 = DateTime.now();
    _interpreter!.runForMultipleInputs([inputBuffer.buffer], outputs);
    debugPrint("⚡ Inference: ${DateTime.now().difference(t0).inMilliseconds}ms");

    // ── 5. Parse detections ────────────────────────────────────────────────────
    // Output shape: [1, 38, 8400]
    // Channels: [cx, cy, w, h, cls0, cls1, mask0..31]
    // IMPORTANT: coords are NORMALIZED (0..1). Multiply by _inputSize!
    final int anchors = detectShape[2]; // 8400
    double topScore = 0;
    final List<DetectionCandidate> candidates = [];

    for (int a = 0; a < anchors; a++) {
      double bestScore = 0;
      int bestClass = -1;
      for (int c = 0; c < _numClasses; c++) {
        final double s = rawDetect[(4 + c) * anchors + a];
        if (s > bestScore) { bestScore = s; bestClass = c; }
      }
      if (bestScore > topScore) topScore = bestScore;
      if (bestScore < 0.25) continue;

      // Raw coords are NORMALIZED to [0..1] → convert to 640-pixel space
      final double cx = rawDetect[0 * anchors + a] * _inputSize;
      final double cy = rawDetect[1 * anchors + a] * _inputSize;
      final double bw = rawDetect[2 * anchors + a] * _inputSize;
      final double bh = rawDetect[3 * anchors + a] * _inputSize;

      final maskCoeffs = List<double>.generate(
          _numMasks,
          (m) => rawDetect[(4 + _numClasses + m) * anchors + a]);

      candidates.add(DetectionCandidate(
        classId: bestClass,
        score: bestScore,
        box: Rect.fromLTRB(
            cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2),
        maskCoeffs: maskCoeffs,
      ));
    }
    debugPrint("🔎 Candidates: ${candidates.length}  topScore=$topScore");

    // ── 6. NMS per class ───────────────────────────────────────────────────────
    final nmsResult = _nms(candidates, 0.45);
    debugPrint("✅ After NMS: ${nmsResult.length} detections");
    for (final d in nmsResult) {
      debugPrint("  ${d.classId == 0 ? 'Cardamom🌿' : 'Coin🪙'}"
          " conf=${d.score.toStringAsFixed(3)}"
          " box=[${d.box.left.toStringAsFixed(0)},${d.box.top.toStringAsFixed(0)}"
          " → ${d.box.right.toStringAsFixed(0)},${d.box.bottom.toStringAsFixed(0)}]");
    }

    // ── 7. Decode segmentation masks ──────────────────────────────────────────
    // protoShape: [1, pH, pW, pC] = [1, 160, 160, 32]
    final int pH = protoShape[1]; // 160
    final int pW = protoShape[2]; // 160
    final int pC = protoShape[3]; // 32

    final List<YoloDetection> finalDetections = [];

    for (final det in nmsResult) {
      // Map det box (640-space) → original image space (for mask bounds)
      final int imgX1 = (det.box.left   / scale).round().clamp(0, origW - 1).toInt();
      final int imgY1 = (det.box.top    / scale).round().clamp(0, origH - 1).toInt();
      final int imgX2 = (det.box.right  / scale).round().clamp(0, origW - 1).toInt();
      final int imgY2 = (det.box.bottom / scale).round().clamp(0, origH - 1).toInt();

      // Proto scale factors (original px → proto px)
      final double protoScaleX = (pW / _inputSize) * scale;  // origPx → protoPx
      final double protoScaleY = (pH / _inputSize) * scale;

      final Uint8List mask = Uint8List(origW * origH);

      // Reverse-map: for every original image pixel in the bounding box,
      // find its corresponding proto pixel and apply sigmoid threshold
      for (int oy = imgY1; oy <= imgY2; oy++) {
        for (int ox = imgX1; ox <= imgX2; ox++) {
          // Map original pixel → proto pixel
          final int ppx = (ox * protoScaleX).round().clamp(0, pW - 1).toInt();
          final int ppy = (oy * protoScaleY).round().clamp(0, pH - 1).toInt();

          final int base = ppy * pW * pC + ppx * pC;
          double protoSum = 0.0;
          for (int c = 0; c < pC; c++) {
            protoSum += rawProto[base + c] * det.maskCoeffs[c];
          }
          if (1.0 / (1.0 + exp(-protoSum)) > 0.5) {
            mask[oy * origW + ox] = 255;
          }
        }
      }

      final int maskCount = mask.where((v) => v == 255).length;
      debugPrint("  ${det.classId == 0 ? 'Pod' : 'Coin'} "
          "bbox=[${imgX1},${imgY1}→${imgX2},${imgY2}] "
          "maskPixels=$maskCount");

      // Scale bbox to original image space
      final origBox = Rect.fromLTRB(
        imgX1.toDouble(), imgY1.toDouble(),
        imgX2.toDouble(), imgY2.toDouble(),
      );

      finalDetections.add(YoloDetection(
        classId:    det.classId,
        className:  det.classId == 0 ? "Cardamom" : "Coin",
        confidence: det.score,
        bbox:       origBox,
        mask:       mask,
      ));
    }

    debugPrint("🎉 Final: "
        "${finalDetections.where((d) => d.classId == 1).length} coins, "
        "${finalDetections.where((d) => d.classId == 0).length} pods");
    return finalDetections;
  }

  // ── Helpers ──────────────────────────────────────────────────────────────────

  List<DetectionCandidate> _nms(
      List<DetectionCandidate> candidates, double iouThreshold) {
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final List<DetectionCandidate> selected = [];
    for (final c in candidates) {
      bool keep = true;
      for (final s in selected) {
        if (c.classId == s.classId && _iou(c.box, s.box) > iouThreshold) {
          keep = false;
          break;
        }
      }
      if (keep) selected.add(c);
    }
    return selected;
  }

  double _iou(Rect a, Rect b) {
    final double ix1 = max(a.left,   b.left);
    final double iy1 = max(a.top,    b.top);
    final double ix2 = min(a.right,  b.right);
    final double iy2 = min(a.bottom, b.bottom);
    final double inter = max(0.0, ix2 - ix1) * max(0.0, iy2 - iy1);
    return inter / (a.width * a.height + b.width * b.height - inter + 1e-6);
  }
}

/// Run in separate isolate so UI thread stays smooth
Float32List _buildInputBuffer(img.Image padded) {
  const int inputSize = 640;
  final buf = Float32List(inputSize * inputSize * 3);
  int idx = 0;
  for (int y = 0; y < inputSize; y++) {
    for (int x = 0; x < inputSize; x++) {
      final p = padded.getPixel(x, y);
      buf[idx++] = p.r.toDouble() / 255.0;
      buf[idx++] = p.g.toDouble() / 255.0;
      buf[idx++] = p.b.toDouble() / 255.0;
    }
  }
  return buf;
}

class DetectionCandidate {
  final int classId;
  final double score;
  final Rect box;
  final List<double> maskCoeffs;
  DetectionCandidate({
    required this.classId,
    required this.score,
    required this.box,
    required this.maskCoeffs,
  });
}
