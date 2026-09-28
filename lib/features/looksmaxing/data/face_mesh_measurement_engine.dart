// lib/features/looksmaxing/data/face_mesh_measurement_engine.dart

import 'dart:math' as math;

import '../../../services/ai/on_device/facial_landmark_analyzer.dart';
import '../domain/models/face_capture_frame.dart';
import '../domain/models/face_landmark_topology.dart';
import '../domain/models/face_reconstruction.dart';

/// Everything the mesh measurement layer produced for one scan.
class FaceMeshMeasurements {
  /// Measurements in the app's existing provenance format, keyed by name.
  final Map<String, FacialMeasurement> measurements;

  /// Agreement with the documented reference proportions, on the app's 0-10
  /// scale. See [FaceMeshMeasurementEngine.proportionMatchScore].
  final double proportionMatchScore;

  /// Midline symmetry, 0-10, from the reconstructed deviation.
  final double symmetryScore;

  /// Eye-line levelness, 0-10, measured against the face's own midline rather
  /// than the camera's horizon.
  final double? eyeHarmonyScore;

  /// The comparisons the proportion index actually used, so a reader can see
  /// which references were in play for this scan.
  final List<ProportionComparison> comparisons;

  /// The same numbers as [measurements], as plain doubles, keyed the same way
  /// where a key exists. A score that needs a value rather than a sentence reads
  /// them here instead of parsing the printed form.
  final Map<String, double> metrics;

  const FaceMeshMeasurements({
    required this.measurements,
    required this.proportionMatchScore,
    required this.symmetryScore,
    required this.eyeHarmonyScore,
    required this.comparisons,
    this.metrics = const {},
  });
}

/// One measured value against one documented reference.
class ProportionComparison {
  final String key;
  final String label;
  final double measured;
  final double reference;
  final double tolerance;
  final String referenceSource;

  const ProportionComparison({
    required this.key,
    required this.label,
    required this.measured,
    required this.reference,
    required this.tolerance,
    required this.referenceSource,
  });

  /// How far off the reference sat, 0 (on it) to 1 (a full tolerance away).
  double get normalisedDeviation =>
      ((measured - reference).abs() / tolerance).clamp(0.0, 1.0);
}

/// Measures a face from its reconstructed geometry.
///
/// The inputs are the fused mesh and, where a measurement genuinely needs it, the
/// frontal frame's own pixel statistic. Nothing here reads a photograph for shape:
/// the geometry comes from the reconstruction, and every number carries the
/// vertices and the reference it came from, in the same
/// [FacialMeasurement] record the app already displays.
///
/// Two properties are worth stating because they are what make a rating
/// comparable between scans:
///
/// * every length is in **scale-free units** — one interocular distance — so
///   holding the phone closer cannot move a score;
/// * every angle and every lateral reading is taken in the reconstruction's own
///   [FaceFrame], so tilting the head at capture cannot either.
///
/// Serialization note: this class never emits a millimetre figure. The one path
/// that could is [FaceScale] with `isAbsolute`, which only an on-device depth
/// measurement with camera intrinsics can produce, and even then the millimetre
/// value is reported as a separate, explicitly sourced measurement.
class FaceMeshMeasurementEngine {
  FaceMeshMeasurementEngine._();

  /// Tolerance for midline asymmetry, in percent of the interocular distance,
  /// at which a face reads as fully asymmetric. Same value as the frontal
  /// analyser so the two paths score alike.
  static const double asymmetryTolerancePct = 6.0;

  /// Tolerance for eye-line tilt, in degrees, at which a face reads as fully
  /// tilted. Same value as the frontal analyser.
  static const double tiltToleranceDeg = 4.0;

  /// Measures [mesh].
  ///
  /// [frontalFrame] is optional and used only for the two quantities that are
  /// properties of the capture rather than of the face: the head pose at the
  /// moment of the frontal shot, and the cheek luminance statistic.
  /// [cheekLuminanceStdDev] is passed through unchanged from the frontal photo
  /// analysis because it is a photo statistic, and is labelled as one.
  static FaceMeshMeasurements measure(
    FaceReconstruction mesh, {
    FaceCaptureFrame? frontalFrame,
    double? cheekLuminanceStdDev,
  }) {
    final frame = FaceFrame.from(mesh);
    final measurements = <FacialMeasurement>[];

    final interocular = _interocular(mesh);
    final metrics = <String, double>{};

    if (frame != null && interocular != null) {
      _measureFace(frame, mesh, interocular, metrics);
    }
    _measureCapture(mesh, frontalFrame, metrics);

    final midlineAsymmetryPct = metrics['midline_asymmetry_pct'];
    final eyeTiltDeg = metrics['eye_line_tilt_deg'];

    final symmetryScore = midlineAsymmetryPct == null
        ? null
        : _score(1.0 - (midlineAsymmetryPct / asymmetryTolerancePct).clamp(0.0, 1.0));
    final eyeHarmonyScore = eyeTiltDeg == null
        ? null
        : _score(1.0 - (eyeTiltDeg.abs() / tiltToleranceDeg).clamp(0.0, 1.0));

    final comparisons = _comparisons(metrics);
    final proportionScore = proportionMatchScore(comparisons);

    if (frame == null) {
      measurements.add(
        const FacialMeasurement(
          key: 'face_frame_unavailable',
          label: 'Facial axis',
          value: 'not available',
          unit: '',
          source:
              'the reconstruction did not observe the midline and paired '
              'landmarks the facial axis is built from',
          inputs: [],
          confidence: 1.0,
        ),
      );
    }

    measurements
      ..addAll(_geometryMeasurements(mesh, metrics, interocular))
      ..addAll(_scoreMeasurements(metrics, comparisons));

    final absoluteScale = _absoluteScaleMeasurement(mesh);
    if (absoluteScale != null) measurements.add(absoluteScale);

    if (cheekLuminanceStdDev != null) {
      measurements.add(
        FacialMeasurement(
          key: 'cheek_luminance_std_dev',
          label: 'Cheek luminance deviation',
          value: cheekLuminanceStdDev.toStringAsFixed(1),
          unit: 'std dev of 0-255 luminance',
          source: 'frontal photo, cheek patches (a photo statistic, not a '
              'property of the face)',
          inputs: [
            'measured on the frontal capture frame, the same way the '
                'single-frame analyser measures it',
          ],
          confidence: 0.75,
        ),
      );
    }

    return FaceMeshMeasurements(
      measurements: {for (final m in measurements) m.key: m},
      proportionMatchScore: proportionScore,
      symmetryScore: symmetryScore ?? proportionScore,
      eyeHarmonyScore: eyeHarmonyScore,
      comparisons: comparisons,
      metrics: metrics,
    );
  }

