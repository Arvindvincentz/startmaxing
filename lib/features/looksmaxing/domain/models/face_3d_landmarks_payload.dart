// lib/features/looksmaxing/domain/models/face_3d_landmarks_payload.dart

import 'dart:convert';

/// Represents a single dense 3D spatial coordinate in MediaPipe canonical space.
class LandmarkPoint3D {
  final int index;
  final double x;
  final double y;
  final double z;
  final double visibility;
  final double presence;

  const LandmarkPoint3D({
    required this.index,
    required this.x,
    required this.y,
    required this.z,
    this.visibility = 1.0,
    this.presence = 1.0,
  });

  factory LandmarkPoint3D.fromJson(Map<String, dynamic> json) {
    return LandmarkPoint3D(
      index: json['index'] as int? ?? 0,
      x: (json['x'] as num?)?.toDouble() ?? 0.0,
      y: (json['y'] as num?)?.toDouble() ?? 0.0,
      z: (json['z'] as num?)?.toDouble() ?? 0.0,
      visibility: (json['visibility'] as num?)?.toDouble() ?? 1.0,
      presence: (json['presence'] as num?)?.toDouble() ?? 1.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'x': x,
    'y': y,
    'z': z,
    'visibility': visibility,
    'presence': presence,
  };
}

/// Dual iris spatial coordinates extracted via refined 478-point mesh.
class IrisLandmarks {
  final LandmarkPoint3D leftIris;
  final LandmarkPoint3D rightIris;
  final double interpupillaryDistance;

  const IrisLandmarks({
    required this.leftIris,
    required this.rightIris,
    required this.interpupillaryDistance,
  });

