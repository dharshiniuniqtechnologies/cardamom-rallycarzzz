import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class YoloDetection {
  final int classId;
  final String className;
  final double confidence;
  final Rect bbox;
  final Uint8List mask; // Binary mask matching original image size

  YoloDetection({
    required this.classId,
    required this.className,
    required this.confidence,
    required this.bbox,
    required this.mask,
  });

  @override
  String toString() {
    return 'YoloDetection(class: $className, conf: ${confidence.toStringAsFixed(2)}, bbox: $bbox)';
  }
}
