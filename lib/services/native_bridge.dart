import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import '../models/measurement_model.dart';

// ── FFI type definitions ─────────────────────────────────────────────────────

typedef _GetVersionC    = Pointer<Utf8> Function();
typedef _GetVersionDart = Pointer<Utf8> Function();

typedef _BlurScoreC    = Double Function(Pointer<Uint8>, Int32, Int32);
typedef _BlurScoreDart = double Function(Pointer<Uint8>, int, int);

typedef _LumC    = Double Function(Pointer<Uint8>, Int32, Int32);
typedef _LumDart = double Function(Pointer<Uint8>, int, int);

typedef _MeasureC    = Pointer<Utf8> Function(Pointer<Uint8>, Int32, Int32, Double, Pointer<Utf8>);
typedef _MeasureDart = Pointer<Utf8> Function(Pointer<Uint8>, int, int, double, Pointer<Utf8>);

typedef _MeasureYoloC = Pointer<Utf8> Function(Pointer<Uint8>, Int32, Int32, Pointer<Uint8>, Pointer<Int32>, Int32, Double, Pointer<Utf8>);
typedef _MeasureYoloDart = Pointer<Utf8> Function(Pointer<Uint8>, int, int, Pointer<Uint8>, Pointer<Int32>, int, double, Pointer<Utf8>);

// ── NativeBridge ─────────────────────────────────────────────────────────────

class NativeBridge {
  static final NativeBridge _instance = NativeBridge._internal();
  factory NativeBridge() => _instance;

  late final DynamicLibrary _lib;

  // Bound functions
  late final _GetVersionDart  _getVersion;
  late final _BlurScoreDart   _blurScore;
  late final _LumDart         _luminance;
  late final _MeasureDart     _measure;
  late final _MeasureYoloDart _measureYolo;

  NativeBridge._internal() {
    if (!Platform.isAndroid) {
      throw UnsupportedError('NativeBridge only runs on Android.');
    }
    _lib = DynamicLibrary.open('libopencv_engine.so');
    _getVersion = _lib.lookupFunction<_GetVersionC, _GetVersionDart>('getOpenCVVersion');
    _blurScore  = _lib.lookupFunction<_BlurScoreC, _BlurScoreDart>('computeBlurScore');
    _luminance  = _lib.lookupFunction<_LumC,       _LumDart>('computeMeanLuminance');
    _measure    = _lib.lookupFunction<_MeasureC,   _MeasureDart>('measureCardamoms');
    _measureYolo= _lib.lookupFunction<_MeasureYoloC, _MeasureYoloDart>('measureFromDetections');
  }

  /// Returns OpenCV version string (connectivity test).
  String getOpenCVVersion() => _getVersion().toDartString();

  /// Blur score: Laplacian variance. Values < 100 are considered blurry.
  Future<double> computeBlurScore(String imagePath) async {
    final (pixels, w, h) = await _loadRgba(imagePath);
    final ptr = _toNativeUint8(pixels);
    try {
      return _blurScore(ptr, w, h);
    } finally {
      malloc.free(ptr);
    }
  }

  /// Mean luminance (0–255). < 60 or > 220 → bad lighting.
  Future<double> computeLuminance(String imagePath) async {
    final (pixels, w, h) = await _loadRgba(imagePath);
    final ptr = _toNativeUint8(pixels);
    try {
      return _luminance(ptr, w, h);
    } finally {
      malloc.free(ptr);
    }
  }

  /// Full measurement pipeline. Returns a [MeasurementSession] without DB id.
  ///
  /// [coinDiameterMm] – known diameter of the reference coin in mm.
  ///   Indian 5-rupee coin  ≈ 23.0 mm
  ///   Indian 1-rupee coin  ≈ 25.0 mm
  Future<MeasurementSession> measureCardamoms({
    required String imagePath,
    double coinDiameterMm = 27.0,
    String? outPath,
  }) async {
    final (pixels, w, h) = await _loadRgba(imagePath);
    final ptr = _toNativeUint8(pixels);
    final outPathPtr = (outPath ?? '').toNativeUtf8();

    try {
      final resultPtr = _measure(ptr, w, h, coinDiameterMm, outPathPtr);
      final raw = resultPtr.toDartString();
      return _parseResult(raw, imagePath, outPath);
    } finally {
      malloc.free(ptr);
      malloc.free(outPathPtr);
    }
  }

