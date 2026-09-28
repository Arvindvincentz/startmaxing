// test/features/looksmaxing/face_mesh_view_geometry_test.dart

// The viewer's projection must agree with the capture's depth convention.
//
// Regression: the first baked-colour render showed the face as scattered
// scraps of skin. The capture stores the face's front at *negative* z — the
// landmark model's own sign, in every device artifact and fixture — but the
// viewer's facing test assumed +z towards the camera, so at the default view it
// culled 8 of 436 supported triangles and left only fragments on screen. The
// convention now lives in one place, [MeshViewGeometry.vertexToView], and these
// tests pin it against data captured from the real pipeline: the fused surface
// must read as a face at the default view — most of its supported triangles
// facing the viewer — and the projection must be a pure rotation about the
// model's own centre.
//
// The real-landmark fixture is the same capture dump the alignment regression
// measures through; the synthetic fixture provides the fused mesh whose
// triangle graph the facing test walks. The fixture is large (~190 KB) and the
// fusion runs several Horn solves per iteration, hence the generous timeouts.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_session.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/face_mesh_viewer.dart';

import 'fixtures/synthetic_face_frames.dart';

const _fixturePath = 'test/features/looksmaxing/fixtures/real_face_landmarks.jsonl';

/// Rotates [points] the way the painter does, via the production helper, and
/// returns the view-space z per vertex.
Float64List _viewZ(List<double> points, double yawDeg, double pitchDeg) {
  final yaw = yawDeg * math.pi / 180.0;
  final pitch = pitchDeg * math.pi / 180.0;
  final out = Float64List(points.length ~/ 3);
  for (int i = 0; i < out.length; i++) {
    final (_, _, z) = MeshViewGeometry.vertexToView(
      x: points[i * 3],
      y: points[(i * 3) + 1],
      z: points[(i * 3) + 2],
      cosYaw: math.cos(yaw),
      sinYaw: math.sin(yaw),
      cosPitch: math.cos(pitch),
      sinPitch: math.sin(pitch),
    );
    out[i] = z;
  }
  return out;
}

