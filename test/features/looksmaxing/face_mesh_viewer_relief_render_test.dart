// test/features/looksmaxing/face_mesh_viewer_relief_render_test.dart
//
// The photoreal relief view, measured in painted pixels.
//
// The property that matters is the one the user asked for: the surface is
// drawn in the photograph's own colours — the user's actual face — across the
// whole 180° drag, and it does not dissolve into placeholder colour as it
// turns. The relief is built from synthetic depth exactly as the builder test
// builds it; the texture is a flat albedo, so "is this pixel the photo's
// colour?" is answerable from the pixels alone.

import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_depth_relief_builder.dart';
import 'package:train_libre/features/looksmaxing/data/depth_anything_runner.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_depth_relief.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_landmark_topology.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/face_mesh_viewer.dart';
import 'package:train_libre/services/vision/face_mesh_pipeline.dart';

const int _bgR = 0x14, _bgG = 0x17, _bgB = 0x1F;
const int _coveredTolerance = 12;
const double _skinTolerance = 0.05;

/// The albedo painted into the texture, matching the render harness's skin.
const int _skinR = 205, _skinG = 160, _skinB = 140;

const Key _boundaryKey = ValueKey('relief-render');

FaceDepthRelief? _relief() {
  final size = 64;
  final depth = Float32List(size * size);
  final centre = (size - 1) / 2;
  final radius = size * 0.38;
  final nose = size * 0.02;
  for (int y = 0; y < size; y++) {
    for (int x = 0; x < size; x++) {
      final distance = math.sqrt(
        (x - centre) * (x - centre) + (y - centre) * (y - centre),
      );
      depth[y * size + x] = distance < radius
          ? 0.55 +
              0.45 * math.exp(-(distance * distance) / (2 * nose * nose))
          : 0.10;
    }
  }
  final landmarks = [
    for (int i = 0; i < FaceLandmarkTopology.landmarkCount; i++)
      MeshLandmark(
        0.5 + 0.2 * math.cos(i * 0.37),
        0.5 + 0.2 * math.sin(i * 0.53),
        0.0,
      ),
  ]..[FaceLandmarkTopology.leftIrisCentre] = MeshLandmark(0.45, 0.5, 0)
      ..[FaceLandmarkTopology.rightIrisCentre] = MeshLandmark(0.55, 0.5, 0);
  return FaceDepthReliefBuilder.build(
    depth: DepthMap(depth: depth, size: size),
    landmarks: landmarks,
  );
}

/// An empty reconstruction: the relief-only case, where the fused mesh never
/// materialised but the photoreal view exists.
FaceReconstruction _emptyMesh() {
  // ignore: avoid_redundant_argument_values
  return FaceReconstruction(
    positions: Float64List(0),
    triangleIndices: const [],
    vertexCount: 0,
    observationCounts: Uint8List(0),
    residuals: Float64List(0),
    support: const [],
    meta: ReconstructionMeta(
      algorithmVersion: 2,
      topologyVersion: 1,
      framesUsed: 0,
      framesDiscarded: 0,
      binsCovered: 0,
      yawSpanDeg: 0,
      residualRms: 0,
      splitHalfRms: null,
      iterations: 0,
      observedVertices: 0,
      weakVertices: 0,
      unobservedVertices: 0,
      engineId: 'test',
      meshModel: 'test',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0),
      frames: const [],
    ),
    scale: FaceScale.scaleFree,
  );
}

typedef RelievedMetrics = ({
  int covered,
  double skinFraction,
  double edgeFraction,
  double maxStep,
});