  /// Millimetre distances, when — and only when — a depth measurement on the
  /// device established an absolute scale.
  ///
  /// Everything else this engine reports is a multiple of the interocular
  /// distance. This is the only measurement that leaves that system, and it does
  /// so because a camera and a depth sensor together supply the missing piece: a
  /// real distance with camera intrinsics. On any device without that, this method
  /// returns null and no millimetre figure appears anywhere.
  static FacialMeasurement? _absoluteScaleMeasurement(FaceReconstruction mesh) {
    final scale = mesh.scale;
    if (!scale.isAbsolute || scale.millimetresPerUnit == null) return null;

    final interocular = _interocular(mesh);
    if (interocular == null) return null;
    final interocularMm = mesh.millimetresFor(interocular);
    if (interocularMm == null) return null;

    const zygionA = FaceLandmarkTopology.zygionA;
    const zygionB = FaceLandmarkTopology.zygionB;
    final zygionsObserved =
        mesh.supportOf(zygionA) != GeometrySupport.unobserved &&
        mesh.supportOf(zygionB) != GeometrySupport.unobserved;
    final faceHeight = (mesh.y(FaceLandmarkTopology.trichion) -
            mesh.y(FaceLandmarkTopology.gnathion))
        .abs();
    final faceHeightMm = mesh.millimetresFor(faceHeight);

    return FacialMeasurement(
      key: 'absolute_scale_measurements',
      label: 'Measured distances',
      value: '${interocularMm.toStringAsFixed(1)} mm between the pupils'
          '${zygionsObserved ? ', ${mesh.millimetresFor(mesh.distance(zygionA, zygionB))!.toStringAsFixed(1)} mm cheekbone breadth' : ''}'
          '${faceHeightMm != null ? ', ${faceHeightMm.toStringAsFixed(1)} mm face height' : ''}',
      unit: 'millimetres (only reported because the device measured depth)',
      source:
          '${scale.source} · depth with camera intrinsics (${scale.sampleCount} '
          'samples, ${scale.spreadMm.toStringAsFixed(1)} mm spread)',
      inputs: [
        'scale: ${scale.millimetresPerUnit!.toStringAsFixed(3)} mm per '
            'interocular unit, from lidar-absolute depth',
        scale.note,
        'every ratio above is unaffected: they are scale-free by construction',
      ],
      confidence: 0.72,
    );
  }

