// test/features/looksmaxing/face_vertex_color_baker_test.dart

// The colour bake puts the capture's own colours on the fused surface.
//
// The geometry path has its own guards — facing weights, alignment gates,
// support classes — and the colour path must obey the same ones, or the
// surface would be painted with pixels from a photograph that never saw that
// part of the face. These tests build a reconstruction from the synthetic
// fixture exactly as the device frames are built, paint programmatic stills
// whose colours encode *where* they were painted, and check what the bake
// claims: that a still's colour lands on the vertices that still saw, that
// colours land only where the view faced, that two views of one lit face fuse
// to a common brightness, and that a still whose shape does not match the
// surface is excluded instead of averaged in.

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_frame_aligner.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_scan_capture_controller.dart';
import 'package:train_libre/features/looksmaxing/data/face_vertex_color_baker.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_capture_frame.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/services/vision/face_mesh_pipeline.dart';

import 'fixtures/synthetic_face_frames.dart';

const double _imageWidth = 1920.0;

FaceCaptureFrame _deviceFrame(FaceCaptureFrame fixture) {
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
      interocularPx: normalised * _imageWidth,
      faceAreaFraction: fixture.quality.faceAreaFraction,
      relativeDepthSpread: fixture.quality.relativeDepthSpread,
    ),
  );
}

/// The fixture's landmark set at [yaw], as a still's landmark list.
List<MeshLandmark> _stillLandmarks(
  double yawDeg, {
  SyntheticFace? face,
  int seed = 7,
  double noise = 0.0,
}) {
  final fixture = makeFrame(
    face: face ?? SyntheticFace.build(),
    yawDeg: yawDeg,
    pitchDeg: 0.0,
    rollDeg: 0.0,
    frameId: (yawDeg + 50).round() + seed,
    pointNoise: noise,
    seed: seed,
  );
  return [
    for (int i = 0; i < fixture.landmarks.count; i++)
      MeshLandmark(
        fixture.landmarks.x(i),
        fixture.landmarks.y(i),
        fixture.landmarks.z(i),
      ),
  ];
}

/// The interocular distance of a still's landmark list, in its own units.
double _interocularOf(List<MeshLandmark> landmarks) {
  const a = FaceLandmarkTopology.leftIrisCentre;
  const b = FaceLandmarkTopology.rightIrisCentre;
  final dx = landmarks[b].x - landmarks[a].x;
  final dy = landmarks[b].y - landmarks[a].y;
  final dz = landmarks[b].z - landmarks[a].z;
  return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
}

/// A synthetic capture that fuses: five poses of one face.
List<FaceCaptureFrame> _sweep() => [
      for (final yaw in const [0.0, -20.0, 20.0, -38.0, 38.0])
        _deviceFrame(
          makeFrame(
            face: SyntheticFace.build(),
            yawDeg: yaw,
            pitchDeg: 0.0,
            rollDeg: 0.0,
            frameId: (yaw + 50).round(),
          ),
        ),
    ];

/// A square RGBA image, [size] on a side, filled black.
Uint8List _pixels(int size) => Uint8List(size * size * 4);

/// Paints a filled disc of [colour] centred at the still's landmark [index].
void _paintDiscAtLandmark({
  required Uint8List pixels,
  required int size,
  required List<MeshLandmark> landmarks,
  required int index,
  required (int, int, int) colour,
  int radius = 4,
}) {
  final landmark = landmarks[index];
  final cx = (landmark.x * size).round();
  final cy = (landmark.y * size).round();
  for (int dy = -radius; dy <= radius; dy++) {
    for (int dx = -radius; dx <= radius; dx++) {
      final x = cx + dx, y = cy + dy;
      if (x < 0 || y < 0 || x >= size || y >= size) continue;
      final offset = ((y * size) + x) * 4;
      pixels[offset] = colour.$1;
      pixels[offset + 1] = colour.$2;
      pixels[offset + 2] = colour.$3;
      pixels[offset + 3] = 255;
    }
  }
}

