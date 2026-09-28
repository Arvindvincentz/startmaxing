// test/features/looksmaxing/face_mesh_viewer_render_test.dart
//
// A render harness for the reconstructed surface.
//
// The viewer's shading cannot be checked from the geometry helpers alone: a
// per-vertex lambert term that is computed correctly can still be thrown away by
// the painter, and the property that actually matters — whether the light runs
// continuously across the face or steps at every facet edge — exists only in the
// painted pixels. So this paints the real widget to an offscreen image and
// measures it.
//
// The albedo is deliberately one flat colour on every vertex. That isolates the
// lighting: with a constant albedo, flat per-triangle shading paints each facet
// as a single unvarying block, so the surface is built from hard steps. Smooth
// per-vertex shading paints a gradient *inside* each facet instead. The metric
// that separates the two is therefore the share of neighbouring covered pixels
// whose luminance jumps — the facet edges.
//
// This is a harness as much as a test: it prints its measurements so the numbers
// can be read while tuning the surface, and asserts only the bounds that must
// hold for the surface to read as skin rather than as facets.

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/looksmaxing/data/face_mesh_reconstructor.dart';
import 'package:train_libre/features/looksmaxing/data/face_vertex_color_baker.dart';
import 'package:train_libre/features/looksmaxing/domain/models/face_reconstruction.dart';
import 'package:train_libre/features/looksmaxing/presentation/widgets/face_mesh_viewer.dart';

import 'fixtures/synthetic_face_frames.dart';

/// The viewer's own backdrop — `_MeshPainter`'s `_background`. Duplicated rather
/// than exported: the metric has to recognise it in order to exclude it, and a
/// test reaching into the painter's private constants would break the moment
/// they moved.
const int _bgR = 0x14, _bgG = 0x17, _bgB = 0x1F;

/// Sum of channel differences above which a pixel counts as painted surface
/// rather than backdrop. Loose enough to keep anti-aliased silhouette pixels.
const int _coveredTolerance = 12;

/// Luminance step between two neighbouring covered pixels that reads as an edge
/// rather than as shading. A smooth gradient across a ~450 px face moves by well
/// under this per pixel; a facet boundary steps by far more.
const double _edgeStep = 6.0;

const Key _boundaryKey = ValueKey('surface-render');

/// The albedo every vertex is given, so that "is this pixel the capture's own
/// colouring, or the viewer's placeholder?" becomes answerable from the pixels.
const int _skinR = 205, _skinG = 160, _skinB = 140;

/// How far a pixel's normalised colour may sit from the albedo's before it
/// counts as placeholder rather than as the face's own colouring. Tight, because
/// the modelled-surface blend sits only ~0.05 away in normalised blue — loose
/// enough to absorb 8-bit quantisation, narrow enough to keep the two apart.
const double _skinTolerance = 0.03;

/// What one render of the surface measured, all in luminance (0..255).
typedef SurfaceMetrics = ({
  int covered,
  int distinctLuminances,
  int neighbourPairs,
  int edges,
  double maxStep,
  double meanStep,
  double edgeFraction,

  /// Painted pixels carrying the capture's own colouring, and their share of the
  /// painted surface. The rest is the viewer's flat placeholder shading, which
  /// is what reads as "not a face".
  int skinPixels,
  double skinFraction,

  /// Where the worst neighbouring-pixel step sits and what colours meet there,
  /// so a seam can be traced to the branch that drew it.
  String worstStep,
});

/// Builds the fused surface the viewer draws, from a capture that spans the
/// rotation the viewer allows. The poses bracket the drag limits, so the sheet
/// the user turns through is the one measured here.
FaceReconstruction _surface() {
  final mesh = FaceMeshReconstructor.reconstruct(
    frames: [
      for (final yaw in const [-60.0, -30.0, 0.0, 30.0, 60.0])
        makeFrame(
          face: SyntheticFace.build(),
          yawDeg: yaw,
          pitchDeg: 0.0,
          rollDeg: 0.0,
          frameId: (yaw + 70).round(),
        ),
    ],
    triangleIndices: SyntheticFace.topology(),
  );
  if (mesh == null) {
    throw StateError('the synthetic capture no longer fuses into a surface');
  }

  // One flat colour on every vertex, so the only thing the render can vary is
  // the light. Non-black, because an all-zero vertex reads as "nothing sampled
  // this corner" to the painter and would take the flat fallback instead.
  final colors = Uint8List(mesh.vertexCount * 3);
  for (int i = 0; i < mesh.vertexCount; i++) {
    colors[i * 3] = 205;
    colors[(i * 3) + 1] = 160;
    colors[(i * 3) + 2] = 140;
  }
  return mesh.withVertexColors(
    colors: colors,
    source: FaceVertexColorBaker.captureSource,
  );
}

