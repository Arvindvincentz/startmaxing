// test/features/looksmaxing/face_capture_frame_units_test.dart

// The units the capture controller hands to the reconstruction.
//
// A real scan on a device produced a mesh whose alignment residual read
// 0.0001 interocular units, and the millimetre path would have claimed a pupil
// distance a thousand times too small. The cause was a units mix-up that no
// existing test could see: the model returns x and y normalised to the image
// (irises about 0.2 apart) while `FaceMeshObservation.interocularPx` converts
// that into the image's pixel grid (hundreds of pixels, which is what the size
// gate needs). The `SyntheticFace` fixture is internally consistent — its scale
// reference is measured in its own coordinate units — so fusing it directly
// kept working while the production path divided normalised coordinates by a
// pixel count and shrank every real frame by ~10³.
//
// These tests therefore go through the production frame builder with the two
// figures the device really supplies: normalised coordinates and a pixel
// interocular in the quality record.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_measurement_engine.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_session.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';

import 'fixtures/synthetic_face_frames.dart';

/// A camera stream: 1920x1080 is what a phone hands the face pipeline.
const double _imageWidth = 1920.0;

/// The frame the device's own pipeline would build for a fixture pose.
///
/// The only thing that differs from the fixture's own writer is the quality
/// record: a device fills in the interocular distance in pixels, because that is
/// the grid the size and exposure gates and the depth-based scale estimate work
/// on.
FaceCaptureFrame _deviceFrame(
  FaceCaptureFrame fixture, {
  double imageWidth = _imageWidth,
}) {
  final normalised = fixture.landmarks.scaleReference;
  return FaceScanCaptureController.buildFrame(
    frameId: fixture.frameId,
    timestampMs: fixture.timestampMs,
    coordinates: Float64List.fromList(fixture.landmarks.coordinates),
    count: fixture.landmarks.count,
    yawDeg: fixture.yawDeg,
    pitchDeg: fixture.pitchDeg,
    rollDeg: fixture.rollDeg,
    detectionScore: fixture.detectionScore,
    quality: FaceFrameQuality(
      sharpness: fixture.quality.sharpness,
      meanLuminance: fixture.quality.meanLuminance,
      clippedFraction: fixture.quality.clippedFraction,
      // Normalised distance × image width: the same length of the same face, in
      // the units the image grid uses.
      interocularPx: normalised * imageWidth,
      faceAreaFraction: fixture.quality.faceAreaFraction,
      relativeDepthSpread: fixture.quality.relativeDepthSpread,
    ),
  );
}

SyntheticFace _faceWithSweep() => SyntheticFace.build();

FaceCaptureFrame _fixtureFrame(double yawDeg) => makeFrame(
  face: _faceWithSweep(),
  yawDeg: yawDeg,
  pitchDeg: 0.0,
  rollDeg: 0.0,
  frameId: (yawDeg + 50).round(),
);

List<FaceCaptureFrame> _deviceSweep() => [
  for (final yaw in const [0.0, -20.0, 20.0, -40.0, 40.0]) _deviceFrame(_fixtureFrame(yaw)),
];

