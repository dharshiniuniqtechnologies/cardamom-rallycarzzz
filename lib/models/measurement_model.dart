import 'dart:math';

/// Data model for a single cardamom pod measurement.
class PodMeasurement {
  final double feretDiameterMm; // Length
  final double widthMm;
  final double heightMm;

  const PodMeasurement({
    required this.feretDiameterMm,
    required this.widthMm,
    required this.heightMm,
  });

  /// The physical width of a cardamom pod dictates its grade class.
  String get grade {
    if (widthMm >= 7.5) return 'A';
    if (widthMm >= 6.5) return 'B';
    if (widthMm >= 5.5) return 'C';
    return 'D';
  }

  Map<String, dynamic> toMap() => {
        'feret_diameter_mm': feretDiameterMm,
        'width_mm': widthMm,
        'height_mm': heightMm,
      };
}

/// A representative quality level assigned to a batch of analyzed cardamoms.
enum QualityDecision {
  premium('Premium Quality Batch', 0xFF4CAF50),
  standard('Standard Quality Batch', 0xFFFFA726),
  low('Low Quality Batch', 0xFFEF5350);

  final String label;
  final int colorHex;
  const QualityDecision(this.label, this.colorHex);
}

/// Data model for one full measurement session (one photo → N pods).
class MeasurementSession {
  final int? id;
  final String imagePath;
  final String? annotatedImagePath;
  final DateTime timestamp;
  final double coinRadiusPx;
  final double scaleMmPerPx;
  final List<PodMeasurement> pods;

  const MeasurementSession({
    this.id,
    required this.imagePath,
    this.annotatedImagePath,
    required this.timestamp,
    required this.coinRadiusPx,
    required this.scaleMmPerPx,
    required this.pods,
  });

  // ── Derived statistics ──────────────────────────────────────────────────────
  int get count => pods.length;

  // Diameter stats
  double get meanDiameter =>
      pods.isEmpty ? 0 : pods.map((p) => p.feretDiameterMm).reduce((a, b) => a + b) / pods.length;
  double get maxDiameter =>
      pods.isEmpty ? 0 : pods.map((p) => p.feretDiameterMm).reduce((a, b) => max(a, b));
  double get minDiameter =>
      pods.isEmpty ? 0 : pods.map((p) => p.feretDiameterMm).reduce((a, b) => min(a, b));

  // Width stats (which dictate grading)
  double get meanWidth =>
      pods.isEmpty ? 0 : pods.map((p) => p.widthMm).reduce((a, b) => a + b) / pods.length;
  double get maxWidth =>
      pods.isEmpty ? 0 : pods.map((p) => p.widthMm).reduce((a, b) => max(a, b));
  double get minWidth =>
      pods.isEmpty ? 0 : pods.map((p) => p.widthMm).reduce((a, b) => min(a, b));

  double get stdDevDiameter {
    if (pods.length < 2) return 0;
    final mean = meanDiameter;
    final variance = pods.map((p) => pow(p.feretDiameterMm - mean, 2)).reduce((a, b) => a + b) / pods.length;
    return variance == 0 ? 0 : variance > 0 ? sqrt(variance) : 0;
  }

  // ── Grading Distributions ──────────────────────────────────────────────────
  Map<String, int> get gradeDistribution {
    final dist = {'A': 0, 'B': 0, 'C': 0, 'D': 0};
    for (final p in pods) {
      if (dist.containsKey(p.grade)) {
        dist[p.grade] = (dist[p.grade] ?? 0) + 1;
      }
    }
    return dist;
  }

  /// Calculates percentage distribution map for rendering charts
  Map<String, double> get gradePercentages {
    if (count == 0) return {'A': 0, 'B': 0, 'C': 0, 'D': 0};
    final dist = gradeDistribution;
    return {
      'A': (dist['A']! / count) * 100,
      'B': (dist['B']! / count) * 100,
      'C': (dist['C']! / count) * 100,
      'D': (dist['D']! / count) * 100,
    };
  }

  QualityDecision get qualityDecision {
    if (pods.isEmpty) return QualityDecision.low;
    final aPlusBCount = gradeDistribution['A']! + gradeDistribution['B']!;
    final percentage = (aPlusBCount / count) * 100;
    
    if (percentage >= 70) return QualityDecision.premium;
    if (percentage >= 50) return QualityDecision.standard;
    return QualityDecision.low;
  }

  Map<String, dynamic> toMap() => {
        'image_path': imagePath,
        'annotated_image_path': annotatedImagePath,
        'timestamp': timestamp.toIso8601String(),
        'coin_radius_px': coinRadiusPx,
        'scale_mm_per_px': scaleMmPerPx,
        'pod_count': count,
        'mean_diameter_mm': meanDiameter,
        'max_diameter_mm': maxDiameter,
        'min_diameter_mm': minDiameter,
      };

  factory MeasurementSession.fromMap(Map<String, dynamic> map, List<PodMeasurement> pods) {
    return MeasurementSession(
      id: map['id'] as int?,
      imagePath: map['image_path'] as String,
      annotatedImagePath: map['annotated_image_path'] as String?,
      timestamp: DateTime.parse(map['timestamp'] as String),
      coinRadiusPx: (map['coin_radius_px'] as num).toDouble(),
      scaleMmPerPx: (map['scale_mm_per_px'] as num).toDouble(),
      pods: pods,
    );
  }
}