/// Paints the viewer at [yawDeg] and measures the painted region.
///
/// The image is cropped to the `CustomPaint` that carries the mesh, so the
/// captions and chips around it cannot contribute pixels to a metric that is
/// supposed to be about the surface.
Future<SurfaceMetrics> _measure(
  WidgetTester tester, {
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
                // Keyed by angle on purpose. `initialYawDeg` is read once, when
                // the state is created, so re-pumping the same widget type would
                // reuse the first angle's state and silently measure the same
                // view four times.
                key: ValueKey('viewer-${yawDeg.toStringAsFixed(0)}'),
                reconstruction: _surface(),
                initialYawDeg: yawDeg,
                showQualityPanel: false,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // A fixed number of pumps rather than settling: the harness measures one
  // painted state, and settling would hang on anything in the tree that keeps
  // requesting frames.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_boundaryKey));
  final paint = tester.renderObject<RenderBox>(
    find
        .descendant(
          of: find.byType(AspectRatio),
          matching: find.byType(CustomPaint),
        )
        .first,
  );

  final origin = paint.localToGlobal(Offset.zero, ancestor: boundary);
  final left = origin.dx.round();
  final top = origin.dy.round();
  final width = paint.size.width.round();
  final height = paint.size.height.round();

  // The capture runs outside the test's fake-async zone. Image encoding is real
  // work driven by the engine, not by the test clock, so awaiting it inside the
  // fake zone simply never completes — which is what hangs a widget test that
  // tries to read back what it painted.
  final captured = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = (data: data!, width: image.width, height: image.height);
    image.dispose();
    return result;
  });
  if (captured == null) {
    throw StateError('the surface produced no pixels');
  }
  final pixels = captured.data.buffer.asUint8List();
  final imageWidth = captured.width;
  final imageHeight = captured.height;
  final stride = imageWidth * 4;

  int offsetAt(int x, int y) => ((top + y) * stride) + ((left + x) * 4);

  bool inside(int x, int y) =>
      x >= 0 && y >= 0 && left + x < imageWidth && top + y < imageHeight;

  bool coveredAt(int x, int y) {
    if (!inside(x, y)) return false;
    final o = offsetAt(x, y);
    final distance = (pixels[o] - _bgR).abs() +
        (pixels[o + 1] - _bgG).abs() +
        (pixels[o + 2] - _bgB).abs();
    return distance > _coveredTolerance;
  }

  double luminanceAt(int x, int y) {
    final o = offsetAt(x, y);
    return (0.299 * pixels[o]) + (0.587 * pixels[o + 1]) + (0.114 * pixels[o + 2]);
  }

  (int, int, int) rgbAt(int x, int y) {
    final o = offsetAt(x, y);
    return (pixels[o], pixels[o + 1], pixels[o + 2]);
  }

  /// Whether a painted pixel carries the capture's albedo rather than one of the
  /// viewer's flat placeholder colours. Comparing the *normalised* colour makes
  /// this independent of how brightly the vertex happened to be lit, which is
  /// the only thing the shading is allowed to change.
  bool looksLikeSkin(int x, int y) {
    final (r, g, b) = rgbAt(x, y);
    final sum = r + g + b;
    if (sum < 30) return false;
    const skinSum = _skinR + _skinG + _skinB;
    final nr = r / sum, ng = g / sum;
    return (nr - (_skinR / skinSum)).abs() < _skinTolerance &&
        (ng - (_skinG / skinSum)).abs() < _skinTolerance;
  }

  final covered = List.generate(height, (_) => List.filled(width, false));
  final luminances = <int>{};
  var coveredCount = 0;
  var skinPixels = 0;
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (!coveredAt(x, y)) continue;
      covered[y][x] = true;
      coveredCount++;
      luminances.add(luminanceAt(x, y).round());
      if (looksLikeSkin(x, y)) skinPixels++;
    }
  }

  var pairs = 0, edges = 0;
  var maxStep = 0.0;
  var totalStep = 0.0;
  var worstStep = 'none';
  for (int y = 0; y < height; y++) {
    for (int x = 0; x < width; x++) {
      if (!covered[y][x]) continue;
      final here = luminanceAt(x, y);
      for (final (dx, dy) in const [(1, 0), (0, 1)]) {
        final nx = x + dx, ny = y + dy;
        if (nx >= width || ny >= height) continue;
        if (!covered[ny][nx]) continue;
        final step = (luminanceAt(nx, ny) - here).abs();
        pairs++;
        totalStep += step;
        if (step > maxStep) {
          maxStep = step;
          worstStep = 'step ${step.toStringAsFixed(1)} at ($x,$y): '
              '${rgbAt(x, y)} -> ${rgbAt(nx, ny)}';
        }
        if (step > _edgeStep) edges++;
      }
    }
  }

  final metrics = (
    covered: coveredCount,
    distinctLuminances: luminances.length,
    neighbourPairs: pairs,
    edges: edges,
    maxStep: maxStep,
    meanStep: pairs == 0 ? 0.0 : totalStep / pairs,
    edgeFraction: pairs == 0 ? 0.0 : edges / pairs,
    skinPixels: skinPixels,
    skinFraction: coveredCount == 0 ? 0.0 : skinPixels / coveredCount,
    worstStep: worstStep,
  );
  // Reporting lives in the caller, which prints one formatted table rather than
  // a raw record per angle.
  return metrics;
}