void main() {
  group('the capture frame keeps the two lengths apart', () {
    test('the scale reference is the model\'s own length, not the pixel count', () {
      final fixture = _fixtureFrame(0.0);
      final frame = _deviceFrame(fixture);

      // The irises are as far apart in the model's coordinates as they are in
      // the fixture's: a length, not a pixel count.
      expect(frame.landmarks.scaleReference, closeTo(fixture.landmarks.scaleReference, 1e-9));
      expect(frame.landmarks.scaleReference, lessThan(0.5));
      expect(frame.landmarks.scaleReference, greaterThan(0.05));
    });

    test('the quality record carries the pixel figure the gates need', () {
      final frame = _deviceFrame(_fixtureFrame(0.0));

      // ~0.31 of a 1920 px frame is about 600 px: what
      // FaceScanCaptureSession.minimumInterocularPx and the depth-based scale
      // estimate both expect.
      expect(frame.quality.interocularPx, closeTo(0.31 * _imageWidth, 20.0));
      expect(frame.quality.interocularPx, greaterThan(FaceScanCaptureSession.minimumInterocularPx));
    });

    test('a frame too small to resolve is still refused on the pixel figure', () {
      final fixture = _fixtureFrame(0.0);
      final tooFar = FaceScanCaptureController.buildFrame(
        frameId: 1,
        timestampMs: 0,
        coordinates: Float64List.fromList(fixture.landmarks.coordinates),
        count: fixture.landmarks.count,
        yawDeg: 0.0,
        pitchDeg: 0.0,
        rollDeg: 0.0,
        detectionScore: 0.9,
        quality: FaceFrameQuality(
          sharpness: 120.0,
          meanLuminance: 128.0,
          clippedFraction: 0.01,
          interocularPx: 40.0,
          faceAreaFraction: 0.25,
          relativeDepthSpread: 0.02,
        ),
      );

      // The gate reads the pixels, so it still refuses the frame...
      expect(
        FaceScanCaptureSession().consider(tooFar),
        FaceFrameRejection.faceTooSmall,
      );
      // ...while the geometry it would have contributed stays in model units.
      expect(tooFar.landmarks.scaleReference, closeTo(fixture.landmarks.scaleReference, 1e-9));
    });
  });

  group('a fused device capture is in the documented unit', () {
    late FaceReconstruction mesh;

    setUpAll(() {
      final frames = _deviceSweep();
      final reconstruction = FaceMeshReconstructor.reconstruct(
        frames: frames,
        triangleIndices: SyntheticFace.topology(),
      );
      expect(reconstruction, isNotNull);
      mesh = reconstruction!;
    });

    test('the reconstruction is scale-free, as a camera capture must be', () {
      expect(mesh.scale.isAbsolute, isFalse);
      expect(mesh.scale.millimetresPerUnit, isNull);
      // Every pose contributes: the side views carry information a frontal frame
      // cannot, and normalising per frame by the face's own pupil distance is
      // what lets them agree with it.
      expect(mesh.meta.framesUsed, 5);
      expect(mesh.meta.framesDiscarded, 0);
      expect(mesh.meta.binsCovered, greaterThanOrEqualTo(3));
      expect(mesh.meta.yawSpanDeg, greaterThan(70.0));
    });

    test('the pupils are one interocular unit apart in the fused geometry', () {
      const a = FaceLandmarkTopology.leftIrisCentre;
      const b = FaceLandmarkTopology.rightIrisCentre;
      final interocular = mesh.distance(a, b);

      // 1.0 is the documented unit, and the reference is the face's own
      // three-dimensional pupil distance — the same in every frame of the
      // capture — so a sweep across four poses fuses back to it. What must not
      // happen is the geometry arriving in a unit a thousand times smaller.
      expect(interocular, closeTo(1.0, 0.05));
    });

    test('the face is a face-sized number of those units', () {
      const a = FaceLandmarkTopology.leftIrisCentre;
      const b = FaceLandmarkTopology.rightIrisCentre;
      final interocular = mesh.distance(a, b);
      final faceHeight = mesh.distance(
        FaceLandmarkTopology.trichion,
        FaceLandmarkTopology.gnathion,
      );

      // Adult proportions: hairline to chin is about two and a half pupil
      // distances. Asserted as a band because the fixture is not a face model.
      expect(faceHeight / interocular, greaterThan(1.5));
      expect(faceHeight / interocular, lessThan(4.0));
    });

    test('an absolute scale means millimetres per interocular unit', () {
      const a = FaceLandmarkTopology.leftIrisCentre;
      const b = FaceLandmarkTopology.rightIrisCentre;

      final scaled = mesh.withScale(
        const FaceScale(
          isAbsolute: true,
          millimetresPerUnit: 63.0,
          sampleCount: 1000,
          spreadMm: 20.0,
          source: 'lidar-absolute',
          note: 'test scale',
        ),
      );

      // The definition of the unit, exactly.
      expect(scaled.millimetresFor(1.0), closeTo(63.0, 1e-9));

      // And what the depth path would have printed for this face: a pupil
      // distance a person could have. Before the units were fixed this read a
      // fraction of a millimetre, because the mesh's own interocular was a
      // fraction of a unit.
      final interocularMm = scaled.millimetresFor(scaled.distance(a, b));
      expect(interocularMm, isNotNull);
      expect(interocularMm!, greaterThan(50.0));
      expect(interocularMm, lessThan(90.0));
    });

    test('the measurement engine reports that same millimetre figure', () {
      final scaled = mesh.withScale(
        const FaceScale(
          isAbsolute: true,
          millimetresPerUnit: 63.0,
          sampleCount: 1000,
          spreadMm: 20.0,
          source: 'lidar-absolute',
          note: 'test scale',
        ),
      );

      final measured = FaceMeshMeasurementEngine.measure(scaled);
      final absolute = measured.measurements['absolute_scale_measurements'];

      expect(absolute, isNotNull);
      // "63.0 mm between the pupils, ..." — a plausible interocular, from a mesh
      // whose unit the capture had to get right for it to be plausible at all.
      final match = RegExp(r'^([0-9.]+) mm between the pupils')
          .firstMatch(absolute!.value.toString());
      expect(match, isNotNull, reason: 'value was: ${absolute.value}');
      final mm = double.parse(match!.group(1)!);
      expect(mm, greaterThan(50.0));
      expect(mm, lessThan(90.0));
      expect(absolute.source, contains('lidar-absolute'));
    });

    test('a frame from a different camera grid fuses to the same shape', () {
      // The same capture through a 1280 px stream: every pixel figure scales,
      // the model's coordinates do not, and the fused geometry must be
      // identical. A units mix-up is exactly what this catches.
      final otherStream = [
        for (final yaw in const [0.0, -20.0, 20.0, -40.0, 40.0])
          _deviceFrame(_fixtureFrame(yaw), imageWidth: 1280.0),
      ];

      final other = FaceMeshReconstructor.reconstruct(
        frames: otherStream,
        triangleIndices: SyntheticFace.topology(),
      );
      expect(other, isNotNull);

      const a = FaceLandmarkTopology.leftIrisCentre;
      const b = FaceLandmarkTopology.rightIrisCentre;
      expect(
        other!.distance(a, b),
        closeTo(mesh.distance(a, b), 1e-9),
      );
    });
  });
}