  /// The interocular distance of the reconstruction, in scale-free units.
  ///
  /// By construction the reconstruction is normalised so this is 1.0, but it is
  /// read back from the mesh rather than assumed, so a mesh that arrived with
  /// different normalisation cannot silently distort every ratio below.
  static double? _interocular(FaceReconstruction mesh) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (mesh.supportOf(a) == GeometrySupport.unobserved) return null;
    if (mesh.supportOf(b) == GeometrySupport.unobserved) return null;
    final distance = mesh.distance(a, b);
    return distance < 1e-6 ? null : distance;
  }

  /// Face-proportion measurements, in the reconstruction's own frame.
  static void _measureFace(
    FaceFrame frame,
    FaceReconstruction mesh,
    double interocular,
    Map<String, double> metrics,
  ) {
    // --- Vertical thirds -----------------------------------------------------
    // The boundary between the upper and the middle third is the **pupil line**,
    // which is the boundary the single-frame analyser has always used: ML Kit
    // exposes no brow contour, so that path falls back to the eye line on every
    // scan it has ever measured. Using the same boundary is what makes a score
    // from the reconstruction mean the same thing as a score already stored
    // against a photo. The model's brow-ridge landmarks are read as well, and the
    // third they would give is reported beside the number, but they are not what
    // the score rests on.
    final trichion = frame.vertical(mesh, FaceLandmarkTopology.trichion);
    final gnathion = frame.vertical(mesh, FaceLandmarkTopology.gnathion);
    final subnasale = frame.vertical(mesh, FaceLandmarkTopology.subnasale);

    final eyeLine = _pupilLineVertical(frame, mesh);
    var browSum = 0.0;
    var browCount = 0;
    for (final index in FaceLandmarkTopology.browLineIndices) {
      if (mesh.supportOf(index) == GeometrySupport.unobserved) continue;
      browSum += frame.vertical(mesh, index);
      browCount++;
    }
    final browRidge = browCount > 0 ? browSum / browCount : null;
    final thirdBoundary = eyeLine ?? browRidge;

    if (browRidge != null) {
      final ridgeMiddle = (subnasale - browRidge).abs();
      if (ridgeMiddle > 1e-6) {
        metrics['brow_ridge_upper_third_ratio'] =
            (browRidge - trichion).abs() / ridgeMiddle;
      }
    }
    metrics['thirds_from_pupil_line'] = eyeLine == null ? 0.0 : 1.0;

    if (thirdBoundary != null) {
      final upper = (thirdBoundary - trichion).abs();
      final middle = (subnasale - thirdBoundary).abs();
      final lower = (gnathion - subnasale).abs();
      final safeMiddle = middle > 1e-6 ? middle : null;
      if (safeMiddle != null) {
        metrics['upper_third_ratio'] = upper / safeMiddle;
        metrics['lower_third_ratio'] = lower / safeMiddle;
        metrics['thirds_middle'] = middle;
        metrics['thirds_upper'] = upper;
        metrics['thirds_lower'] = lower;
      }
    }

    // --- Widths --------------------------------------------------------------
    const zygionA = FaceLandmarkTopology.zygionA;
    const zygionB = FaceLandmarkTopology.zygionB;
    final zygionsObserved =
        mesh.supportOf(zygionA) != GeometrySupport.unobserved &&
        mesh.supportOf(zygionB) != GeometrySupport.unobserved;
    if (zygionsObserved) {
      final bizygomatic = mesh.distance(zygionA, zygionB);
      if (interocular > 0) {
        metrics['width_to_interocular'] = bizygomatic / interocular;
      }
      final height = (trichion - gnathion).abs();
      if (height > 1e-6) {
        metrics['width_to_height'] = bizygomatic / height;
      }
    }

    // --- Eye line against the face's own midline -----------------------------
    // Measured in the face frame, so a head tilted at capture cannot move it:
    // this is the face's asymmetry, not the photograph's.
    final pupilLine = _eyeLineTilt(frame, mesh);
    if (pupilLine != null) metrics['eye_line_tilt_deg'] = pupilLine;

    // --- Midline asymmetry ---------------------------------------------------
    final asymmetry = _midlineAsymmetry(frame, mesh, interocular);
    if (asymmetry != null) metrics['midline_asymmetry_pct'] = asymmetry;

    // --- Bilateral deviation in three dimensions -----------------------------
    final bilateral = _bilateralAsymmetry(frame, mesh, interocular);
    if (bilateral != null) metrics['bilateral_asymmetry_3d'] = bilateral;

    // --- Jaw ----------------------------------------------------------------
    final gonialA = _gonialAngles(
      mesh,
      frame,
      ramus: FaceLandmarkTopology.ramusA,
      gonion: FaceLandmarkTopology.gonionA,
      body: FaceLandmarkTopology.mandibularBodyA,
    );
    final gonialB = _gonialAngles(
      mesh,
      frame,
      ramus: FaceLandmarkTopology.ramusB,
      gonion: FaceLandmarkTopology.gonionB,
      body: FaceLandmarkTopology.mandibularBodyB,
    );
    for (final entry in [('a', gonialA), ('b', gonialB)]) {
      if (entry.$2 == null) continue;
      metrics['gonial_angle_side_${entry.$1}_deg'] = entry.$2!.$1;
    }
    final gonialValues = [gonialA, gonialB]
        .whereType<(double, double)>()
        .toList();
    if (gonialValues.isNotEmpty) {
      metrics['gonial_angle_deg'] = gonialValues
              .map((value) => value.$1)
              .reduce((a, b) => a + b) /
          gonialValues.length;
      metrics['gonial_angle_3d_deg'] = gonialValues
              .map((value) => value.$2)
              .reduce((a, b) => a + b) /
          gonialValues.length;
    }

    if (zygionsObserved &&
        mesh.supportOf(FaceLandmarkTopology.gonionA) != GeometrySupport.unobserved &&
        mesh.supportOf(FaceLandmarkTopology.gonionB) != GeometrySupport.unobserved) {
      final bizygomatic = mesh.distance(zygionA, zygionB);
      if (bizygomatic > 1e-6) {
        metrics['mandible_to_cheekbone'] =
            mesh.distance(FaceLandmarkTopology.gonionA,
                FaceLandmarkTopology.gonionB) /
            bizygomatic;
      }
    }

    // --- Profile projections -------------------------------------------------
    // Against the face's own eye-and-nose-base plane, in interocular units.
    //
    // Gated on the capture having actually turned: forward projection is the one
    // axis a frontal view flattens, so a scan that never left the centre pose can
    // report a difference between two points along that axis while measuring
    // little more than the model's own prior. Off-axis views are what make it a
    // measurement, and the gate is what stops a frontal-only scan from producing
    // a confident-looking number for it.
    if (_hasAngularSpread(mesh)) {
      final chinProjection = FaceFrame.distanceFromPlane(
        mesh,
        planeA: FaceLandmarkTopology.endocanthionA,
        planeB: FaceLandmarkTopology.endocanthionB,
        planeC: FaceLandmarkTopology.subnasale,
        point: FaceLandmarkTopology.pogonion,
      );
      if (chinProjection != null) {
        metrics['chin_projection'] = chinProjection / interocular;
      }
      final nasalProjection = FaceFrame.distanceFromPlane(
        mesh,
        planeA: FaceLandmarkTopology.endocanthionA,
        planeB: FaceLandmarkTopology.endocanthionB,
        planeC: FaceLandmarkTopology.subnasale,
        point: FaceLandmarkTopology.pronasale,
      );
      if (nasalProjection != null) {
        metrics['nasal_projection'] = nasalProjection / interocular;
      }
    }
  }

  /// Where the forward-axis numbers in this surface came from, in one sentence.
  ///
  /// This is the distinction the plan turns on. A triangulated surface's depth
  /// was solved from where each landmark actually appeared as the head turned; an
  /// averaged one inherited the landmark model's own relief. Both can look like a
  /// face, and only one of them is a measurement of this person, so any number
  /// that depends on depth says which it rests on.
  static String _depthProvenance(FaceReconstruction mesh) {
    final meta = mesh.meta;
    if (meta.isTriangulated) {
      final residual = meta.reprojectionResidual;
      return 'depth triangulated across ${meta.binsCovered} '
          '${meta.binsCovered == 1 ? 'pose' : 'poses'} spanning '
          '${meta.yawSpanDeg.toStringAsFixed(0)}° of turn '
          '(${meta.triangulatedVertices} of ${mesh.vertexCount} vertices '
          'solved'
          '${residual == null ? '' : ', reprojection residual '
              '${residual.toStringAsFixed(4)} interocular units'})';
    }
    return 'depth averaged across views (version ${meta.algorithmVersion} '
        'geometry): the pose spread is real, but the surface was not '
        'triangulated, so this number rests on the landmark model\'s own relief';
  }

  /// Whether the capture turned enough to measure the forward axis.
  ///
  /// Two pose bins and at least 25° of yaw between them: enough that the same
  /// surface was seen from two different directions, which is the minimum a
  /// depth-along-the-view-axis measurement needs.
  static bool _hasAngularSpread(FaceReconstruction mesh) =>
      mesh.meta.binsCovered >= 2 && mesh.meta.yawSpanDeg >= 25.0;

  /// Angle of the pupil line relative to the face's own lateral axis.
  static double? _eyeLineTilt(FaceFrame frame, FaceReconstruction mesh) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (mesh.supportOf(a) == GeometrySupport.unobserved) return null;
    if (mesh.supportOf(b) == GeometrySupport.unobserved) return null;

    // Read image-left to image-right, the same rule the zygion pair is read by:
    // the model's numbering is the mesh's, not the image's, and the frame's
    // lateral axis runs towards image-left. Taking the difference in the model's
    // index order would read a perfectly level eye line as 180° out — a number
    // that looks like a fault in the face while being nothing but a naming
    // convention.
    final (left, right) = frame.lateral(mesh, a) <= frame.lateral(mesh, b)
        ? (a, b)
        : (b, a);
    final lateral = frame.lateral(mesh, right) - frame.lateral(mesh, left);
    final vertical = frame.vertical(mesh, right) - frame.vertical(mesh, left);
    if (lateral.abs() < 1e-6 && vertical.abs() < 1e-6) return null;
    return math.atan2(vertical, lateral) * 180.0 / math.pi;
  }

  /// Mean paired-landmark deviation from the facial midline, as a percentage of
  /// the interocular distance.
  ///
  /// The midline's own offset is estimated from the pairs themselves rather than
  /// assumed to pass through the origin, so a reconstruction centred slightly off
  /// the true midline does not read as asymmetry.
  static double? _midlineAsymmetry(
    FaceFrame frame,
    FaceReconstruction mesh,
    double interocular,
  ) {
    final usable = <(double, double)>[];
    var midlineSum = 0.0;
    for (final pair in FaceLandmarkTopology.symmetryPairs) {
      final a = pair[0];
      final b = pair[1];
      if (mesh.supportOf(a) == GeometrySupport.unobserved) continue;
      if (mesh.supportOf(b) == GeometrySupport.unobserved) continue;
      final lateralA = frame.lateral(mesh, a);
      final lateralB = frame.lateral(mesh, b);
      usable.add((lateralA, lateralB));
      midlineSum += (lateralA + lateralB) / 2.0;
    }
    if (usable.length < 4) return null;

    final midline = midlineSum / usable.length;
    var deviationSum = 0.0;
    for (final pair in usable) {
      final offsetA = (pair.$1 - midline).abs();
      final offsetB = (pair.$2 - midline).abs();
      deviationSum += (offsetA - offsetB).abs();
    }
    return (deviationSum / usable.length / interocular * 100.0).clamp(0.0, 100.0);
  }

  /// Mean distance between each paired landmark and the mirror image of its
  /// opposite number, in interocular units.
  ///
  /// The midline asymmetry above only sees lateral offsets. This one reflects the
  /// opposite side through the midline plane and compares all three coordinates,
  /// so a mouth corner that sits higher, or a cheekbone set further back, shows up
  /// too. Both are reported because they answer different questions and neither
  /// is a substitute for the other.
  static double? _bilateralAsymmetry(
    FaceFrame frame,
    FaceReconstruction mesh,
    double interocular,
  ) {
    var sum = 0.0;
    var count = 0;
    for (final pair in FaceLandmarkTopology.symmetryPairs) {
      final a = pair[0];
      final b = pair[1];
      if (mesh.supportOf(a) == GeometrySupport.unobserved) continue;
      if (mesh.supportOf(b) == GeometrySupport.unobserved) continue;

      // Mirror B through the midline plane: its lateral coordinate flips sign.
      final lateralB = -frame.lateral(mesh, b);
      final lateralA = frame.lateral(mesh, a);
      final verticalDelta = frame.vertical(mesh, a) - frame.vertical(mesh, b);
      final forwardDelta = frame.forward(mesh, a) - frame.forward(mesh, b);
      sum += math.sqrt(
        math.pow(lateralA - lateralB, 2) +
            math.pow(verticalDelta, 2) +
            math.pow(forwardDelta, 2),
      );
      count++;
    }
    if (count < 4) return null;
    return sum / count / interocular;
  }

  /// The angle at the mandibular angle, as (the measurement, the raw 3D angle).
  ///
  /// The upper arm of this angle runs towards the mandibular condyle, which is not
  /// a visible landmark — the server expresses the same caveat and lowers its
  /// confidence accordingly — so the model's ramus point stands in for it. That
  /// makes the angle an approximation even on a good reconstruction, which is
  /// exactly what the returned measurement's source and confidence say.
  ///
  /// The number compared against the reference range (115° - 128°) is the
  /// **radiographic** gonial angle: the ramus's posterior border against the
  /// mandible's inferior border on a lateral projection, which is how the
  /// measurement every reference quotes was taken. A raw three-dimensional angle
  /// at the gonion is not that number — it also carries how far the two rami
  /// flare apart, which reads several degrees more obtuse on the same mandible.
  /// The lateral component is therefore projected out before the comparison, and
  /// the unprojected angle is returned beside it so nothing is hidden.
  static (double, double)? _gonialAngles(
    FaceReconstruction mesh,
    FaceFrame frame, {
    required int ramus,
    required int gonion,
    required int body,
  }) {
    for (final index in [ramus, gonion, body]) {
      if (mesh.supportOf(index) == GeometrySupport.unobserved) return null;
    }
    final v1 = (
      mesh.x(ramus) - mesh.x(gonion),
      mesh.y(ramus) - mesh.y(gonion),
      mesh.z(ramus) - mesh.z(gonion),
    );
    final v2 = (
      mesh.x(body) - mesh.x(gonion),
      mesh.y(body) - mesh.y(gonion),
      mesh.z(body) - mesh.z(gonion),
    );
    final threeDimensional = _angleBetween(v1, v2);
    if (threeDimensional == null) return null;

    final lateral1 =
        (v1.$1 * frame.ux) + (v1.$2 * frame.uy) + (v1.$3 * frame.uz);
    final lateral2 =
        (v2.$1 * frame.ux) + (v2.$2 * frame.uy) + (v2.$3 * frame.uz);
    final flat1 = (
      v1.$1 - (lateral1 * frame.ux),
      v1.$2 - (lateral1 * frame.uy),
      v1.$3 - (lateral1 * frame.uz),
    );
    final flat2 = (
      v2.$1 - (lateral2 * frame.ux),
      v2.$2 - (lateral2 * frame.uy),
      v2.$3 - (lateral2 * frame.uz),
    );
    final projected = _angleBetween(flat1, flat2);
    return (projected ?? threeDimensional, threeDimensional);
  }

  /// Angle between two vectors in degrees, or null when either has no length.
  static double? _angleBetween(
    (double, double, double) a,
    (double, double, double) b,
  ) {
    final lengthA = math.sqrt((a.$1 * a.$1) + (a.$2 * a.$2) + (a.$3 * a.$3));
    final lengthB = math.sqrt((b.$1 * b.$1) + (b.$2 * b.$2) + (b.$3 * b.$3));
    if (lengthA < 1e-9 || lengthB < 1e-6) return null;
    final cosine = ((a.$1 * b.$1) + (a.$2 * b.$2) + (a.$3 * b.$3)) /
        (lengthA * lengthB);
    return math.acos(cosine.clamp(-1.0, 1.0)) * 180.0 / math.pi;
  }

  /// The pupil line's position along the face's own vertical axis, or null when
  /// the iris centres were not reconstructed.
  static double? _pupilLineVertical(FaceFrame frame, FaceReconstruction mesh) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (mesh.supportOf(a) == GeometrySupport.unobserved) return null;
    if (mesh.supportOf(b) == GeometrySupport.unobserved) return null;
    return (frame.vertical(mesh, a) + frame.vertical(mesh, b)) / 2.0;
  }

  /// Capture-level measurements: what the scan itself was, rather than what the
  /// face is.
  static void _measureCapture(
    FaceReconstruction mesh,
    FaceCaptureFrame? frontalFrame,
    Map<String, double> metrics,
  ) {
    if (frontalFrame == null) return;
    metrics['frontal_yaw_deg'] = frontalFrame.yawDeg;
    metrics['frontal_pitch_deg'] = frontalFrame.pitchDeg;
    metrics['frontal_roll_deg'] = frontalFrame.rollDeg;
  }

  /// Builds the measurement records the review screen renders.
  static List<FacialMeasurement> _geometryMeasurements(
    FaceReconstruction mesh,
    Map<String, double> metrics,
    double? interocular,
  ) {
    final result = <FacialMeasurement>[];

    void add({
      required String key,
      required String label,
      required Object? value,
      required String unit,
      required String source,
      required List<String> inputs,
      required double confidence,
    }) {
      if (value == null) return;
      result.add(
        FacialMeasurement(
          key: key,
          label: label,
          value: value,
          unit: unit,
          source: source,
          inputs: inputs,
          confidence: confidence,
        ),
      );
    }

    final upper = metrics['upper_third_ratio'];
    final lower = metrics['lower_third_ratio'];
    if (upper != null && lower != null) {
      add(
        key: 'facial_thirds',
        label: 'Vertical facial thirds',
        value:
            '${upper.toStringAsFixed(2)} : 1.00 : ${lower.toStringAsFixed(2)}',
        unit: 'ratio (upper : mid : lower, mid normalised to 1.00)',
        source: metrics['thirds_from_pupil_line'] == 1.0
            ? 'reconstructed geometry: trichion, eye line and subnasale '
                'projected on the face\'s own vertical axis — the eye line '
                '(the pupil centres on the mesh) is the boundary the '
                'single-frame analyser uses, since it has no brow contour to '
                'use instead'
            : 'reconstructed geometry: trichion, brow-ridge landmarks and '
                'subnasale projected on the face\'s own vertical axis (the '
                'pupil line was not reconstructed)',
        inputs: [
          'upper ${metrics['thirds_upper']!.toStringAsFixed(3)}, mid '
              '${metrics['thirds_middle']!.toStringAsFixed(3)}, lower '
              '${metrics['thirds_lower']!.toStringAsFixed(3)} '
              '(interocular units)',
          if (metrics['brow_ridge_upper_third_ratio'] != null)
            'the brow ridge instead would give '
                '${metrics['brow_ridge_upper_third_ratio']!.toStringAsFixed(2)} '
                'for the upper third (reported, not scored: the canon divides at '
                'the eyebrow, the analyser at the eye line)',
        ],
        confidence: 0.72,
      );
    }

    final widthToHeight = metrics['width_to_height'];
    if (widthToHeight != null) {
      add(
        key: 'face_width_to_height_ratio',
        label: 'Face width to height (fWHR)',
        value: widthToHeight.toStringAsFixed(2),
        unit: 'ratio (interocular units, scale-free)',
        source: 'reconstructed geometry: cheekbone width over trichion-to-chin '
            'height',
        inputs: ['not rotated into any camera frame; measured on the mesh'],
        confidence: 0.74,
      );
    }

    final widthToInterocular = metrics['width_to_interocular'];
    if (widthToInterocular != null) {
      add(
        key: 'face_width_to_interocular_ratio',
        label: 'Bizygomatic proxy ÷ interocular',
        value: widthToInterocular.toStringAsFixed(2),
        unit: '× interocular distance',
        source: 'reconstructed geometry: zygion pair over pupil centres',
        inputs: ['both ends are mesh vertices, not projections'],
        confidence: 0.76,
      );
    }

    final eyeTilt = metrics['eye_line_tilt_deg'];
    if (eyeTilt != null) {
      add(
        key: 'interocular_line_tilt',
        label: 'Eye line vs facial midline',
        value: eyeTilt.toStringAsFixed(1),
        unit: 'degrees',
        source:
            'angle of the pupil line against the face\'s own lateral axis, '
            'measured on the mesh — roll-free, so holding the head tilted at '
            'capture does not move it',
        inputs: ['iris centres 468 and 473 of the reconstruction'],
        confidence: 0.76,
      );
    }

    final asymmetry = metrics['midline_asymmetry_pct'];
    if (asymmetry != null) {
      add(
        key: 'midline_asymmetry',
        label: 'Midline asymmetry',
        value: asymmetry.toStringAsFixed(1),
        unit: '% of interocular distance (lower is more symmetric)',
        source: 'paired landmarks against the facial midline, on the mesh',
        inputs: [
          'midline offset estimated from the pairs themselves, not assumed',
        ],
        confidence: 0.70,
      );
    }

    final bilateral = metrics['bilateral_asymmetry_3d'];
    if (bilateral != null) {
      add(
        key: 'bilateral_asymmetry_3d',
        label: 'Bilateral asymmetry (3D)',
        value: bilateral.toStringAsFixed(3),
        unit: '× interocular distance (lower is more symmetric)',
        source:
            'each paired landmark against the mirror image of its opposite '
            'number across the midline plane, in all three axes',
        inputs: [
          'catches what a lateral-only reading cannot: one mouth corner higher, '
              'one cheekbone set further back',
        ],
        confidence: 0.66,
      );
    }

    final gonial = metrics['gonial_angle_deg'];
    if (gonial != null) {
      final sideA = metrics['gonial_angle_side_a_deg'];
      final sideB = metrics['gonial_angle_side_b_deg'];
      add(
        key: 'gonial_angle',
        label: 'Gonial angle',
        value: gonial.toStringAsFixed(1),
        unit: 'degrees (reference range 115° - 128°, as measured on a lateral '
            'projection)',
        source:
            'mandibular ramus to mandibular body at the gonion, from the '
            'reconstructed geometry in the face\'s own sagittal plane; the '
            'mandibular condyle is not a visible landmark and the model\'s ramus '
            'point stands in for it',
        inputs: [
          if (sideA != null) 'side a ${sideA.toStringAsFixed(1)}°',
          if (sideB != null) 'side b ${sideB.toStringAsFixed(1)}°',
          if (sideA == null || sideB == null)
            'only one side was reconstructed, so this is a single-side reading',
          if (metrics['gonial_angle_3d_deg'] != null)
            'the same angle unprojected reads '
                '${metrics['gonial_angle_3d_deg']!.toStringAsFixed(1)}°, the '
                'extra coming from how far the two rami flare apart — that part '
                'is not in the radiographic reference',
          'projected out of the lateral axis, as the radiographic measurement is',
          'sides are the mesh\'s own index groups, not an anatomical claim',
        ],
        // The server uses 0.62 for the same estimate for the same reason.
        confidence: 0.62,
      );
    }

    final mandible = metrics['mandible_to_cheekbone'];
    if (mandible != null) {
      add(
        key: 'mandible_to_cheekbone_ratio',
        label: 'Mandible to cheekbone',
        value: mandible.toStringAsFixed(2),
        unit: 'ratio (bigonial ÷ bizygomatic)',
        source: 'reconstructed geometry: gonion pair over zygion pair',
        inputs: [
          'reported only: the project\'s stated reference for this ratio '
              '(0.78 - 0.85) is an aesthetic ideal, not a population average, '
              'so it is deliberately not scored',
        ],
        confidence: 0.66,
      );
    }

    final chinProjection = metrics['chin_projection'];
    if (chinProjection != null) {
      add(
        key: 'chin_projection',
        label: 'Chin projection',
        value: chinProjection.toStringAsFixed(3),
        unit: '× interocular distance, from the eye-and-nose-base plane',
        source:
            'pogonion against the plane through the inner eye corners and the '
            'nasal base, on the reconstruction; '
            '${_depthProvenance(mesh)}',
        inputs: [
          'a frontal-only capture cannot measure this: the axis it measures is '
              'the one a single view flattens',
        ],
        confidence: 0.60,
      );
    }

    final nasalProjection = metrics['nasal_projection'];
    if (nasalProjection != null) {
      add(
        key: 'nasal_projection',
        label: 'Nasal projection',
        value: nasalProjection.toStringAsFixed(3),
        unit: '× interocular distance, from the same plane',
        source: 'pronasale against the eye-and-nose-base plane; '
            '${_depthProvenance(mesh)}',
        inputs: const ['measured on the reconstruction, not on a photo'],
        confidence: 0.62,
      );
    }

    // --- What the capture was, and whether to trust it ------------------------
    final yaw = metrics['frontal_yaw_deg'];
    add(
      key: 'head_pose',
      label: 'Head pose at the frontal capture',
      value: yaw == null
          ? 'not recorded'
          : 'yaw ${yaw.toStringAsFixed(1)}°, '
              'pitch ${metrics['frontal_pitch_deg']!.toStringAsFixed(1)}°, '
              'roll ${metrics['frontal_roll_deg']!.toStringAsFixed(1)}°',
      unit: 'degrees',
      source: 'the model\'s pose estimate for the frontal frame',
      inputs: ['the measurements above are not taken in this frame'],
      confidence: 0.80,
    );

    add(
      key: 'reconstruction_quality',
      label: 'Reconstruction quality',
      value:
          '${mesh.meta.observedVertices} observed · '
          '${mesh.meta.weakVertices} single-view · '
          '${mesh.meta.unobservedVertices} not seen',
      unit: 'vertices of ${mesh.vertexCount}',
      source:
          '${mesh.meta.framesUsed} frames across ${mesh.meta.binsCovered} pose '
          'bins spanning ${mesh.meta.yawSpanDeg.toStringAsFixed(0)}°',
      inputs: [
        'alignment residual '
            '${mesh.meta.residualRms.toStringAsFixed(4)} interocular units',
        if (mesh.meta.splitHalfRms != null)
          'split-half agreement '
              '${mesh.meta.splitHalfRms!.toStringAsFixed(4)} interocular units '
              '(two independent halves of the capture)',
        'scale: ${mesh.scale.source} — ${mesh.scale.note}',
      ],
      // Not a score: how much of the face was actually measured.
      confidence: 1.0,
    );

    if (interocular != null) {
      add(
        key: 'interocular_reference',
        label: 'Interocular reference',
        value: interocular.toStringAsFixed(4),
        unit: 'interocular units (the unit every length above is in)',
        source: 'pupil centres of the reconstruction',
        inputs: [
          'every length in this scan is expressed as a multiple of this '
              'distance, so no number here depends on the camera distance',
        ],
        confidence: 0.78,
      );
    }

    return result;
  }

  /// Puts the headline scores into the same map, so the review screen's
  /// provenance panel explains the numbers the gauges show.
  static List<FacialMeasurement> _scoreMeasurements(
    Map<String, double> metrics,
    List<ProportionComparison> comparisons,
  ) {
    return [
      FacialMeasurement(
        key: 'proportion_match',
        label: 'Agreement with reference proportions',
        value: proportionMatchScore(comparisons).toStringAsFixed(1),
        unit: '0-10 index (not an attractiveness rating)',
        source:
            'each measured proportion against its documented reference, '
            'divided by a stated tolerance and averaged',
        inputs: [
          for (final comparison in comparisons)
            '${comparison.label}: measured '
                '${comparison.measured.toStringAsFixed(2)} against '
                '${comparison.reference} ± ${comparison.tolerance} '
                '(${comparison.referenceSource})',
        ],
        confidence: 0.68,
      ),
    ];
  }

  /// The comparisons this scan had the support to make.
  ///
  /// The first four are the ones the single-frame analyser already uses, with the
  /// same references and tolerances, so a score from this path means the same
  /// thing as a score from that one. The gonial angle joins them only when the
  /// reconstruction actually saw the jaw — a scan that never turned cannot, and a
  /// comparison that cannot be made is left out rather than made badly.
  static List<ProportionComparison> _comparisons(Map<String, double> metrics) {
    final comparisons = <ProportionComparison>[];

    final widthToInterocular = metrics['width_to_interocular'];
    if (widthToInterocular != null && widthToInterocular > 1e-6) {
      comparisons.add(
        ProportionComparison(
          key: 'face_width_to_interocular_ratio',
          label: 'Inter-pupillary distance against bizygomatic breadth',
          // The reference is written as IPD ÷ bizygomatic breadth (~63 mm over
          // ~140 mm), because that is the ratio the population figure is quoted
          // as. The measurement is its reciprocal, since a width reads as
          // "the cheekbones are 2.2 pupils apart". Comparing the reciprocal
          // against 0.45 would put every face a full tolerance out and hold the
          // whole score down for no measured reason, so the comparison is taken
          // in the reference's own form.
          measured: 1.0 / widthToInterocular,
          reference: 0.45,
          tolerance: 0.12,
          referenceSource:
              'adult population averages: mean IPD ~63 mm against mean '
              'bizygomatic breadth ~140 mm (the comparison inverts the '
              'reported breadth ratio to that form)',
        ),
      );
    }

    final upper = metrics['upper_third_ratio'];
    if (upper != null) {
      comparisons.add(
        ProportionComparison(
          key: 'facial_thirds_upper',
          label: 'Upper vertical third',
          measured: upper,
          reference: 1.0,
          tolerance: 0.25,
          referenceSource: 'neoclassical canon, 1:1:1 between hairline, brow, '
              'nasal base and chin',
        ),
      );
    }

    final lower = metrics['lower_third_ratio'];
    if (lower != null) {
      comparisons.add(
        ProportionComparison(
          key: 'facial_thirds_lower',
          label: 'Lower vertical third',
          measured: lower,
          reference: 1.0,
          tolerance: 0.25,
          referenceSource: 'the same canon; the middle third is the normaliser',
        ),
      );
    }

    final asymmetry = metrics['midline_asymmetry_pct'];
    if (asymmetry != null) {
      comparisons.add(
        ProportionComparison(
          key: 'midline_asymmetry',
          label: 'Midline asymmetry',
          measured: asymmetry,
          reference: 0.0,
          tolerance: 5.0,
          referenceSource: 'a perfectly symmetric face measures 0%',
        ),
      );
    }

    final gonial = metrics['gonial_angle_deg'];
    if (gonial != null) {
      comparisons.add(
        ProportionComparison(
          key: 'gonial_angle',
          label: 'Gonial angle',
          measured: gonial,
          reference: 121.5,
          tolerance: 6.5,
          referenceSource:
              'the reference range this project already states for the '
              'mandibular angle, 115° - 128°',
        ),
      );
    }

    return comparisons;
  }

  /// The proportion index, on the app's 0-10 scale.
  ///
  /// **What this is:** for each proportion the scan could measure, how far it sat
  /// from a documented reference, divided by a stated tolerance, averaged and
  /// turned into an agreement figure. Higher means closer to the references.
  ///
  /// **What this is not:** an attractiveness rating. The references are population
  /// averages and the classical canon, not values derived from any labelled dataset
  /// of "good" faces, and nothing here claims that sitting at the average is
  /// desirable.
  static double proportionMatchScore(List<ProportionComparison> comparisons) {
    if (comparisons.isEmpty) return 1.0;
    var total = 0.0;
    for (final comparison in comparisons) {
      total += comparison.normalisedDeviation;
    }
    return _score(1.0 - (total / comparisons.length));
  }

  /// Maps a 0-1 agreement fraction onto the app's 1.0-10.0 rating scale.
  ///
  /// Linear and open-ended downward, exactly as the single-frame analyser maps it,
  /// so a score from either path sits on the same scale.
  static double _score(double fraction) {
    final clamped = fraction.clamp(0.0, 1.0);
    return double.parse(
      (1.0 + (clamped * 9.0)).clamp(1.0, 10.0).toStringAsFixed(1),
    );
  }
}