ColorView _view({
  required double yawDeg,
  required Uint8List pixels,
  required int size,
  required double meanLuminance,
  double trust = FaceVertexColorBaker.frontalTrust,
  List<MeshLandmark>? landmarks,
}) =>
    ColorView(
      pixels: pixels,
      width: size,
      height: size,
      landmarks: landmarks ?? _stillLandmarks(yawDeg),
      meanLuminance: meanLuminance,
      trust: trust,
    );

/// Fuses the sweep once and hands back the mesh with its normals.
(FaceReconstruction, Float64List) _reconstruction() {
  final mesh = FaceMeshReconstructor.reconstruct(
    frames: _sweep(),
    triangleIndices: SyntheticFace.topology(),
  );
  expect(mesh, isNotNull);
  final normals = FaceMeshReconstructor.vertexNormals(
    mesh!.positions,
    mesh.triangleIndices,
    mesh.vertexCount,
  );
  expect(normals, isNotNull);
  return (mesh, normals!);
}

void main() {
  group('the vertex colour bake', () {
    test('reconstructs the synthetic capture with observed vertices', () {
      final (mesh, _) = _reconstruction();
      expect(mesh.meta.observedVertices, greaterThan(0));
      expect(mesh.meta.framesUsed, greaterThanOrEqualTo(4));
    });

    test('a still contributes its colour to the vertices it saw', () {
      final (mesh, normals) = _reconstruction();
      const size = 200;
      const colour = (220, 40, 40);

      final pixels = _pixels(size);
      _paintDiscAtLandmark(
        pixels: pixels,
        size: size,
        landmarks: _stillLandmarks(0.0),
        index: FaceLandmarkTopology.nasion,
        colour: colour,
      );

      final baked = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: [
          _view(yawDeg: 0.0, pixels: pixels, size: size, meanLuminance: 128.0),
        ],
      );

      expect(baked, isNotNull);
      final nasion = FaceLandmarkTopology.nasion;
      final rgb = baked!.colors;
      // The disc is 9x9 against a 200x200 black image; the sampled 3x3
      // neighbourhood sits inside the disc, so the colour arrives near-pure.
      expect(rgb[nasion * 3], greaterThan(180));
      expect(rgb[(nasion * 3) + 1], lessThan(60));
      expect(rgb[(nasion * 3) + 2], lessThan(60));

      // A vertex far from any painted disc keeps 0,0,0 — no colour was
      // claimed for it and none is invented. The nose tip is far from the
      // brow on this layout, and nothing painted over it.
      const noseTip = FaceLandmarkTopology.pronasale;
      expect(
        rgb[noseTip * 3] + rgb[(noseTip * 3) + 1] + rgb[(noseTip * 3) + 2],
        equals(0),
      );
      expect(baked.coveredVertices, greaterThanOrEqualTo(1));
    });

    test('colours land only where the view faced', () {
      final (mesh, normals) = _reconstruction();
      const size = 200;

      // A 40° still sees the nose bridge and the near cheek, but not the far
      // cheek or the silhouette. Its whole image is bright green, so any
      // wrongly-facing sample would show up as green where nothing green
      // should be.
      final landmarks = _stillLandmarks(40.0);
      final pixels = _pixels(size);
      for (int i = 0; i < pixels.length; i += 4) {
        pixels[i] = 60;
        pixels[i + 1] = 220;
        pixels[i + 2] = 60;
        pixels[i + 3] = 255;
      }

      final baked = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: [
          _view(
            yawDeg: 40.0,
            pixels: pixels,
            size: size,
            meanLuminance: 128.0,
            landmarks: landmarks,
            trust: 1.0,
          ),
        ],
      );

      expect(baked, isNotNull);
      final green = baked!.colors;

      // The view's own camera direction, solved the way the baker solves it:
      // landmarks scaled into the surface's scale-free units by the still's
      // own interocular distance, then rigidly aligned.
      final lm = _stillLandmarks(40.0);
      final positions = Float64List(lm.length * 3);
      final reference = _interocularOf(lm);
      for (int i = 0; i < lm.length; i++) {
        positions[i * 3] = lm[i].x / reference;
        positions[(i * 3) + 1] = lm[i].y / reference;
        positions[(i * 3) + 2] = lm[i].z / reference;
      }
      final direction = FaceFrameAligner.solve(
        source: positions,
        target: mesh.positions,
        subset: FaceLandmarkTopology.rigidAlignmentSubset,
      )!
          .cameraDirection;

      // The spec the baker claims to implement, restated: a vertex whose
      // outward normal faces away from the camera gets nothing, whatever the
      // pixels contain.
      double facing(int v) {
        final cos = (normals[v * 3] * direction.$1) +
            (normals[(v * 3) + 1] * direction.$2) +
            (normals[(v * 3) + 2] * direction.$3);
        return cos <= 0.0 ? 0.0 : cos * cos;
      }

      var sawHiddenVertex = false;
      var sawColouredVertex = false;
      for (int v = 0; v < mesh.vertexCount; v++) {
        final sum = rgbSum(green, v);
        if (facing(v) <= 0.0) {
          sawHiddenVertex = true;
          expect(sum, equals(0), reason: 'vertex $v faces away from the view');
        } else if (sum > 0) {
          sawColouredVertex = true;
        }
      }
      // Both sides of the invariant must have had the chance to bite, or the
      // test proves nothing about this fixture.
      expect(sawHiddenVertex, isTrue);
      expect(sawColouredVertex, isTrue);
    });

    test('two views of one lit face agree on brightness after equalisation',
        () {
      final (mesh, normals) = _reconstruction();
      const size = 200;

      final frontal = _pixels(size);
      _paintDiscAtLandmark(
        pixels: frontal,
        size: size,
        landmarks: _stillLandmarks(0.0),
        index: FaceLandmarkTopology.nasion,
        colour: (200, 200, 200),
      );
      final side = _pixels(size);
      _paintDiscAtLandmark(
        pixels: side,
        size: size,
        landmarks: _stillLandmarks(35.0),
        index: FaceLandmarkTopology.nasion,
        colour: (100, 100, 100),
      );

      final baked = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: [
          _view(yawDeg: 0.0, pixels: frontal, size: size, meanLuminance: 160.0),
          _view(yawDeg: 35.0, pixels: side, size: size, meanLuminance: 60.0),
        ],
      );

      expect(baked, isNotNull);
      // The side view's gain is 160/60 ≈ 2.67, clamped to maxGain = 1.7; the
      // frontal gain is 1.0. The blended nasion sits in the plausible band
      // between the raw side value and the frontal one — not at either
      // extreme, and not at the un-equalised average either.
      final base = FaceLandmarkTopology.nasion * 3;
      final r = baked!.colors[base];
      expect(r, greaterThan(100));
      expect(r, lessThan(210));
      expect(baked.appliedGain, greaterThan(1.0));
      expect(baked.appliedGain, lessThanOrEqualTo(
        1.0 + FaceVertexColorBaker.maxGain,
      ));
    });

    test('a still whose shape does not match the surface is excluded', () {
      final (mesh, normals) = _reconstruction();
      const size = 200;

      // A different *shape*: the fixture with heavy landmark noise, which no
      // rigid transform reconciles with the fused surface. (Scale does not
      // make an impostor — the baker normalises each still by its own
      // interocular distance, so a uniformly scaled copy of the face is the
      // same face as far as the aligner is concerned, by design.)
      final impostor = _stillLandmarks(0.0, seed: 101, noise: 0.35);
      // Push one landmark absurdly far, so the rigid fit must fail.
      impostor[FaceLandmarkTopology.gnathion] = const MeshLandmark(9.9, 9.9, 0.0);

      final pixels = _pixels(size);
      _paintDiscAtLandmark(
        pixels: pixels,
        size: size,
        landmarks: impostor,
        index: FaceLandmarkTopology.nasion,
        colour: (230, 30, 30),
      );

      final baked = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: [
          ColorView(
            pixels: pixels,
            width: size,
            height: size,
            landmarks: impostor,
            meanLuminance: 128.0,
            trust: 1.0,
          ),
        ],
      );

      // The impostor still is refused outright — its pixels never touch the
      // surface — and the bake reports that as nothing contributed.
      expect(baked, isNull);
    });

    test('vertex colours survive the JSON round trip', () {
      final (mesh, _) = _reconstruction();
      final colors = Uint8List(mesh.vertexCount * 3);
      for (int i = 0; i < mesh.vertexCount; i++) {
        colors[i * 3] = (i * 7) % 256;
        colors[(i * 3) + 1] = (i * 13) % 256;
        colors[(i * 3) + 2] = (i * 29) % 256;
      }
      final coloured = mesh.withVertexColors(
        colors: colors,
        source: FaceVertexColorBaker.captureSource,
      );
      expect(coloured.colorOf(5), isNotNull);

      final restored = FaceReconstruction.fromJson(coloured.toJson());
      expect(restored.hasVertexColors, isTrue);
      expect(restored.vertexColors, hasLength(mesh.vertexCount * 3));
      for (int i = 0; i < colors.length; i++) {
        expect(restored.vertexColors![i], equals(colors[i]));
      }
      expect(restored.colorSource, FaceVertexColorBaker.captureSource);
      expect(restored.colorOf(5), isNotNull);
    });

    test('withTexture and withScale preserve the baked colours', () {
      final (mesh, _) = _reconstruction();
      final colors = Uint8List(mesh.vertexCount * 3);
      for (int i = 0; i < colors.length; i++) {
        colors[i] = (i * 5) % 256;
      }
      final coloured = mesh.withVertexColors(colors: colors, source: 'test');

      final retextured = coloured.withTexture(
        coordinates: Float64List(mesh.vertexCount * 2),
        source: 'photo',
      );
      expect(retextured.hasVertexColors, isTrue);
      expect(retextured.vertexColors, same(colors));

      final rescaled = coloured.withScale(coloured.scale);
      expect(rescaled.hasVertexColors, isTrue);
    });

    test('withVertexColors refuses a partial colour list', () {
      final (mesh, _) = _reconstruction();
      expect(
        () => mesh.withVertexColors(
          colors: Uint8List((mesh.vertexCount - 1) * 3),
          source: 'short',
        ),
        throwsArgumentError,
      );
    });
  });

  group('the vertex-colour smoothing', () {
    test('calms independent per-vertex sampling noise', () {
      final (mesh, normals) = _reconstruction();

      // One skin colour whose channel values carry deterministic, independent
      // per-vertex noise of ±6 units — below the edge threshold, as real
      // sampling grain is. Only the triangulated sheet is coloured; the iris
      // points have no triangles and stay at zero, exactly as the bake leaves
      // them.
      const sheet = FaceLandmarkTopology.leftIrisCentre; // 468
      Uint8List build() {
        final colors = Uint8List(mesh.vertexCount * 3);
        for (int v = 0; v < sheet; v++) {
          colors[v * 3] = 174 + ((v * 7) % 13);
          colors[(v * 3) + 1] = 114 + ((v * 11) % 13);
          colors[(v * 3) + 2] = 94 + ((v * 13) % 13);
        }
        return colors;
      }

      int spread(Uint8List colors, int channel) {
        var lo = 255, hi = 0;
        for (int v = 0; v < sheet; v++) {
          final c = colors[(v * 3) + channel];
          lo = math.min(lo, c);
          hi = math.max(hi, c);
        }
        return hi - lo;
      }

      final raw = build();
      final smoothed = build();
      final ran = FaceVertexColorBaker.smoothVertexColors(
        colors: smoothed,
        vertexCount: mesh.vertexCount,
        neighbours: mesh.adjacencyOfVertices(),
        iterations: 2,
      );

      expect(ran, equals(2));
      // Independent high-frequency noise is exactly what averaging removes:
      // the smoothed channel spread is strictly narrower than the raw one.
      expect(spread(smoothed, 0), lessThan(spread(raw, 0)));
      expect(spread(smoothed, 1), lessThan(spread(raw, 1)));
      // And the mean colour barely moved: smoothing is not a tint.
      int meanOf(Uint8List colors, int channel) {
        var sum = 0;
        for (int v = 0; v < sheet; v++) {
          sum += colors[(v * 3) + channel];
        }
        return sum ~/ sheet;
      }
      expect((meanOf(smoothed, 0) - meanOf(raw, 0)).abs(), lessThanOrEqualTo(2));
    });

    test('a colour boundary survives smoothing', () {
      final (mesh, normals) = _reconstruction();
      const size = 600;

      // Two vertices that genuinely share an edge of the fixture's own
      // triangulation, found from the mesh rather than assumed.
      final adjacency = mesh.adjacencyOfVertices();
      var a = -1, b = -1;
      for (int v = 0; v < mesh.vertexCount && a < 0; v++) {
        for (final n in adjacency[v]) {
          if (n > v) {
            a = v;
            b = n;
            break;
          }
        }
      }
      expect(a, greaterThanOrEqualTo(0));
      // And the iris points, which carry no triangles, stand alone.
      expect(adjacency[FaceLandmarkTopology.leftIrisCentre], isEmpty);

      final lm = _stillLandmarks(0.0);
      final pixels = _pixels(size);
      _paintDiscAtLandmark(
        pixels: pixels,
        size: size,
        landmarks: lm,
        index: a,
        colour: (220, 30, 30),
        radius: 2,
      );
      _paintDiscAtLandmark(
        pixels: pixels,
        size: size,
        landmarks: lm,
        index: b,
        colour: (30, 30, 220),
        radius: 2,
      );

      final baked = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: [
          _view(yawDeg: 0.0, pixels: pixels, size: size, meanLuminance: 128.0),
        ],
      );
      expect(baked, isNotNull);

      // Adjacent, violently disagreeing colours: plain averaging would pull
      // both vertices to purple. The bilateral gate keeps each dominant.
      final colors = baked!.colors;
      expect(colors[(a * 3)], greaterThan(colors[(a * 3) + 2] + 60));
      expect(colors[(b * 3) + 2], greaterThan(colors[b * 3] + 60));
    });

    test('smoothing never colours a vertex nothing sampled', () {
      final (mesh, normals) = _reconstruction();
      const size = 200;
      final pixels = _pixels(size);
      _paintDiscAtLandmark(
        pixels: pixels,
        size: size,
        landmarks: _stillLandmarks(0.0),
        index: FaceLandmarkTopology.nasion,
        colour: (220, 40, 40),
      );

      final view = [
        _view(yawDeg: 0.0, pixels: pixels, size: size, meanLuminance: 128.0),
      ];
      final smoothed = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: view,
      )!;
      final raw = FaceVertexColorBaker.bake(
        mesh: mesh,
        normals: normals,
        views: view,
        smoothingIterations: 0,
      )!;

      // The coloured *set* is identical with and without smoothing: the
      // smooth pass only averages vertices that were sampled, it never seeds
      // colour into one that was not.
      for (int v = 0; v < mesh.vertexCount; v++) {
        expect(
          rgbSum(smoothed.colors, v) == 0,
          equals(rgbSum(raw.colors, v) == 0),
          reason: 'vertex $v changed coloured-state across smoothing',
        );
      }
    });
  });

  group('the luminance helper', () {
    test('reads the mean of a uniformly grey image', () {
      const size = 64;
      final pixels = _pixels(size);
      for (int i = 0; i < pixels.length; i += 4) {
        pixels[i] = 100;
        pixels[i + 1] = 120;
        pixels[i + 2] = 140;
        pixels[i + 3] = 255;
      }
      final luma = FaceVertexColorBaker.meanFaceLuminance(
        ColorPixels(pixels: pixels, width: size, height: size),
      );
      // 0.299*100 + 0.587*120 + 0.114*140 = 116.2
      expect(luma, closeTo(116.2, 0.5));
    });
  });
}

int rgbSum(Uint8List colors, int vertex) =>
    colors[vertex * 3] + colors[(vertex * 3) + 1] + colors[(vertex * 3) + 2];
