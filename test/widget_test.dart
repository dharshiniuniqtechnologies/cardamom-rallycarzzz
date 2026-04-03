import 'package:flutter_test/flutter_test.dart';
import 'package:cardamom_measurement_app/models/measurement_model.dart';

void main() {
  group('PodMeasurement', () {
    test('toMap returns correct keys', () {
      const pod = PodMeasurement(
        feretDiameterMm: 10.5,
        widthMm: 8.0,
        heightMm: 12.0,
      );
      final map = pod.toMap();
      expect(map['feret_diameter_mm'], 10.5);
      expect(map['width_mm'], 8.0);
      expect(map['height_mm'], 12.0);
    });
  });

  group('MeasurementSession statistics', () {
    final pods = [
      const PodMeasurement(feretDiameterMm: 10.0, widthMm: 7, heightMm: 11),
      const PodMeasurement(feretDiameterMm: 12.0, widthMm: 9, heightMm: 13),
      const PodMeasurement(feretDiameterMm: 8.0,  widthMm: 6, heightMm: 9),
    ];

    final session = MeasurementSession(
      imagePath: '/tmp/test.jpg',
      timestamp: DateTime(2026, 3, 20),
      coinRadiusPx: 50,
      scaleMmPerPx: 0.15,
      pods: pods,
    );

    test('count', () => expect(session.count, 3));
    test('meanDiameter', () => expect(session.meanDiameter, 10.0));
    test('maxDiameter', () => expect(session.maxDiameter, 12.0));
    test('minDiameter', () => expect(session.minDiameter, 8.0));

    test('stdDevDiameter is non-negative', () {
      expect(session.stdDevDiameter, greaterThanOrEqualTo(0));
    });

    test('empty session has zero stats', () {
      final empty = MeasurementSession(
        imagePath: '/tmp/empty.jpg',
        timestamp: DateTime.now(),
        coinRadiusPx: 0,
        scaleMmPerPx: 0,
        pods: [],
      );
      expect(empty.count, 0);
      expect(empty.meanDiameter, 0);
      expect(empty.maxDiameter, 0);
      expect(empty.minDiameter, 0);
      expect(empty.stdDevDiameter, 0);
    });
  });
}