void main() {
  group('the rendered surface', () {
    testWidgets('sweeps the 180° drag range as a shaded face', (tester) async {
      // The whole range the drag allows, not one convenient angle: the far side
      // of a capture is where a viewer stops being able to fake it.
      final measured = <double, SurfaceMetrics>{};
      for (final yaw in const [0.0, 30.0, 60.0, 85.0]) {
        measured[yaw] = await _measure(tester, yawDeg: yaw);
      }

      // One readout per angle, so the numbers can be read while tuning the
      // surface. `print` rather than `debugPrint` on purpose: the throttled form
      // goes through a Timer, and a pending timer is by itself enough to fail a
      // widget test.
      // ignore: avoid_print
      print(
        measured.entries
            .map((entry) {
              final m = entry.value;
              return 'yaw ${entry.key.toStringAsFixed(0).padLeft(2)}°: '
                  'covered ${m.covered.toString().padLeft(6)}  '
                  'own-colour '
                  '${(m.skinFraction * 100).toStringAsFixed(1).padLeft(5)}%  '
                  'edges '
                  '${(m.edgeFraction * 100).toStringAsFixed(2).padLeft(5)}%  '
                  'maxStep ${m.maxStep.toStringAsFixed(1).padLeft(6)}\n'
                  '         worst: ${m.worstStep}';
            })
            .join('\n'),
      );

      for (final entry in measured.entries) {
        final yaw = entry.key;
        final m = entry.value;
        final at = 'at yaw ${yaw.toStringAsFixed(0)}°';

        expect(m.covered, greaterThan(6000),
            reason: '$at only ${m.covered} pixels were painted');

        // The face must stay drawn in the capture's own colouring across the
        // whole range. A large placeholder share is a face that turns into the
        // viewer's purple as it rotates.
        // Nil tolerance, not a tolerant bound: the far side is drawn in the
        // surface's own colours too, so a single placeholder pixel means a
        // branch has started painting the viewer's purple over the face again.
        expect(m.skinFraction, 1.0,
            reason: '$at only ${(m.skinFraction * 100).toStringAsFixed(1)}% of '
                'the surface carries the capture\'s colouring — the rest is '
                'the viewer\'s placeholder');

        // The decisive one: almost no neighbouring pixels step by enough to read
        // as an edge. Flat per-facet shading puts an edge at every triangle.
        expect(m.edgeFraction, lessThan(0.02),
            reason: '$at ${(m.edgeFraction * 100).toStringAsFixed(2)}% of '
                'adjacent pixel pairs are hard steps');
      }

      // The frontal view is what the surface opens on, so hold it to the
      // standard the whole range is meant to reach rather than to the loosest
      // bound that happens to pass at the extreme.
      final frontal = measured[0.0]!;
      expect(frontal.maxStep, lessThan(15.0),
          reason: 'the frontal view steps '
              '${frontal.maxStep.toStringAsFixed(1)} luminance between '
              'neighbouring pixels');
      expect(frontal.edgeFraction, lessThan(0.001),
          reason: 'the frontal view is faceted: '
              '${(frontal.edgeFraction * 100).toStringAsFixed(2)}% hard steps');
    });
  });
}
