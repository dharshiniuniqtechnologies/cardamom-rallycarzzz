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
      _printTensorInfo();
    } catch (e) {
      debugPrint("❌ Error loading YOLO model: $e");
      rethrow;
    }
  }

  void _printTensorInfo() {
    if (_interpreter == null) return;
    final inputs = _interpreter!.getInputTensors();
    final outputs = _interpreter!.getOutputTensors();
    debugPrint("📐 YOLO Inputs (${inputs.length}):");
    for (int i = 0; i < inputs.length; i++) {
      debugPrint("  [$i] ${inputs[i].name} shape=${inputs[i].shape} type=${inputs[i].type}");
    }
    debugPrint("📐 YOLO Outputs (${outputs.length}):");
    for (int i = 0; i < outputs.length; i++) {
      debugPrint("  [$i] ${outputs[i].name} shape=${outputs[i].shape} type=${outputs[i].type}");
    }
  }

  /// Main detection function
  Future<List<YoloDetection>> detect(String imagePath) async {
    if (!isLoaded) await loadModel();
    if (_interpreter == null) {
      debugPrint("❌ Interpreter null, returning empty");
      return [];
    }

    // ── 1. Preprocess ──────────────────────────────────────────────────────────
    final bytes = await File(imagePath).readAsBytes();
    final image = img.decodeImage(bytes);
    if (image == null) {
      debugPrint("❌ Failed to decode image");
      return [];
    }

    final origW = image.width;
    final origH = image.height;
    debugPrint("🖼️ Original image: ${origW}x${origH}");

    // Letterbox resize (keep aspect ratio, pad with gray 114)
    double scale = min(_inputSize / origW, _inputSize / origH);
    int newW = (origW * scale).round();
    int newH = (origH * scale).round();
    final resized = img.copyResize(image, width: newW, height: newH,
        interpolation: img.Interpolation.linear);

    final padded = img.Image(width: _inputSize, height: _inputSize, numChannels: 3);
    img.fill(padded, color: img.ColorRgb8(114, 114, 114));
    img.compositeImage(padded, resized, dstX: 0, dstY: 0);

    // Input shape expected by YOLO: [1, 640, 640, 3] NHWC float32 0..1
    // Build as flat Float32List for efficiency
    final inputFlat = Float32List(_inputSize * _inputSize * 3);
    int idx = 0;
    for (int y = 0; y < _inputSize; y++) {
      for (int x = 0; x < _inputSize; x++) {
        final p = padded.getPixel(x, y);
        inputFlat[idx++] = p.r.toDouble() / 255.0;
        inputFlat[idx++] = p.g.toDouble() / 255.0;
        inputFlat[idx++] = p.b.toDouble() / 255.0;
      }
    }
    // Reshape to [1, 640, 640, 3]
    final input = inputFlat.reshape([1, _inputSize, _inputSize, 3]);

    // ── 2. Find output tensors ─────────────────────────────────────────────────
    final outputTensors = _interpreter!.getOutputTensors();
    debugPrint("🔍 Output tensor count: ${outputTensors.length}");
    for (int i = 0; i < outputTensors.length; i++) {
      debugPrint("  [$i] shape=${outputTensors[i].shape}");
    }

    int detectIdx = -1;
    int protoIdx = -1;
    List<int> detectShape = [];
    List<int> protoShape = [];

    for (int i = 0; i < outputTensors.length; i++) {
      final s = outputTensors[i].shape;
      if (s.length == 3) {
        detectIdx = i;
        detectShape = s;
      } else if (s.length == 4) {
        protoIdx = i;
        protoShape = s;
      }
    }

    if (detectIdx == -1 || protoIdx == -1) {
      debugPrint("❌ Could not find both output tensors. detectIdx=$detectIdx protoIdx=$protoIdx");
      return [];
    }

    debugPrint("✅ detectTensor[$detectIdx] shape=$detectShape");
    debugPrint("✅ protoTensor[$protoIdx] shape=$protoShape");

    // ── 3. Allocate output buffers ─────────────────────────────────────────────
    // outputDetect shape: [1, channels, anchors]  e.g. [1, 38, 8400]
    final int batchD  = detectShape[0];
    final int chanD   = detectShape[1]; // 4+numClass+numMasks = 4+2+32=38
    final int anchors = detectShape[2];

    // Use flat Float32List for speed
    final rawDetect = Float32List(batchD * chanD * anchors);
    final rawProto  = Float32List(
        protoShape[0] * protoShape[1] * protoShape[2] * protoShape[3]);

    // tflite_flutter 0.11 accepts typed arrays
    final outputs = {detectIdx: rawDetect, protoIdx: rawProto};

    // ── 4. Run inference ───────────────────────────────────────────────────────
    final t0 = DateTime.now();
    _interpreter!.runForMultipleInputs([input], outputs);
    final ms = DateTime.now().difference(t0).inMilliseconds;
    debugPrint("⚡ Inference: ${ms}ms");

    // ── 5. Parse detections ────────────────────────────────────────────────────
    // rawDetect is flat [1, chanD, anchors] → index = batch*chanD*anchors + ch*anchors + a
    List<DetectionCandidate> candidates = [];
    int maxScoreAnchors = 0;
    double overallMax = 0;

    for (int a = 0; a < anchors; a++) {
      double maxClassScore = 0.0;
      int bestClassId = -1;
      for (int c = 0; c < _numClasses; c++) {
        final score = rawDetect[0 * chanD * anchors + (4 + c) * anchors + a];
        if (score > maxClassScore) {
          maxClassScore = score;
          bestClassId = c;
        }
      }
      if (maxClassScore > overallMax) {
        overallMax = maxClassScore;
        maxScoreAnchors++;
      }
      if (maxClassScore < 0.25) continue; // confidence threshold

      final cx = rawDetect[0 * chanD * anchors + 0 * anchors + a];
      final cy = rawDetect[0 * chanD * anchors + 1 * anchors + a];
      final bw = rawDetect[0 * chanD * anchors + 2 * anchors + a];
      final bh = rawDetect[0 * chanD * anchors + 3 * anchors + a];

      final maskCoeffs = List<double>.generate(
          _numMasks,
          (m) => rawDetect[0 * chanD * anchors + (4 + _numClasses + m) * anchors + a]);

      candidates.add(DetectionCandidate(
        classId: bestClassId,
        score: maxClassScore,
        box: Rect.fromLTRB(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2),
        maskCoeffs: maskCoeffs,
      ));
    }

    debugPrint("🔎 Raw candidates (before NMS): ${candidates.length}, overallMax=$overallMax");

    // ── 6. NMS ─────────────────────────────────────────────────────────────────
    final nmsResult = _nms(candidates, 0.45);
    debugPrint("✅ After NMS: ${nmsResult.length} detections");
    for (var d in nmsResult) {
      debugPrint("  class=${d.classId == 0 ? 'Cardamom' : 'Coin'} conf=${d.score.toStringAsFixed(3)} box=${d.box}");
    }

    // ── 7. Decode masks ────────────────────────────────────────────────────────
    // protoShape: [1, pH, pW, pC] (NHWC) OR [1, pC, pH, pW] (NCHW)
    final bool isNCHW = protoShape[1] == _numMasks;
    final int pH = isNCHW ? protoShape[2] : protoShape[1];
    final int pW = isNCHW ? protoShape[3] : protoShape[2];
    final int pC = _numMasks;
    debugPrint("🎭 ProtoMask: pH=$pH pW=$pW pC=$pC isNCHW=$isNCHW");

    List<YoloDetection> finalDetections = [];

    for (final det in nmsResult) {
      // Map box from 640-space to proto-space
      final double scaleX = pW / _inputSize;
      final double scaleY = pH / _inputSize;

      final int mX1 = (det.box.left   * scaleX).floor().clamp(0, pW - 1).toInt();
      final int mY1 = (det.box.top    * scaleY).floor().clamp(0, pH - 1).toInt();
      final int mX2 = (det.box.right  * scaleX).ceil().clamp(0, pW - 1).toInt();
      final int mY2 = (det.box.bottom * scaleY).ceil().clamp(0, pH - 1).toInt();

      // Full-resolution mask (same size as original image)
      final Uint8List finalMask = Uint8List(origW * origH);

      for (int py = mY1; py <= mY2; py++) {
        for (int px = mX1; px <= mX2; px++) {
          double protoSum = 0.0;
          for (int c = 0; c < pC; c++) {
            final int flatIdx = isNCHW
                ? (c * pH * pW + py * pW + px)
                : (py * pW * pC + px * pC + c);
            protoSum += rawProto[flatIdx] * det.maskCoeffs[c];
          }
          final double sigmoid = 1.0 / (1.0 + exp(-protoSum));
          if (sigmoid > 0.5) {
            // Scale proto-pixel back to original image space
            final double imgX = px / scaleX / scale;
            final double imgY = py / scaleY / scale;
            final int ox = imgX.round().clamp(0, origW - 1).toInt();
            final int oy = imgY.round().clamp(0, origH - 1).toInt();
            finalMask[oy * origW + ox] = 255;
          }
        }
      }

      // Upscale box coords back to original image
      final origBox = Rect.fromLTRB(
        (det.box.left   / scale).clamp(0, origW.toDouble()),
        (det.box.top    / scale).clamp(0, origH.toDouble()),
        (det.box.right  / scale).clamp(0, origW.toDouble()),
        (det.box.bottom / scale).clamp(0, origH.toDouble()),
      );

      finalDetections.add(YoloDetection(
        classId:   det.classId,
        className: det.classId == 0 ? "Cardamom" : "Coin",
        confidence: det.score,
        bbox:      origBox,
        mask:      finalMask,
      ));
    }

    debugPrint("🎉 Final detections: ${finalDetections.length} "
        "(${finalDetections.where((d) => d.classId == 1).length} coins, "
        "${finalDetections.where((d) => d.classId == 0).length} pods)");
    return finalDetections;
  }

  // ── NMS ─────────────────────────────────────────────────────────────────────
  List<DetectionCandidate> _nms(List<DetectionCandidate> candidates, double iouThreshold) {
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
    final ix1 = max(a.left,   b.left);
    final iy1 = max(a.top,    b.top);
    final ix2 = min(a.right,  b.right);
    final iy2 = min(a.bottom, b.bottom);
    final inter = max(0.0, ix2 - ix1) * max(0.0, iy2 - iy1);
    return inter / (a.width * a.height + b.width * b.height - inter + 1e-6);
  }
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
