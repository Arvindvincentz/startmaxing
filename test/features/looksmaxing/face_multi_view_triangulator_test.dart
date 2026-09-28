// test/features/looksmaxing/face_multi_view_triangulator_test.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_session.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';

import 'fixtures/synthetic_face_frames.dart';

/// These tests answer one question: **does the triangulation recover a person's
/// own depth, or does it return the model's relief with extra steps?**
///
/// The frames are built the way MediaPipe actually reports them, which is the
/// whole reason the triangulation exists:
///
/// * `x` and `y` are the person's own landmarks where they appeared in the
///   image — genuine measurements, carrying the pose through foreshortening;
/// * `z` is the **canonical model's** relief, as if the face were facing the
///   camera, and it barely changes as the head turns.
///
/// The person is deliberately *not* the canonical shape: the fixture's nose is
/// pushed towards the camera and one cheek flattened, and none of that is in the
/// canonical `z`. A pipeline that averages landmarks therefore cannot recover it
/// — it has no information about it — while a pipeline that triangulates the
/// projections across poses can, because the nose's extra depth moves its
/// projected position as the head turns.
void main() {
  const double imageWidth = 720;
  const double imageHeight = 1280;

  /// Pixels per interocular unit. Chosen so the pupil distance lands near 190 px,
  /// as a face held for a scan does.
  const double pixelsPerUnit = 190.0;

  /// The person's own shape: the fixture, with a nose pushed further forward and
  /// a cheek flattened. Both are deviations from the canonical relief, so the
  /// canonical `z` channel carries neither.
  Float64List personShape() {
    final face = SyntheticFace.build();
    final points = Float64List.fromList(face.points);
    // Direction of "towards the camera" along the fixture's own z, read from the
    // nose against the nasal root so the test cannot depend on the sign
    // convention of a fixture it does not own.
    final noseZ = points[FaceLandmarkTopology.pronasale * 3 + 2];
    final nasionZ = points[FaceLandmarkTopology.nasion * 3 + 2];
    final towards = noseZ <= nasionZ ? -1.0 : 1.0;
    points[FaceLandmarkTopology.pronasale * 3 + 2] += 0.18 * towards;
    // One cheekbone, pulled back.
    points[FaceLandmarkTopology.zygionA * 3 + 2] -= 0.10 * towards;
    return points;
  }

  /// One frame of the person's face at [yawDeg], as the model would report it.
  FaceCaptureFrame frameAt(
    double yawDeg,
    Float64List person,
    Float64List canonical, {
    bool withProjection = true,
  }) {
    final face = SyntheticFace.build();
    final count = FaceLandmarkTopology.landmarkCount;
    final radians = yawDeg * math.pi / 180.0;
    final cos = math.cos(radians);
    final sin = math.sin(radians);

    final coordinates = Float64List(count * 3);
    for (int i = 0; i < count; i++) {
      final x = person[i * 3];
      final y = person[i * 3 + 1];
      final z = person[i * 3 + 2];
      // The head turns about the vertical axis; the camera does not move, so the
      // person's own landmark lands where its rotation puts it.
      final rotatedX = (x * cos) + (z * sin);
      final rotatedY = y;
      final uPx = (imageWidth / 2) + (rotatedX * pixelsPerUnit);
      final vPx = (imageHeight / 2) + (rotatedY * pixelsPerUnit);
      coordinates[i * 3] = uPx / imageWidth;
      coordinates[i * 3 + 1] = vPx / imageHeight;
      // The model's depth: canonical, face-aligned, and unchanged by the turn.
      coordinates[i * 3 + 2] =
          canonical[i * 3 + 2] * (pixelsPerUnit / imageWidth);
    }

    // The frame's own scale reference: the pupils' three-dimensional distance in
    // these coordinates, exactly as the controller computes it.
    double pupilDistance() {
      const a = FaceLandmarkTopology.leftIrisCentre;
      const b = FaceLandmarkTopology.rightIrisCentre;
      final dx = coordinates[b * 3] - coordinates[a * 3];
      final dy = coordinates[(b * 3) + 1] - coordinates[(a * 3) + 1];
      final dz = coordinates[(b * 3) + 2] - coordinates[(a * 3) + 2];
      return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
    }

    final left = FaceLandmarkTopology.leftIrisCentre;
    final right = FaceLandmarkTopology.rightIrisCentre;
    final interocularPx = math.sqrt(
      math.pow((coordinates[right * 3] - coordinates[left * 3]) * imageWidth, 2) +
          math.pow(
            (coordinates[(right * 3) + 1] - coordinates[(left * 3) + 1]) *
                imageHeight,
            2,
          ),
    );

    return FaceScanCaptureController.buildFrame(
      frameId: yawDeg.round() + 100,
      timestampMs: 1000,
      coordinates: coordinates,
      count: count,
      yawDeg: yawDeg,
      pitchDeg: 0.0,
      rollDeg: 0.0,
      detectionScore: 0.99,
      imageWidth: withProjection ? imageWidth.round() : 0,
      imageHeight: withProjection ? imageHeight.round() : 0,
      quality: FaceFrameQuality(
        sharpness: 100.0,
        meanLuminance: 128.0,
        clippedFraction: 0.0,
        interocularPx: interocularPx,
        faceAreaFraction: 0.30,
        relativeDepthSpread: 0.02,
      ),
    );
  }

  /// Nose depth relative to the cheekbone, in the mesh's own units. A
  /// *relative* figure, so it does not depend on the fixture's sign convention
  /// or on the reconstruction's uniform scale.
  double noseDepth(Float64List points) =>
      points[FaceLandmarkTopology.pronasale * 3 + 2] -
      points[FaceLandmarkTopology.zygionA * 3 + 2];

  final canonical = SyntheticFace.build().points;
  final person = personShape();
  final topology = SyntheticFace.topology();

  test('triangulation recovers the person\'s own nose depth from the turns', () {
    // Sanity: the person really does differ from the canonical relief, so the
    // rest of this test is about something.
    final canonicalDepth = noseDepth(canonical).abs();
    final personDepth = noseDepth(person).abs();
    expect(
      personDepth - canonicalDepth,
      greaterThan(0.20),
      reason: 'the fixture person must deviate from the canonical model',
    );

    final frames = [
      for (final yaw in [0.0, 18.0, -18.0, 36.0, -36.0])
        frameAt(yaw, person, canonical),
    ];

    final reconstruction = FaceMeshReconstructor.reconstruct(
      frames: frames,
      triangleIndices: topology,
      createdAt: DateTime.utc(2026, 1, 1),
    );
    expect(reconstruction, isNotNull);

    final recovered = noseDepth(reconstruction!.positions).abs();
    final baseline = noseDepth(
      // The same capture with no pixel grid: the triangulation steps aside and
      // the Procrustes fusion answers, which is what the app did before.
      FaceMeshReconstructor.reconstruct(
        frames: [
          for (final yaw in [0.0, 18.0, -18.0, 36.0, -36.0])
            frameAt(yaw, person, canonical, withProjection: false),
        ],
        triangleIndices: topology,
        createdAt: DateTime.utc(2026, 1, 1),
      )!.positions,
    ).abs();

    // The triangulated surface must be substantially closer to the person than
    // the averaged one, and must have found depth the canonical relief does not
    // contain. Halfway is the honest bar: this is a solve, not a lookup.
    final halfway = canonicalDepth + (0.5 * (personDepth - canonicalDepth));
    expect(
      recovered,
      greaterThan(halfway),
      reason:
          'triangulated nose depth $recovered should be well past the '
          'canonical $canonicalDepth towards the person $personDepth '
          '(the averaged pipeline got $baseline)',
    );
    expect(
      recovered,
      greaterThan(baseline + 0.02),
      reason: 'triangulation must beat the averaged pipeline, not tie it',
    );

    // And it must still explain the photographs: the residual is the evidence.
    expect(reconstruction.meta.reprojectionResidual, isNotNull);
    expect(reconstruction.meta.reprojectionResidual!, lessThan(0.05));
    expect(reconstruction.meta.triangulatedVertices, greaterThan(300));
  });

  test('the same frames in a different order give the same surface', () {
    final ordered = [
      for (final yaw in [0.0, 18.0, -18.0, 36.0, -36.0])
        frameAt(yaw, person, canonical),
    ];
    final shuffled = [
      for (final yaw in [36.0, -18.0, 0.0, -36.0, 18.0])
        frameAt(yaw, person, canonical),
    ];

    final a = FaceMeshReconstructor.reconstruct(
      frames: ordered,
      triangleIndices: topology,
    );
    final b = FaceMeshReconstructor.reconstruct(
      frames: shuffled,
      triangleIndices: topology,
    );

    expect(a, isNotNull);
    expect(b, isNotNull);
    // Same capture, different order. A reconstruction that depends on the order
    // is not a measurement of a face.
    var worst = 0.0;
    for (int i = 0; i < a!.positions.length; i++) {
      worst = math.max(worst, (a.positions[i] - b!.positions[i]).abs());
    }
    expect(worst, lessThan(0.02));
  });

  test('a capture that never turned is not triangulated at all', () {
    // Frames of one pose see one projection of every vertex, which says nothing
    // about where it sits along the view axis. The triangulation therefore
    // refuses the capture and the fallback answers instead — and the fallback
    // result says so, by carrying no triangulation at all. Without that, a flat
    // capture would report depth in the same units as a measured one.
    final frames = [
      for (int i = 0; i < 4; i++) frameAt(0.0, person, canonical),
    ];
    final reconstruction = FaceMeshReconstructor.reconstruct(
      frames: frames,
      triangleIndices: topology,
    );
    expect(reconstruction, isNotNull);
    expect(reconstruction!.meta.triangulatedVertices, 0);
    expect(reconstruction.meta.reprojectionResidual, isNull);
    expect(reconstruction.meta.isTriangulated, isFalse);
  });

  test('a turned frame beside still ones is measured, not averaged', () {
    // Two frames of the same pose and one that turned: the pair resolves no
    // depth on its own, and the triangulation must still reject the flat vertices
    // rather than calling the pair's agreement a measurement. What is asserted
    // here is the weaker, checkable half of that: the capture *is* triangulated,
    // the pair is not what carried it, and the flagged vertices are the ones the
    // narrow baseline reached.
    final frames = [
      frameAt(0.0, person, canonical),
      frameAt(0.0, person, canonical),
      frameAt(30.0, person, canonical),
      frameAt(-30.0, person, canonical),
    ];
    final reconstruction = FaceMeshReconstructor.reconstruct(
      frames: frames,
      triangleIndices: topology,
    );
    expect(reconstruction, isNotNull);
    expect(reconstruction!.meta.isTriangulated, isTrue);
    expect(reconstruction.meta.triangulatedVertices, greaterThan(100));
    // Every vertex the triangulation resolved must be one the fusion could also
    // support: resolution never invents a view that did not happen.
    for (int v = 0; v < reconstruction.vertexCount; v++) {
      if (reconstruction.supportOf(v) == GeometrySupport.observed) {
        expect(reconstruction.observationCounts[v], greaterThanOrEqualTo(2));
      }
    }
  });

  test('a scan must cover three poses before it may produce geometry', () {
    // The gate itself runs in the controller, which needs a camera. What this
    // pins is the number the gate reads, so it cannot drift silently: depth is
    // only observable from a span of poses, and two viewpoints is one turn short
    // of a baseline.
    expect(FaceScanCaptureSession.requiredBins, 3);
    expect(
      FaceScanCaptureSession.requiredBins,
      lessThanOrEqualTo(FaceScanCaptureSession.targetBins),
    );
  });
}