  /// Full measurement pipeline using YOLO masks.
  /// Accepts pre-loaded RGBA pixels to avoid re-reading a temp file.
  Future<MeasurementSession> measureFromYolo({
    required String imagePath,
    required Uint8List labelMask,
    required List<int> classIds,
    required int numDetections,
    required Uint8List rgbaPixels,
    required int imageWidth,
    required int imageHeight,
    double coinDiameterMm = 27.0,
    String? outPath,
  }) async {
    final ptrImage = _toNativeUint8(rgbaPixels);
    final ptrLabel = _toNativeUint8(labelMask);

    // Convert class IDs list to native Int32 array
    final ptrClass = malloc.allocate<Int32>(classIds.length * 4);
    for (int i = 0; i < classIds.length; i++) {
      ptrClass[i] = classIds[i];
    }

    final outPathPtr = (outPath ?? '').toNativeUtf8();

    try {
      final resultPtr = _measureYolo(
          ptrImage, imageWidth, imageHeight,
          ptrLabel, ptrClass, numDetections,
          coinDiameterMm, outPathPtr);
      final raw = resultPtr.toDartString();
      return _parseResult(raw, imagePath, outPath);
    } finally {
      malloc.free(ptrImage);
      malloc.free(ptrLabel);
      malloc.free(ptrClass);
      malloc.free(outPathPtr);
    }
  }

  // ── Helpers ────────────────────────────────────────────────────────────────

  /// Decode image file to RGBA bytes using the `image` package (pure Dart).
  Future<(Uint8List, int, int)> _loadRgba(String path) async {
    final bytes = await File(path).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw Exception('Failed to decode image: $path');
    // Ensure RGBA by explicitly extracting bytes in RGBA order (avoids stride mismatch)
    final rgbaBytes = decoded.getBytes(order: img.ChannelOrder.rgba);
    return (rgbaBytes, decoded.width, decoded.height);
  }

  Pointer<Uint8> _toNativeUint8(Uint8List data) {
    final ptr = malloc.allocate<Uint8>(data.length);
    ptr.asTypedList(data.length).setAll(0, data);
    return ptr;
  }

  /// Parse the semicolon-delimited result string returned by C++.
  MeasurementSession _parseResult(String raw, String imagePath, String? outPath) {
    if (raw.startsWith('error=')) {
      throw Exception('CV Engine error: ${raw.substring(6)}');
    }

    final kv = <String, String>{};
    for (final pair in raw.split(';')) {
      final idx = pair.indexOf('=');
      if (idx < 0) continue;
      kv[pair.substring(0, idx)] = pair.substring(idx + 1);
    }

    double d(String key) => double.tryParse(kv[key] ?? '') ?? 0.0;
    int    i(String key) => int.tryParse(kv[key] ?? '') ?? 0;

    List<double> csv(String key) {
      final s = kv[key] ?? '';
      if (s.isEmpty) return [];
      return s.split(',').map((e) => double.tryParse(e) ?? 0.0).toList();
    }

    final diameters = csv('diameters');
    final widths    = csv('widths');
    final heights   = csv('heights');
    final count     = i('count');

    final pods = List<PodMeasurement>.generate(count, (idx) {
      return PodMeasurement(
        feretDiameterMm: idx < diameters.length ? diameters[idx] : 0,
        widthMm:         idx < widths.length    ? widths[idx]    : 0,
        heightMm:        idx < heights.length   ? heights[idx]   : 0,
      );
    });

    return MeasurementSession(
      imagePath:    imagePath,
      annotatedImagePath: outPath,
      timestamp:    DateTime.now(),
      coinRadiusPx: d('coin_radius_px'),
      scaleMmPerPx: d('scale_mm_per_px'),
      pods:         pods,
    );
  }
}
