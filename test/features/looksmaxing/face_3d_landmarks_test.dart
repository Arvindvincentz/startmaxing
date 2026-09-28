import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_3d_landmarks_payload.dart';

void main() {
  group('Face3dLandmarksPayload Tests', () {
    test('Correctly deserializes and serializes dense 478 3D landmarks and biometrics', () {
      final dummyLandmarks = List.generate(
        478,
        (i) => {
          'index': i,
          'x': 0.5 + (i * 0.0001),
          'y': 0.5 - (i * 0.0001),
          'z': 0.01 * (i % 5),
          'visibility': 1.0,
          'presence': 1.0,
        },
      );

      final jsonMap = {
        'success': true,
        'face_detected': true,
        'landmarks_count': 478,
        'landmarks_3d': dummyLandmarks,
        'iris_landmarks': {
          'left_iris_center': {'index': 468, 'x': 0.421, 'y': 0.432, 'z': 0.012},
          'right_iris_center': {'index': 473, 'x': 0.574, 'y': 0.429, 'z': 0.006},
          'interpupillary_distance': 0.153,
        },
        'canthal_tilt': {
          'left_tilt_deg': 1.2,
          'right_tilt_deg': 2.0,
          'average_tilt_deg': 1.6,
          'orientation': 'neutral',
        },
        'jawline_metrics': {
          'gonial_angle_deg': 122.5,
          'ideal_range': '115° - 128°',
        },
        'facial_thirds': {
          'upper_third_ratio': 0.33,
          'middle_third_ratio': 0.34,
          'lower_third_ratio': 0.33,
          'ideal_ratio': '0.33 : 0.33 : 0.33',
        },
        'fwhr': 1.68,
        'symmetry_score': 89.2,
      };

      final payload = Face3dLandmarksPayload.fromJson(jsonMap);

      expect(payload.success, isTrue);
      expect(payload.faceDetected, isTrue);
      expect(payload.landmarksCount, 478);
      expect(payload.landmarks3D.length, 478);
      expect(payload.irisLandmarks.leftIris.index, 468);
      expect(payload.irisLandmarks.rightIris.index, 473);
      expect(payload.irisLandmarks.interpupillaryDistance, 0.153);
      expect(payload.canthalTilt.averageTiltDeg, 1.6);
      expect(payload.jawlineMetrics.gonialAngleDeg, 122.5);
      expect(payload.facialThirds.middleThirdRatio, 0.34);
      expect(payload.fwhr, 1.68);
      expect(payload.symmetryScore, 89.2);

      final reEncoded = payload.toJson();
      expect(reEncoded['landmarks_count'], 478);
      expect((reEncoded['landmarks_3d'] as List).length, 478);
    });
  });
}