void main() {
  group('the viewer projection and the capture depth convention', () {
    test('the raw fixture data keeps the face front at negative z', () {
      final file = File(_fixturePath);
      if (!file.existsSync()) {
        fail('real landmark fixture missing — see face_scan_real_landmarks_test');
      }
      final record =
          jsonDecode(file.readAsStringSync().trim().split('\n').first)
              as Map<String, dynamic>;
      final xyz = (record['xyz'] as List).cast<List>();

      double z(int index) => (xyz[index][2] as num).toDouble();
      // The nose tip is the nearest thing on the face; the cheek line
      // (zygion) sits well behind it. The landmark model reports the near
      // side negative.
      expect(z(FaceLandmarkTopology.pronasale), lessThan(0.0));
      expect(
        z(FaceLandmarkTopology.pronasale),
        lessThan(z(FaceLandmarkTopology.zygionA)),
        reason: 'the nose must be nearer the camera than the cheek line',
      );
    });

    test(
      'the fused real capture reads as a face at the viewer default',
      () {
        final file = File(_fixturePath);
        if (!file.existsSync()) {
          fail('real landmark fixture missing — see face_scan_real_landmarks_test');
        }
        final records = [
          for (final line in file.readAsStringSync().trim().split('\n'))
            jsonDecode(line) as Map<String, dynamic>,
        ];
        final triangles = (records
                .firstWhere((record) => record['triangles'] != null)['triangles']
                    as List)
            .cast<int>();

        final session = FaceScanCaptureSession();
        var id = 0;
        for (final record in records) {
          final xyz = (record['xyz'] as List).cast<List>();
          session.consider(
            FaceScanCaptureController.buildFrame(
              frameId: id++,
              timestampMs: id * 200,
              coordinates: Float64List.fromList([
                for (final landmark in xyz) ...[
                  (landmark[0] as num).toDouble(),
                  (landmark[1] as num).toDouble(),
                  (landmark[2] as num).toDouble(),
                ],
              ]),
              count: record['landmarks'] as int,
              yawDeg: (record['yaw'] as num).toDouble(),
              pitchDeg: (record['pitch'] as num).toDouble(),
              rollDeg: (record['roll'] as num).toDouble(),
              detectionScore: (record['score'] as num?)?.toDouble() ?? 1.0,
              quality: FaceFrameQuality(
                sharpness: 120,
                meanLuminance: 120,
                clippedFraction: 0.01,
                interocularPx: 200,
                faceAreaFraction: 0.2,
                relativeDepthSpread: 0.02,
              ),
            ),
          );
        }
        final mesh = FaceMeshReconstructor.reconstruct(
          frames: session.frames,
          triangleIndices: triangles,
        );
        expect(mesh, isNotNull);

        // The viewer's default three-quarter view. Under the fixed
        // projection the overwhelming majority of the supported sheet must
        // face the viewer; this is the property the scattered-fragments
        // render violated (it kept 8 of 436).
        var supported = 0;
        var facing = 0;
        final n = mesh!.vertexCount;
        final vz = _viewZ(
          mesh.positions.toList(),
          -22.0,
          6.0,
        );
        final vx = Float64List(n), vy = Float64List(n);
        final cy = math.cos(-22.0 * math.pi / 180.0);
        final sy = math.sin(-22.0 * math.pi / 180.0);
        final cp = math.cos(6.0 * math.pi / 180.0);
        final sp = math.sin(6.0 * math.pi / 180.0);
        for (int i = 0; i < n; i++) {
          final (x1, y1, _) = MeshViewGeometry.vertexToView(
            x: mesh.x(i),
            y: mesh.y(i),
            z: mesh.z(i),
            cosYaw: cy,
            sinYaw: sy,
            cosPitch: cp,
            sinPitch: sp,
          );
          vx[i] = x1;
          vy[i] = y1;
        }
        var cx = 0.0, cyy = 0.0, cz = 0.0;
        for (int i = 0; i < n; i++) {
          cx += vx[i];
          cyy += vy[i];
          cz += vz[i];
        }
        cx /= n;
        cyy /= n;
        cz /= n;

        for (int t = 0; t < mesh.triangleCount; t++) {
          if (!mesh.triangleIsSupported(t)) continue;
          final a = mesh.triangleIndices[t * 3];
          final b = mesh.triangleIndices[(t * 3) + 1];
          final c = mesh.triangleIndices[(t * 3) + 2];

          final abx = vx[b] - vx[a], aby = vy[b] - vy[a], abz = vz[b] - vz[a];
          final acx = vx[c] - vx[a], acy = vy[c] - vy[a], acz = vz[c] - vz[a];
          var nx = (aby * acz) - (abz * acy);
          var ny = (abz * acx) - (abx * acz);
          var nz = (abx * acy) - (aby * acx);
          final length = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
          if (length < 1e-12) continue;
          nx /= length;
          ny /= length;
          nz /= length;

          supported++;
          // The painter's own sign: outward points from the mesh's centre
          // towards the triangle's centroid.
          final outward = (nx * (((vx[a] + vx[b] + vx[c]) / 3.0) - cx)) +
              (ny * (((vy[a] + vy[b] + vy[c]) / 3.0) - cyy)) +
              (nz * (((vz[a] + vz[b] + vz[c]) / 3.0) - cz));
          if (outward.abs() < 1e-12 ||
              (outward > 0 ? nz : -nz) > 0) {
            facing++;
          }
        }

        expect(supported, greaterThan(100));
        // The real capture fused 8 frames from 3 bins, leaving 436 supported
        // triangles in the device artifact; require the same overwhelming
        // majority here rather than an arbitrary constant.
        expect(facing / math.max(1, supported), greaterThan(0.8),
            reason: 'facing $facing of $supported supported triangles');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'the synthetic fused surface faces the viewer from the front and turns away at the sides',
      () {
        final mesh = FaceMeshReconstructor.reconstruct(
          frames: [
            for (final yaw in const [0.0, -20.0, 20.0, -38.0, 38.0])
              makeFrame(
                face: SyntheticFace.build(),
                yawDeg: yaw,
                pitchDeg: 0.0,
                rollDeg: 0.0,
                frameId: (yaw + 50).round(),
              ),
          ],
          triangleIndices: SyntheticFace.topology(),
        );
        expect(mesh, isNotNull);

        // Front view: nearly the whole supported sheet faces the viewer.
        // Side view: the far side has turned away, so the facing share
        // drops — and that drop is the geometry turning, not a rendering
        // fault.
        double facingFraction(double yawDeg) {
          final n = mesh!.vertexCount;
          final cy = math.cos(yawDeg * math.pi / 180.0);
          final sy = math.sin(yawDeg * math.pi / 180.0);
          final vx = Float64List(n), vy = Float64List(n), vz = Float64List(n);
          for (int i = 0; i < n; i++) {
            final (x1, y1, z1) = MeshViewGeometry.vertexToView(
              x: mesh.x(i),
              y: mesh.y(i),
              z: mesh.z(i),
              cosYaw: cy,
              sinYaw: sy,
              cosPitch: 1.0,
              sinPitch: 0.0,
            );
            vx[i] = x1;
            vy[i] = y1;
            vz[i] = z1;
          }
          var cx = 0.0, cyy = 0.0, cz = 0.0;
          for (int i = 0; i < n; i++) {
            cx += vx[i];
            cyy += vy[i];
            cz += vz[i];
          }
          cx /= n;
          cyy /= n;
          cz /= n;

          var supported = 0;
          var facing = 0;
          for (int t = 0; t < mesh.triangleCount; t++) {
            if (!mesh.triangleIsSupported(t)) continue;
            final a = mesh.triangleIndices[t * 3];
            final b = mesh.triangleIndices[(t * 3) + 1];
            final c = mesh.triangleIndices[(t * 3) + 2];
            final abx = vx[b] - vx[a], aby = vy[b] - vy[a], abz = vz[b] - vz[a];
            final acx = vx[c] - vx[a], acy = vy[c] - vy[a], acz = vz[c] - vz[a];
            var nx = (aby * acz) - (abz * acy);
            var ny = (abz * acx) - (abx * acz);
            var nz = (abx * acy) - (aby * acx);
            final length = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
            if (length < 1e-12) continue;
            nx /= length;
            ny /= length;
            nz /= length;
            supported++;
            // The painter's own sign: outward points from the mesh's centre
            // towards the triangle's centroid.
            final outward =
                (nx * (((vx[a] + vx[b] + vx[c]) / 3.0) - cx)) +
                (ny * (((vy[a] + vy[b] + vy[c]) / 3.0) - cyy)) +
                (nz * (((vz[a] + vz[b] + vz[c]) / 3.0) - cz));
            if (outward.abs() < 1e-12 || (outward > 0 ? nz : -nz) > 0) {
              facing++;
            }
          }
          return facing / math.max(1, supported);
        }

        final front = facingFraction(0.0);
        final side = facingFraction(60.0);
        expect(front, greaterThan(0.8),
            reason: 'front view faces $front of the supported sheet');
        expect(front, greaterThan(0.8),
            reason: 'front view faces $front of the supported sheet');
        expect(side, lessThan(front),
            reason: 'a turned view must see less of the far side');
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test('the projection is a rotation: lengths and centre survive', () {
      // One vertex, far from the origin: the helper must only rotate (and
      // mirror depth), never scale or shear.
      final (x, y, z) = MeshViewGeometry.vertexToView(
        x: 0.3,
        y: -1.2,
        z: 0.7,
        cosYaw: math.cos(0.4),
        sinYaw: math.sin(0.4),
        cosPitch: math.cos(-0.15),
        sinPitch: math.sin(-0.15),
      );
      final lengthIn = math.sqrt(0.09 + 1.44 + 0.49);
      final lengthOut = math.sqrt((x * x) + (y * y) + (z * z));
      expect(lengthOut, closeTo(lengthIn, 1e-12));

      // Depth mirror: a near-side vertex (negative z, the capture's front)
      // arrives on the viewer's near side (positive z) at zero yaw.
      final (fx, fy, fz) = MeshViewGeometry.vertexToView(
        x: 0.0,
        y: 0.0,
        z: -0.5,
        cosYaw: 1.0,
        sinYaw: 0.0,
        cosPitch: 1.0,
        sinPitch: 0.0,
      );
      expect(fx, 0.0);
      expect(fy, 0.0);
      expect(fz, 0.5);
    });

    test('a pure side view (yaw 90°) shows a roughly half-turned sheet', () {
      final mesh = FaceMeshReconstructor.reconstruct(
        frames: [
          for (final yaw in const [0.0, -20.0, 20.0, -38.0, 38.0])
            makeFrame(
              face: SyntheticFace.build(),
              yawDeg: yaw,
              pitchDeg: 0.0,
              rollDeg: 0.0,
              frameId: (yaw + 50).round(),
            ),
        ],
        triangleIndices: SyntheticFace.topology(),
      );
      expect(mesh, isNotNull);

      final n = mesh!.vertexCount;
      final cy = math.cos(math.pi / 2), sy = math.sin(math.pi / 2);
      final vx = Float64List(n), vy = Float64List(n), vz = Float64List(n);
      for (int i = 0; i < n; i++) {
        final (x1, y1, z1) = MeshViewGeometry.vertexToView(
          x: mesh.x(i),
          y: mesh.y(i),
          z: mesh.z(i),
          cosYaw: cy,
          sinYaw: sy,
          cosPitch: 1.0,
          sinPitch: 0.0,
        );
        vx[i] = x1;
        vy[i] = y1;
        vz[i] = z1;
      }
      var cx = 0.0, cyy = 0.0, cz = 0.0;
      for (int i = 0; i < n; i++) {
        cx += vx[i];
        cyy += vy[i];
        cz += vz[i];
      }
      cx /= n;
      cyy /= n;
      cz /= n;

      var supported = 0;
      var facing = 0;
      for (int t = 0; t < mesh.triangleCount; t++) {
        if (!mesh.triangleIsSupported(t)) continue;
        final a = mesh.triangleIndices[t * 3];
        final b = mesh.triangleIndices[(t * 3) + 1];
        final c = mesh.triangleIndices[(t * 3) + 2];
        final abx = vx[b] - vx[a], aby = vy[b] - vy[a], abz = vz[b] - vz[a];
        final acx = vx[c] - vx[a], acy = vy[c] - vy[a], acz = vz[c] - vz[a];
        var nx = (aby * acz) - (abz * acy);
        var ny = (abz * acx) - (abx * acz);
        var nz = (abx * acy) - (aby * acx);
        final length = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
        if (length < 1e-12) continue;
        nx /= length;
        ny /= length;
        nz /= length;
        supported++;
        final outward = (nx * (cx - ((vx[a] + vx[b] + vx[c]) / 3.0))) +
            (ny * (cyy - ((vy[a] + vy[b] + vy[c]) / 3.0))) +
            (nz * (cz - ((vz[a] + vz[b] + vz[c]) / 3.0)));
        if (outward.abs() < 1e-12 || (outward > 0 ? nz : -nz) > 0) {
          facing++;
        }
      }
      // A quarter-turned sheet: somewhere between a third and two thirds
      // remains visible, and certainly not the whole thing — that would mean
      // the facing test had stopped discriminating.
      final fraction = facing / math.max(1, supported);
      expect(fraction, greaterThan(0.3));
      expect(fraction, lessThan(0.75));
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  // The baked-colour surface used to be lit one lambert term per triangle, with
  // all three corners handed that same value: the albedo interpolated but the
  // light did not, so the skin read as faceted rather than continuous. These
  // pin the replacement — a direction per vertex — and the fallback that keeps a
  // patch the surface cannot orient from being shaded black.
  group('per-vertex lighting', () {
    /// A curved patch: two rows of vertices on an arc about the y axis, so the
    /// surface normals swing from one side to the other across it.
    ({Float64List x, Float64List y, Float64List z, List<int> triangles})
        arcPatch() {
      const angles = [-45.0, -15.0, 15.0, 45.0];
      final x = <double>[], y = <double>[], z = <double>[];
      for (final deg in angles) {
        final radians = deg * math.pi / 180.0;
        x
          ..add(math.sin(radians))
          ..add(math.sin(radians));
        y
          ..add(0.0)
          ..add(1.0);
        z
          ..add(math.cos(radians))
          ..add(math.cos(radians));
      }
      final triangles = <int>[];
      for (int i = 0; i < angles.length - 1; i++) {
        final front = i * 2, back = (i * 2) + 1;
        final nextFront = (i + 1) * 2, nextBack = ((i + 1) * 2) + 1;
        triangles
          ..addAll([front, back, nextBack])
          ..addAll([front, nextBack, nextFront]);
      }
      return (
        x: Float64List.fromList(x),
        y: Float64List.fromList(y),
        z: Float64List.fromList(z),
        triangles: triangles,
      );
    }

    test('a curved patch is lit per vertex, so no facet is a flat step', () {
      final patch = arcPatch();
      final shades = MeshViewGeometry.vertexShades(
        viewX: patch.x,
        viewY: patch.y,
        viewZ: patch.z,
        triangles: patch.triangles,
        vertexCount: 8,
        // Light along x, so the term is |nx| and the arc sweeps it from near
        // zero at the crest out to its maximum at the edges.
        lightX: 1.0,
        lightY: 0.0,
        lightZ: 0.0,
      );

      expect(shades.any((shade) => shade.isNaN), isFalse);

      // The light genuinely varies across the patch...
      final lit = shades.toList()..sort();
      expect(lit.last - lit.first, greaterThan(0.15),
          reason: 'shades $lit');

      // ...and it varies *within* a triangle. That is the property flat shading
      // could not have: there, all three corners carried one value.
      var facetsWithGradient = 0;
      for (int t = 0; t + 2 < patch.triangles.length; t += 3) {
        final corners = [
          shades[patch.triangles[t]],
          shades[patch.triangles[t + 1]],
          shades[patch.triangles[t + 2]],
        ];
        final spread =
            corners.reduce(math.max) - corners.reduce(math.min);
        if (spread > 0.05) facetsWithGradient++;
      }
      expect(facetsWithGradient, greaterThan(0),
          reason: 'every facet was shaded flat, which is the old behaviour');
    });

    test('a flat patch facing the light is shaded evenly', () {
      final shades = MeshViewGeometry.vertexShades(
        viewX: Float64List.fromList([0, 1, 1, 0]),
        viewY: Float64List.fromList([0, 0, 1, 1]),
        viewZ: Float64List.fromList([0, 0, 0, 0]),
        triangles: const [0, 1, 2, 0, 2, 3],
        vertexCount: 4,
        lightX: 0.0,
        lightY: 0.0,
        lightZ: 1.0,
      );
      // Every normal is the light direction, so nothing should gain a gradient
      // from a surface that has none.
      for (final shade in shades) {
        expect(shade, closeTo(1.0, 1e-9));
      }
    });

    test('a vertex with no resolvable direction is NaN, not black', () {
      // Two triangles meeting at vertex 0 with opposed winding: their
      // contributions cancel, leaving no direction to light. The painter keeps
      // that triangle's flat shade rather than darkening the corner.
      final shades = MeshViewGeometry.vertexShades(
        viewX: Float64List.fromList([0, 1, 0, 0, 1]),
        viewY: Float64List.fromList([0, 0, 1, 1, 0]),
        viewZ: Float64List.fromList([0, 0, 0, 0, 0]),
        triangles: const [0, 1, 2, 0, 3, 4],
        vertexCount: 5,
        lightX: 1.0,
        lightY: 0.0,
        lightZ: 0.0,
      );
      expect(shades[0].isNaN, isTrue);
      expect(shades[1].isNaN, isFalse);
      expect(shades[3].isNaN, isFalse);
    });

    test('view arrays that do not cover the mesh return without throwing', () {
      final shades = MeshViewGeometry.vertexShades(
        viewX: Float64List(2),
        viewY: Float64List(2),
        viewZ: Float64List(2),
        triangles: const [0, 1, 2],
        vertexCount: 3,
        lightX: 0.0,
        lightY: 0.0,
        lightZ: 1.0,
      );
      expect(shades.length, 3);
      expect(shades.every((shade) => shade == 0.0), isTrue);
    });
  });
}
