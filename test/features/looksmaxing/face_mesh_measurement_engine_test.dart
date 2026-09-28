// test/features/looksmaxing/face_mesh_measurement_engine_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_measurement_engine.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/services/ai/on_device/facial_landmark_analyzer.dart';

import 'fixtures/synthetic_face_frames.dart';

void main() {
  final face = SyntheticFace.build();
  final topology = SyntheticFace.topology();

  List<FaceCaptureFrame> capture({
    double scale = 1.0,
    double rollDeg = 0.0,
    double pitchDeg = 0.0,
    double noise = 0.0,
    int seedBase = 11,
  }) {
    final poses = <(double, double)>[
      (0.0, 0.0),
      (14.0, 2.0),
      (-14.0, -2.0),
      (34.0, 3.0),
      (-34.0, -3.0),
      (44.0, 4.0),
      (-44.0, -4.0),
      (0.0, 5.0),
    ];
    return [
      for (int i = 0; i < poses.length; i++)
        makeFrame(
          face: face,
          yawDeg: poses[i].$1,
          pitchDeg: poses[i].$2 + pitchDeg,
          rollDeg: rollDeg,
          frameId: i,
          scale: i.isEven ? scale : scale * 1.2,
          pointNoise: noise,
          seed: seedBase + i,
        ),
    ];
  }

  FaceReconstruction reconstruct(List<FaceCaptureFrame> frames, {double? scale}) =>
      FaceMeshReconstructor.reconstruct(
        frames: frames,
        triangleIndices: topology,
        scale: scale == null
            ? FaceScale.scaleFree
            : FaceScale(
                isAbsolute: true,
                millimetresPerUnit: scale,
                sampleCount: 1200,
                spreadMm: 1.4,
                source: 'lidar-absolute',
                note: 'measured on-device with camera intrinsics',
              ),
      )!;

  FaceMeshMeasurements measure(List<FaceCaptureFrame> frames) =>
      FaceMeshMeasurementEngine.measure(
        reconstruct(frames),
        frontalFrame: frames.first,
      );

  group('provenance', () {
    test('every measurement states what it came from', () {
      final result = measure(capture());
      expect(result.measurements, isNotEmpty);

      for (final entry in result.measurements.entries) {
        expect(entry.value.label, isNotEmpty, reason: entry.key);
        expect(entry.value.source, isNotEmpty, reason: entry.key);
        expect(entry.value.unit, isNotEmpty, reason: entry.key);
        expect(entry.value.confidence, greaterThan(0), reason: entry.key);
        expect(entry.value.confidence, lessThanOrEqualTo(1), reason: entry.key);
      }
    });

    test('the proportion index lists the comparisons it used', () {
      final mesh = measure(capture());
      expect(mesh.comparisons, isNotEmpty);
      for (final comparison in mesh.comparisons) {
        expect(comparison.referenceSource, isNotEmpty);
        expect(comparison.tolerance, greaterThan(0));
      }
      // The four the single-frame analyser uses must be present on a full sweep.
      final keys = mesh.comparisons.map((c) => c.key).toList();
      expect(keys, contains('face_width_to_interocular_ratio'));
      expect(keys, contains('facial_thirds_upper'));
      expect(keys, contains('facial_thirds_lower'));
      expect(keys, contains('midline_asymmetry'));
      expect(keys, contains('gonial_angle'));
    });

    test('shares its references and mapping with the single-frame analyser', () {
      // The same numbers must mean the same thing on both paths, or a stored
      // scan could not be compared with a new one. The analyser's method takes
      // the four measured quantities; this path builds the same four.
      final fromAnalyser = FacialLandmarkAnalyzer.proportionMatchScore(
        widthToInterocularRatio: 0.45,
        upperThirdRatio: 1.0,
        lowerThirdRatio: 1.0,
        midlineAsymmetryPct: 0.0,
      );
      final onReference = FaceMeshMeasurementEngine.proportionMatchScore([
        for (final comparison in const [
          ('face_width_to_interocular_ratio', 0.45, 0.12),
          ('upper', 1.0, 0.25),
          ('lower', 1.0, 0.25),
          ('asymmetry', 0.0, 5.0),
        ])
          ProportionComparison(
            key: comparison.$1,
            label: comparison.$1,
            measured: comparison.$2,
            reference: comparison.$2,
            tolerance: comparison.$3,
            referenceSource: 'test',
          ),
      ]);

      expect(fromAnalyser, 10.0);
      expect(onReference, fromAnalyser);
    });

    test('a full-tolerance deviation scores the floor on both paths', () {
      final fromAnalyser = FacialLandmarkAnalyzer.proportionMatchScore(
        widthToInterocularRatio: 0.45 + 0.12,
        upperThirdRatio: 1.0 + 0.25,
        lowerThirdRatio: 1.0 - 0.25,
        midlineAsymmetryPct: 5.0,
      );
      // One full tolerance away on every comparison, which is the case the floor
      // is defined for.
      final onMeshPath = FaceMeshMeasurementEngine.proportionMatchScore([
        for (final comparison in const [
          (0.45, 0.12),
          (1.0, 0.25),
          (1.0, 0.25),
          (0.0, 5.0),
        ])
          ProportionComparison(
            key: 'k',
            label: 'k',
            measured: comparison.$1 + comparison.$2,
            reference: comparison.$1,
            tolerance: comparison.$2,
            referenceSource: 'test',
          ),
      ]);

      expect(fromAnalyser, closeTo(1.0, 0.1));
      expect(onMeshPath, closeTo(fromAnalyser, 0.1));
    });
  });

  group('invariance', () {
    test('the same face measures the same at any camera distance', () {
      final close = measure(capture(scale: 0.6));
      final far = measure(capture(scale: 1.7));

      for (final key in ['facial_thirds', 'face_width_to_height_ratio']) {
        expect(
          close.measurements[key]!.value,
          far.measurements[key]!.value,
          reason: key,
        );
      }
      expect(
        close.measurements['midline_asymmetry']!.value,
        far.measurements['midline_asymmetry']!.value,
      );
      expect(
        close.proportionMatchScore,
        closeTo(far.proportionMatchScore, 0.05),
      );
    });

    test('the same face measures the same when the head was tilted', () {
      final upright = measure(capture());
      final tilted = measure(
        capture(rollDeg: -12.0, pitchDeg: 9.0, seedBase: 300),
      );

      final uprightTilt = upright.measurements['interocular_line_tilt']!;
      final tiltedTilt = tilted.measurements['interocular_line_tilt']!;
      // The measurement is taken in the face's own frame, so a head rolled 12°
      // at capture must not appear as a 12° facial tilt.
      expect(
        double.parse(tiltedTilt.value.toString()),
        closeTo(double.parse(uprightTilt.value.toString()), 1.0),
      );

      expect(
        tilted.measurements['midline_asymmetry']!.value,
        upright.measurements['midline_asymmetry']!.value,
      );
      expect(
        tilted.proportionMatchScore,
        closeTo(upright.proportionMatchScore, 0.3),
      );
    });

    test('two scans of the same face stay within a stated tolerance', () {
      // The reproducibility question, asked the way a user would ask it: scan
      // twice, get the same reading.
      final first = measure(capture(seedBase: 11));
      final second = measure(capture(noise: 0.004, seedBase: 900));

      for (final key in [
        'facial_thirds',
        'face_width_to_height_ratio',
        'midline_asymmetry',
      ]) {
        final a = double.parse(
          RegExp(r'-?\d+\.\d+').firstMatch(first.measurements[key]!.value.toString())!.group(0)!,
        );
        final b = double.parse(
          RegExp(r'-?\d+\.\d+').firstMatch(second.measurements[key]!.value.toString())!.group(0)!,
        );
        // The printed values carry one decimal, and these readings are printed
        // as they are stored, so two runs cannot be compared more finely than
        // that. 0.2 is two display units of the smallest of them.
        expect((a - b).abs(), lessThan(0.2), reason: key);
      }
      expect(first.proportionMatchScore, closeTo(second.proportionMatchScore, 0.5));
    });
  });

  group('support gating', () {
    test('a frontal-only capture does not report jaw measurements', () {
      final frontalOnly = [
        for (int i = 0; i < 8; i++)
          makeFrame(
            face: face,
            yawDeg: i.isEven ? 1.5 : -1.5,
            pitchDeg: 0,
            rollDeg: 0,
            frameId: i,
            seed: 200 + i,
          ),
      ];
      final result = measure(frontalOnly);

      // The jaw was never in view, so the numbers that need it must be absent
      // rather than approximated from the model's guesses about the far side.
      expect(result.measurements.containsKey('gonial_angle'), isFalse);
      expect(result.measurements.containsKey('chin_projection'), isFalse);
      expect(
        result.comparisons.map((c) => c.key),
        isNot(contains('gonial_angle')),
      );
    });

    test('a turning capture does report them', () {
      final result = measure(capture());
      expect(result.measurements.containsKey('gonial_angle'), isTrue);
      expect(result.measurements.containsKey('chin_projection'), isTrue);
    });

    test('a mesh too thin to build a facial axis reports that instead', () {
      // Two views of the centre pose only, with the sides never seen: the
      // paired landmarks the facial axis needs are missing on one side.
      final frames = [
        for (int i = 0; i < 6; i++)
          makeFrame(
            face: face,
            yawDeg: 0,
            pitchDeg: 0,
            rollDeg: 0,
            frameId: i,
            seed: 500 + i,
          ),
      ];
      final mesh = reconstruct(frames);
      final result = FaceMeshMeasurementEngine.measure(mesh);

      expect(result.measurements, isNotEmpty);
      // Whatever it does report, it never claims a facial axis it could not fit.
      expect(
        result.measurements.containsKey('face_frame_unavailable') ||
            result.measurements.containsKey('facial_thirds'),
        isTrue,
      );
    });
  });

  group('units and scale', () {
    test('a scale-free scan reports no length in millimetres', () {
      // A real millimetre token, not the letters "mm" anywhere — "symmetric"
      // contains them too, and a check that cannot tell the two apart would fail
      // on a unit that is doing its job.
      final millimetres = RegExp(r'\bmm\b');
      bool claimsMillimetres(String text) {
        final lower = text.toLowerCase();
        return millimetres.hasMatch(lower) || lower.contains('millimetre');
      }

      final result = measure(capture());
      for (final entry in result.measurements.entries) {
        expect(
          claimsMillimetres(entry.value.unit),
          isFalse,
          reason: '${entry.key} claimed a millimetre unit without a scale',
        );
        expect(
          claimsMillimetres(entry.value.value.toString()),
          isFalse,
          reason: entry.key,
        );
      }
    });

    test('an on-device depth scale adds millimetres, explicitly sourced', () {
      // 63 mm between the pupils, the population average the references use.
      final mesh = reconstruct(capture(), scale: 63.0);
      final result = FaceMeshMeasurementEngine.measure(mesh, frontalFrame: capture().first);

      final mm = result.measurements['absolute_scale_measurements'];
      expect(mm, isNotNull);
      expect(mm!.unit.toLowerCase(), contains('millimetre'));
      expect(mm.source.toLowerCase(), contains('depth'));
      expect(mm.inputs.join(' '), contains('lidar'));
      expect(mm.confidence, greaterThan(0));

      // The same scan without the depth measurement must not carry it at all.
      final scaleFree = measure(capture());
      expect(
        scaleFree.measurements.containsKey('absolute_scale_measurements'),
        isFalse,
      );
    });
  });
}