  factory IrisLandmarks.fromJson(Map<String, dynamic> json) {
    return IrisLandmarks(
      leftIris: LandmarkPoint3D.fromJson(
        (json['left_iris_center'] as Map<String, dynamic>?) ?? {},
      ),
      rightIris: LandmarkPoint3D.fromJson(
        (json['right_iris_center'] as Map<String, dynamic>?) ?? {},
      ),
      interpupillaryDistance:
          (json['interpupillary_distance'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'left_iris_center': leftIris.toJson(),
    'right_iris_center': rightIris.toJson(),
    'interpupillary_distance': interpupillaryDistance,
  };
}

/// Canthal tilt vectors and orientation metrics.
class CanthalTiltMetrics {
  final double leftTiltDeg;
  final double rightTiltDeg;
  final double averageTiltDeg;
  final String orientation;

  const CanthalTiltMetrics({
    required this.leftTiltDeg,
    required this.rightTiltDeg,
    required this.averageTiltDeg,
    required this.orientation,
  });

  factory CanthalTiltMetrics.fromJson(Map<String, dynamic> json) {
    return CanthalTiltMetrics(
      leftTiltDeg: (json['left_tilt_deg'] as num?)?.toDouble() ?? 0.0,
      rightTiltDeg: (json['right_tilt_deg'] as num?)?.toDouble() ?? 0.0,
      averageTiltDeg: (json['average_tilt_deg'] as num?)?.toDouble() ?? 0.0,
      orientation: json['orientation'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'left_tilt_deg': leftTiltDeg,
    'right_tilt_deg': rightTiltDeg,
    'average_tilt_deg': averageTiltDeg,
    'orientation': orientation,
  };
}

/// Gonial angle and mandibular ramus structure.
class JawlineMetrics {
  final double gonialAngleDeg;
  final String idealRange;

  const JawlineMetrics({
    required this.gonialAngleDeg,
    required this.idealRange,
  });

  factory JawlineMetrics.fromJson(Map<String, dynamic> json) {
    return JawlineMetrics(
      // Missing input means the scan did not measure it. A plausible-looking
      // default here (120.0° / "115° - 128°") was indistinguishable from a real
      // measurement once it reached the UI, so absence now stays absent.
      gonialAngleDeg: (json['gonial_angle_deg'] as num?)?.toDouble() ?? 0.0,
      idealRange: json['ideal_range'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'gonial_angle_deg': gonialAngleDeg,
    'ideal_range': idealRange,
  };
}

/// Vertical facial harmony division.
class FacialThirdsMetrics {
  final double upperThirdRatio;
  final double middleThirdRatio;
  final double lowerThirdRatio;
  final String idealRatio;

  const FacialThirdsMetrics({
    required this.upperThirdRatio,
    required this.middleThirdRatio,
    required this.lowerThirdRatio,
    required this.idealRatio,
  });

  factory FacialThirdsMetrics.fromJson(Map<String, dynamic> json) {
    return FacialThirdsMetrics(
      upperThirdRatio: (json['upper_third_ratio'] as num?)?.toDouble() ?? 0.0,
      middleThirdRatio: (json['middle_third_ratio'] as num?)?.toDouble() ?? 0.0,
      lowerThirdRatio: (json['lower_third_ratio'] as num?)?.toDouble() ?? 0.0,
      idealRatio: json['ideal_ratio'] as String? ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'upper_third_ratio': upperThirdRatio,
    'middle_third_ratio': middleThirdRatio,
    'lower_third_ratio': lowerThirdRatio,
    'ideal_ratio': idealRatio,
  };
}

/// Normalized 3D Facial Landmarker Payload for AI evaluation agents.
class Face3dLandmarksPayload {
  final bool success;
  final bool faceDetected;
  final int landmarksCount;
  final List<LandmarkPoint3D> landmarks3D;
  final IrisLandmarks irisLandmarks;
  final CanthalTiltMetrics canthalTilt;
  final JawlineMetrics jawlineMetrics;
  final FacialThirdsMetrics facialThirds;
  final double fwhr;
  final double symmetryScore;

  const Face3dLandmarksPayload({
    required this.success,
    required this.faceDetected,
    required this.landmarksCount,
    required this.landmarks3D,
    required this.irisLandmarks,
    required this.canthalTilt,
    required this.jawlineMetrics,
    required this.facialThirds,
    required this.fwhr,
    required this.symmetryScore,
  });

  factory Face3dLandmarksPayload.fromJson(Map<String, dynamic> json) {
    final rawList = (json['landmarks_3d'] as List<dynamic>?) ?? [];
    final landmarks = rawList
        .map((e) => LandmarkPoint3D.fromJson(e as Map<String, dynamic>))
        .toList();

    return Face3dLandmarksPayload(
      success: json['success'] as bool? ?? false,
      faceDetected: json['face_detected'] as bool? ?? false,
      landmarksCount: json['landmarks_count'] as int? ?? landmarks.length,
      landmarks3D: landmarks,
      irisLandmarks: IrisLandmarks.fromJson(
        (json['iris_landmarks'] as Map<String, dynamic>?) ?? {},
      ),
      canthalTilt: CanthalTiltMetrics.fromJson(
        (json['canthal_tilt'] as Map<String, dynamic>?) ?? {},
      ),
      jawlineMetrics: JawlineMetrics.fromJson(
        (json['jawline_metrics'] as Map<String, dynamic>?) ?? {},
      ),
      facialThirds: FacialThirdsMetrics.fromJson(
        (json['facial_thirds'] as Map<String, dynamic>?) ?? {},
      ),
      fwhr: (json['fwhr'] as num?)?.toDouble() ?? 0.0,
      symmetryScore: (json['symmetry_score'] as num?)?.toDouble() ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'success': success,
    'face_detected': faceDetected,
    'landmarks_count': landmarksCount,
    'landmarks_3d': landmarks3D.map((p) => p.toJson()).toList(),
    'iris_landmarks': irisLandmarks.toJson(),
    'canthal_tilt': canthalTilt.toJson(),
    'jawline_metrics': jawlineMetrics.toJson(),
    'facial_thirds': facialThirds.toJson(),
    'fwhr': fwhr,
    'symmetry_score': symmetryScore,
  };

  String toRawNormalizedJson() => jsonEncode(toJson());
}