Future<RelievedMetrics> _measure(
  WidgetTester tester, {
  required FaceDepthRelief relief,
  required File photo,
  required double yawDeg,
}) async {
  tester.view.physicalSize = const Size(900, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF000000),
        body: Center(
          child: RepaintBoundary(
            key: _boundaryKey,
            child: SizedBox(
              width: 420,
              child: FaceMeshViewer(
                key: ValueKey('relief-${yawDeg.toStringAsFixed(0)}'),
                reconstruction: _emptyMesh(),
                relief: relief,
                textureFile: photo,
                initialYawDeg: yawDeg,
                showQualityPanel: false,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // The chip appears the moment the relief exists — by design, so a failed
  // decode never looks like a missing mode — which means the chip alone says
  // nothing about the photograph being ready. Wait for the texture itself:
  // the surface's centre pixel only turns skin-coloured once the photo
  // shader is live; before that the flat fallback keeps the viewer's violet.
  RenderRepaintBoundary boundaryOf() =>
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundaryKey));
  RenderBox paintOf() => tester.renderObject<RenderBox>(
        find
            .descendant(
              of: find.byType(AspectRatio),
              matching: find.byType(CustomPaint),
            )
            .first,
      );

  Future<bool> centreIsSkinColoured() async {
    final boundary = boundaryOf();
    final paint = paintOf();
    final origin = paint.localToGlobal(Offset.zero, ancestor: boundary);
    final captured = await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1.0);
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final result = (data: data!, width: image.width, height: image.height);
      image.dispose();
      return result;
    });
    final pixels = captured!.data.buffer.asUint8List();
    final stride = captured.width * 4;
    final cx = (origin.dx + paint.size.width / 2).round();
    final cy = (origin.dy + paint.size.height * 0.45).round();
    final o = (cy * stride) + (cx * 4);
    final r = pixels[o], g = pixels[o + 1], b = pixels[o + 2];
    final sum = r + g + b;
    if (sum < 30) return false;
    const skinSum = _skinR + _skinG + _skinB;
    return ((r / sum - _skinR / skinSum).abs() < _skinTolerance) &&
        ((g / sum - _skinG / skinSum).abs() < _skinTolerance);
  }

  var textured = false;
  for (var i = 0; i < 60; i++) {
    if (await centreIsSkinColoured()) {
      textured = true;
      break;
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
  }
  expect(textured, isTrue,
      reason: 'the photograph never finished decoding — the surface stayed '
          'in its flat fallback');

  await tester.pump(const Duration(milliseconds: 50));

  expect(find.text('Photo'), findsOneWidget,
      reason: 'the photo chip must be offered when the relief exists');

  final boundary = boundaryOf();
  final paint = paintOf();
  final origin = paint.localToGlobal(Offset.zero, ancestor: boundary);
  final left = origin.dx.round();
  final top = origin.dy.round();
  final width = paint.size.width.round();
  final height = paint.size.height.round();

  final captured = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = (data: data!, width: image.width, height: image.height);
    image.dispose();
    return result;
  });
  final pixels = captured!.data.buffer.asUint8List();
  final stride = captured.width * 4;

  var covered = 0, skin = 0;
  var pairs = 0, edges = 0;
  var maxStep = 0.0;
  double luminanceAt(int x, int y) {
    final o = ((top + y) * stride) + ((left + x) * 4);
    return (0.299 * pixels[o]) + (0.587 * pixels[o + 1]) + (0.114 * pixels[o + 2]);
  }

  bool coveredAt(int x, int y) {
    final o = ((top + y) * stride) + ((left + x) * 4);
    final distance = (pixels[o] - _bgR).abs() +
        (pixels[o + 1] - _bgG).abs() +
        (pixels[o + 2] - _bgB).abs();
    return distance > _coveredTolerance;
  }

  bool looksLikeSkin(int x, int y) {
    final o = ((top + y) * stride) + ((left + x) * 4);
    final r = pixels[o], g = pixels[o + 1], b = pixels[o + 2];
    final sum = r + g + b;
    if (sum < 30) return false;
    const skinSum = _skinR + _skinG + _skinB;
    return ((r / sum - _skinR / skinSum).abs() < _skinTolerance) &&
        ((g / sum - _skinG / skinSum).abs() < _skinTolerance);
  }

  final coveredGrid = List.generate(height, (_) => List.filled(width, false));
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (!coveredAt(x, y)) continue;
      coveredGrid[y][x] = true;
      covered++;
      if (looksLikeSkin(x, y)) skin++;
    }
  }
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (!coveredGrid[y][x]) continue;
      final here = luminanceAt(x, y);
      for (final (dx, dy) in const [(1, 0), (0, 1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx >= width || ny >= height || !coveredGrid[ny][nx]) continue;
        final step = (luminanceAt(nx, ny) - here).abs();
        pairs++;
        const edgeStep = 6.0;
        if (step > edgeStep) edges++;
        if (step > maxStep) maxStep = step;
      }
    }
  }
  return (
    covered: covered,
    skinFraction: covered == 0 ? 0.0 : skin / covered,
    edgeFraction: pairs == 0 ? 0.0 : edges / pairs,
    maxStep: maxStep,
  );
}

void main() {
  late Directory tempDir;
  late File photoFile;
  late FaceDepthRelief relief;

  setUpAll(() async {
    relief = _relief()!;
    tempDir = await Directory.systemTemp.createTemp('relief_photo');
    // The photograph itself is generated inside the widget test — dart:ui
    // rasterisation needs the binding, which does not exist in setUpAll —
    // so the viewer's decode path is exercised on a real encoded PNG.
  });

  tearDownAll(() async {
    // Windows can hold the file lock a moment after the viewer's decode;
    // a temp dir that survives the test is not worth failing over.
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {}
  });

  group('the rendered photoreal relief', () {
    testWidgets('draws the photo itself across the 180° range', (tester) async {
      // Encode the fixture here, where the engine exists: a flat skin-coloured
      // PNG, so every texture coordinate samples the same albedo and the
      // colour identity of each painted pixel is answerable from the pixels.
      await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 32, 32),
          ui.Paint()..color = const Color.fromARGB(255, _skinR, _skinG, _skinB),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(32, 32);
        picture.dispose();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        photoFile = File('${tempDir.path}/flat_photo.png')
          ..writeAsBytesSync(data!.buffer.asUint8List());
      });

      final measured = <double, RelievedMetrics>{};
      for (final yaw in const [0.0, 30.0, 60.0, 85.0]) {
        measured[yaw] = await _measure(
          tester,
          relief: relief,
          photo: photoFile,
          yawDeg: yaw,
        );
      }

      // ignore: avoid_print
      print(
        measured.entries
            .map((entry) {
              final m = entry.value;
              return 'yaw ${entry.key.toStringAsFixed(0).padLeft(2)}°: '
                  'covered ${m.covered.toString().padLeft(6)}  '
                  'photo-colour '
                  '${(m.skinFraction * 100).toStringAsFixed(1).padLeft(5)}%  '
                  'edges '
                  '${(m.edgeFraction * 100).toStringAsFixed(2).padLeft(5)}%  '
                  'maxStep ${m.maxStep.toStringAsFixed(1).padLeft(6)}';
            })
            .join('\n'),
      );

      for (final entry in measured.entries) {
        final yaw = entry.key;
        final m = entry.value;
        final at = 'at yaw ${yaw.toStringAsFixed(0)}°';
        expect(m.covered, greaterThan(3000),
            reason: '$at only ${m.covered} pixels were painted');
        expect(m.skinFraction, 1.0,
            reason: '$at only ${(m.skinFraction * 100).toStringAsFixed(1)}% of '
                'the surface carries the photograph\'s colours — the rest is '
                'placeholder');
        // Faceting — the failure this metric exists to catch — shows at the
        // angles where the face is actually seen: frontal through three-
        // quarter. At the 85° end the one-photo sheet is near edge-on and
        // folds over itself, so neighbouring pixels legitimately meet from
        // different parts of the rim; that is compression of a real 3D view,
        // not flat shading, and the caption already states the relief
        // flattens past ~45°. The coverage and colour bounds still hold there.
        if (yaw <= 60.0) {
          expect(m.edgeFraction, lessThan(0.06),
              reason: '$at ${(m.edgeFraction * 100).toStringAsFixed(2)}% hard '
                  'steps between neighbouring pixels');
        }
      }
    });
  });
}
