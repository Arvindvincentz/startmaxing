// lib/features/looksmaxing/data/face_vertex_color_baker.dart

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../../services/vision/face_mesh_pipeline.dart';
import '../domain/models/face_landmark_topology.dart';
import '../domain/models/face_reconstruction.dart';
import 'face_frame_aligner.dart';
import 'face_mesh_reconstructor.dart';

/// One photograph a vertex colour was sampled from.
@immutable
class ColorView {
  /// The decoded image, in RGBA bytes, [width] x [height].
  final Uint8List pixels;
  final int width;
  final int height;

  /// The still's own 478 landmarks, in that image's normalised frame — the
  /// same indices as the reconstruction's vertices.
  final List<MeshLandmark> landmarks;

  /// Mean face luminance of the still, 0..255, measured when it was captured.
  /// The photometric gain is worked out against this.
  final double meanLuminance;

  /// How much this view may contribute at all, 0..1. The frontal still starts
  /// at 1.0 and the side stills at a lower value: their colour claims are
  /// damped the way their landmark claims already are elsewhere.
  final double trust;

  const ColorView({
    required this.pixels,
    required this.width,
    required this.height,
    required this.landmarks,
    required this.meanLuminance,
    required this.trust,
  });
}

/// What the bake produced.
@immutable
class BakeResult {
  /// Three bytes per vertex: red, green, blue. Every vertex that at least one
  /// usable view saw carries a colour; the rest carry 0,0,0 and
  /// [coveredVertices] reports how many were actually filled.
  final Uint8List colors;

  /// Vertices that received at least one colour contribution.
  final int coveredVertices;

  /// The mean photometric gain applied to equalise the views, 1.0 when no
  /// equalisation was needed.
  final double appliedGain;

  /// How many bilateral smoothing passes ran over the mesh's vertex
  /// neighbourhood after sampling. 0 when smoothing was disabled.
  final int smoothingIterationsApplied;

  /// Human-readable reasons a supplied view was excluded, in order.
  final List<String> excludedViews;

  const BakeResult({
    required this.colors,
    required this.coveredVertices,
    required this.appliedGain,
    required this.excludedViews,
    required this.smoothingIterationsApplied,
  });

  bool get coveredAny => coveredVertices > 0;
}

/// Paints the fused reconstruction with the capture's own colours.
///
/// The geometry is never touched: this class only decides, for each vertex,
/// which photographs saw it and what colour they reported there.
///
/// Three rules keep the paint honest:
///
/// * **A view contributes only where it actually looked.** The facing weight is
///   the same construction the reconstruction fuses geometry with — cosine of
///   the angle between the vertex's outward normal and the view's camera
///   direction, squared — so a still that saw the left cheek at a grazing angle
///   cannot paint the right cheek with its smeared pixels.
/// * **The views must be the same face.** Every still is rigidly aligned to the
///   fused surface over the pose-stable landmark subset before it may
///   contribute, and a still that fits beyond the reconstruction's own
///   [FaceMeshReconstructor.maxAlignmentResidual] is excluded entirely — the
///   same gate the geometry itself passed, and no looser.
/// * **The views must agree on the light.** Each view's colours are rescaled by
///   one scalar gain so all views report the same mean face luminance. One
///   scalar — not per-channel, not per-region — so the equalisation can shift
///   brightness but never re-shade the face.
///
/// Sampling is the landmark identity itself: the stills are measured by the
/// same 478-landmark model as the frames, so vertex *i*'s pixel in a still is
/// that still's own landmark *i*. No projection matrix, no camera intrinsics,
/// no correspondence inference.
class FaceVertexColorBaker {
  FaceVertexColorBaker._();

  /// Distance in pixels between samples of the 3x3 blur footprint.
  static const int sampleStride = 1;

  /// How the baked colours are described wherever they are shown or stored.
  static const String captureSource =
      'colours sampled from the capture\'s own frames, smoothed across '
      'neighbouring vertices';

  /// Trust the frontal still starts with; side stills get [sideTrust].
  static const double frontalTrust = 1.0;
  static const double sideTrust = 0.7;

  /// Gain bounds: a view whose brightness must be moved further than this was
  /// shot in different light to the others, and blending it would stripe the
  /// face with exposures rather than fix them.
  static const double minGain = 0.6;
  static const double maxGain = 1.7;

  /// Bilateral smoothing passes over the vertex neighbourhood after sampling.
  ///
  /// One pass pulls each vertex a fixed step towards its neighbours' mean
  /// colour; two passes calm the sampling noise that a 3x3 pixel footprint
  /// leaves — sensor grain, compression blocks — without erasing the features
  /// the face is measured by. The smoothing is *bilateral*: a neighbour that
  /// disagrees strongly in colour contributes almost nothing, so lips stay
  /// lips and brows stay brows.
  static const int smoothingIterations = 2;

  /// Fraction of the way each vertex moves towards its neighbours' mean colour
  /// per pass, 0..1.
  static const double smoothingStep = 0.4;

  /// Colour distance, in 0..255 channel units, beyond which a neighbour is
  /// treated as a different surface and damped out of the average. Chosen
  /// around the spread that genuine skin variation produces between adjacent
  /// vertices; a lip border or brow edge exceeds it several times over.
  static const double smoothingEdgeSigma = 18.0;

  /// Bakes [views]' colours onto [mesh], or returns null when no view could
  /// contribute. [normals] are the fused surface's outward vertex normals, as
  /// [FaceMeshReconstructor.vertexNormals] produces.
  static BakeResult? bake({
    required FaceReconstruction mesh,
    required List<ColorView> views,
    required Float64List normals,
    int smoothingIterations = FaceVertexColorBaker.smoothingIterations,
  }) {
    final vertexCount = mesh.vertexCount;
    if (vertexCount == 0 || normals.length < vertexCount * 3) return null;
    if (views.isEmpty) return null;

    // The reference luminance every view is equalised to: the mean face
    // luminance of the most trusted view, which is normally the frontal one.
    var bestTrust = -1.0;
    var referenceLuminance = 128.0;
    for (final view in views) {
      if (view.trust > bestTrust) {
        bestTrust = view.trust;
        referenceLuminance = view.meanLuminance;
      }
    }

    final gains = Float64List(views.length);
    final alignments = List<FrameAlignment?>.filled(views.length, null);
    final usable = <int>[];
    final excluded = <String>[];

    for (int i = 0; i < views.length; i++) {
      final view = views[i];
      if (view.pixels.length < view.width * view.height * 4) {
        excluded.add('pixel buffer too small');
        continue;
      }
      if (view.landmarks.length < FaceLandmarkTopology.landmarkCount) {
        excluded.add('landmark set too small (${view.landmarks.length})');
        continue;
      }

      // Register the still against the fused surface over the same pose-stable
      // subset the frames aligned through, then hold it to the same residual
      // gate the geometry passed. A still that cannot be placed is not a view
      // of this face as far as colour is concerned.
      //
      // The still's landmarks are normalised into the surface's own units
      // first — divided by the still's interocular distance, exactly as the
      // capture frames are — because the aligner is rigid and a normalised
      // image coordinate (interocular ≈ 0.3) is not the same length as a
      // scale-free one (interocular = 1.0). Unnormalised, every real still
      // would fail the gate on scale alone.
      final scaleReference = _interocular(view.landmarks);
      if (scaleReference <= 1e-9) {
        excluded.add('no scale reference (iris points missing)');
        continue;
      }
      final alignment = FaceFrameAligner.solve(
        source: _normalisedPositions(view.landmarks, scaleReference),
        target: mesh.positions,
        subset: FaceLandmarkTopology.rigidAlignmentSubset,
      );
      if (alignment == null ||
          alignment.inlierCount < FaceMeshReconstructor.minAlignmentInliers ||
          alignment.residualRms >
              FaceMeshReconstructor.maxAlignmentResidual) {
        excluded.add(
          'did not fit the fused surface '
          '(residual ${alignment?.residualRms.toStringAsFixed(4) ?? 'n/a'})',
        );
        continue;
      }
      alignments[i] = alignment;

      var gain = referenceLuminance / math.max(view.meanLuminance, 1.0);
      // Clamped rather than rejected outright: a moderately over-bright view
      // still carries the right hue where it saw the face.
      gains[i] = gain.clamp(minGain, maxGain);
      usable.add(i);
    }

    if (usable.isEmpty) return null;

    final colors = Uint8List(vertexCount * 3);
    final weightTotals = Float64List(vertexCount);
    final sums = Float64List(vertexCount * 3);

    for (final i in usable) {
      final view = views[i];
      final direction = alignments[i]!.cameraDirection;

      for (int vertex = 0; vertex < vertexCount; vertex++) {
        final facing = _facingWeight(
          normals: normals,
          vertex: vertex,
          direction: direction,
        );
        if (facing <= 0.0) continue;
        final weight = view.trust * facing;
        if (weight < FaceMeshReconstructor.minVertexWeight) continue;

        final sample = _sampleColour(view: view, landmarkIndex: vertex);
        if (sample == null) continue;

        weightTotals[vertex] += weight;
        sums[vertex * 3] += weight * sample.$1 * gains[i];
        sums[(vertex * 3) + 1] += weight * sample.$2 * gains[i];
        sums[(vertex * 3) + 2] += weight * sample.$3 * gains[i];
      }
    }

    var covered = 0;
    var gainSum = 0.0;
    for (final i in usable) {
      gainSum += gains[i];
    }
    final meanGain = gainSum / usable.length;

    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final total = weightTotals[vertex];
      if (total < 1e-9) continue;
      covered++;
      final base = vertex * 3;
      colors[base] = (sums[base] / total).round().clamp(0, 255);
      colors[base + 1] = (sums[base + 1] / total).round().clamp(0, 255);
      colors[base + 2] = (sums[base + 2] / total).round().clamp(0, 255);
    }

    if (covered == 0) return null;

    // The samples are in. Smoothing across the mesh's own vertex graph calms
    // per-vertex sampling noise — the 3x3 footprint leaves grain, and two
    // frames can disagree by a few units on the same cheek — while the
    // bilateral gate keeps every real boundary: lips, brows, nostrils. It
    // never moves colour into a vertex nothing sampled, and a vertex with no
    // coloured neighbours stays exactly as measured.
    final iterationsRun = smoothingIterations <= 0
        ? 0
        : smoothVertexColors(
            colors: colors,
            vertexCount: vertexCount,
            neighbours: mesh.adjacencyOfVertices(),
            iterations: smoothingIterations,
          );

    return BakeResult(
      colors: colors,
      coveredVertices: covered,
      appliedGain: meanGain,
      excludedViews: excluded,
      smoothingIterationsApplied: iterationsRun,
    );
  }

  /// Bilateral smoothing of baked vertex colours over the mesh's own vertex
  /// graph, in place on [colors]. Returns the number of passes run.
  ///
  /// Pure and public because its contract is worth testing directly: given a
  /// colour array and the neighbourhood graph, the outcome is deterministic.
  /// Each pass moves every coloured vertex [step] of the way towards the
  /// weighted mean of its coloured neighbours, where the weight falls off with
  /// colour distance ([sigma] is the half-decay point): a neighbour that
  /// disagrees strongly is a different surface — a lip border, a brow — and
  /// contributes almost nothing. Uncoloured vertices (0,0,0) are never
  /// written, and a vertex whose neighbourhood holds no coloured point
  /// survives unchanged.
  static int smoothVertexColors({
    required Uint8List colors,
    required int vertexCount,
    required List<List<int>> neighbours,
    int iterations = smoothingIterations,
    double step = smoothingStep,
    double sigma = smoothingEdgeSigma,
  }) {
    final sigmaSquaredTimes2 = 2.0 * sigma * sigma;
    final current = Uint8List.fromList(colors);
    final next = Uint8List(colors.length);

    for (int pass = 0; pass < iterations; pass++) {
      next.setAll(0, current);
      for (int v = 0; v < vertexCount; v++) {
        final base = v * 3;
        final sum0 = current[base];
        final sum1 = current[base + 1];
        final sum2 = current[base + 2];
        if (sum0 + sum1 + sum2 == 0) continue;

        var weightSum = 0.0;
        var acc0 = 0.0, acc1 = 0.0, acc2 = 0.0;
        for (final n in neighbours[v]) {
          final nb = n * 3;
          final nSum = current[nb] + current[nb + 1] + current[nb + 2];
          if (nSum == 0) continue;
          final dr = current[nb] - current[base];
          final dg = current[nb + 1] - current[base + 1];
          final db = current[nb + 2] - current[base + 2];
          final d2 = (dr * dr) + (dg * dg) + (db * db);
          final w = math.exp(-d2 / sigmaSquaredTimes2);
          weightSum += w;
          acc0 += w * current[nb];
          acc1 += w * current[nb + 1];
          acc2 += w * current[nb + 2];
        }
        if (weightSum < 1e-9) continue;

        next[base] = (sum0 + (step * ((acc0 / weightSum) - sum0)))
            .round()
            .clamp(0, 255);
        next[base + 1] = (sum1 + (step * ((acc1 / weightSum) - sum1)))
            .round()
            .clamp(0, 255);
        next[base + 2] = (sum2 + (step * ((acc2 / weightSum) - sum2)))
            .round()
            .clamp(0, 255);
      }
      current.setAll(0, next);
    }
    colors.setAll(0, current);
    return iterations;
  }

  /// Decodes [file]'s pixels, or null when the image is unreadable.
  ///
  /// The decode is bounded exactly as the texture path's is — at most
  /// [maxDimension] on the long side, both axes scaled together — so the pixel
  /// buffer this returns lands on the same grid the landmark source measures
  /// against, and normalised coordinates point at the right pixels.
  static Future<ColorPixels?> decodePixels(
    File file, {
    int maxDimension = 1280,
  }) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(await file.readAsBytes());
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final longest = math.max(descriptor.width, descriptor.height);
      final scale = longest > maxDimension ? maxDimension / longest : 1.0;
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
        targetHeight: math.max(1, (descriptor.height * scale).round()),
      );
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width;
      final height = image.height;
      image.dispose();

      if (data == null) return null;
      final full = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      return ColorPixels(
        pixels: Uint8List.fromList(full),
        width: width,
        height: height,
      );
    } catch (e) {
      debugPrint('[FaceVertexColorBaker] Pixel decode failed: $e');
      return null;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// Mean face luminance of [image]'s centre half, 0..255.
  ///
  /// The same centre-region convention the capture pipeline's exposure gates
  /// use, so the gain equalises against the same figure the scan was admitted
  /// on. Recomputed from the decoded still rather than carried over from the
  /// stream frame: the saved still's exposure is the one the pixels actually
  /// have.
  static double meanFaceLuminance(ColorPixels image) {
    final w = image.width, h = image.height;
    if (w < 8 || h < 8) return 128.0;
    final x0 = w ~/ 4, x1 = w - (w ~/ 4);
    final y0 = h ~/ 4, y1 = h - (h ~/ 4);
    var sum = 0.0;
    var count = 0;
    for (int y = y0; y < y1; y++) {
      for (int x = x0; x < x1; x++) {
        final offset = ((y * w) + x) * 4;
        if (offset + 2 >= image.pixels.length) continue;
        sum += (0.299 * image.pixels[offset]) +
            (0.587 * image.pixels[offset + 1]) +
            (0.114 * image.pixels[offset + 2]);
        count++;
      }
    }
    return count == 0 ? 128.0 : sum / count;
  }

  // ---------------------------------------------------------------------------
  // Internals
  // ---------------------------------------------------------------------------

  /// The view's landmarks as a flat position array, scaled into the surface's
  /// scale-free units by [scaleReference].
  static Float64List _normalisedPositions(
    List<MeshLandmark> landmarks,
    double scaleReference,
  ) {
    final positions = Float64List(landmarks.length * 3);
    for (int i = 0; i < landmarks.length; i++) {
      positions[i * 3] = landmarks[i].x / scaleReference;
      positions[(i * 3) + 1] = landmarks[i].y / scaleReference;
      positions[(i * 3) + 2] = landmarks[i].z / scaleReference;
    }
    return positions;
  }

  /// The view's interocular distance in its own units, matching how the capture
  /// frames normalise themselves.
  static double _interocular(List<MeshLandmark> landmarks) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (landmarks.length <= b) return 0.0;
    final dx = landmarks[b].x - landmarks[a].x;
    final dy = landmarks[b].y - landmarks[a].y;
    final dz = landmarks[b].z - landmarks[a].z;
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }

  /// How much a view can be believed about one vertex — the reconstruction's
  /// own facing weight, verbatim.
  static double _facingWeight({
    required Float64List normals,
    required int vertex,
    required (double, double, double) direction,
  }) {
    final nx = normals[vertex * 3];
    final ny = normals[(vertex * 3) + 1];
    final nz = normals[(vertex * 3) + 2];
    if ((nx * nx) + (ny * ny) + (nz * nz) < 1e-12) return 1.0;
    final cos = (nx * direction.$1) + (ny * direction.$2) + (nz * direction.$3);
    if (cos <= 0.0) return 0.0;
    return cos * cos;
  }

  /// The colour of one landmark in a view, as the mean of its 3x3 pixel
  /// neighbourhood, in (red, green, blue). Null when the neighbourhood leaves
  /// the image.
  ///
  /// The footprint blurs past single-pixel noise — sensor grain, compression —
  /// without widening enough to bleed colour across a landmark-sized gap: at
  /// scan distances a 3x3 patch is far smaller than the distance between
  /// neighbouring landmarks.
  static (double, double, double)? _sampleColour({
    required ColorView view,
    required int landmarkIndex,
    int stride = sampleStride,
  }) {
    final landmark = view.landmarks[landmarkIndex];
    final px = (landmark.x * view.width).round();
    final py = (landmark.y * view.height).round();
    if (px < stride ||
        py < stride ||
        px + stride >= view.width ||
        py + stride >= view.height) {
      return null;
    }

    var r = 0.0, g = 0.0, b = 0.0;
    var count = 0;
    for (int dy = -stride; dy <= stride; dy++) {
      for (int dx = -stride; dx <= stride; dx++) {
        final offset = (((py + dy) * view.width) + (px + dx)) * 4;
        if (offset + 2 >= view.pixels.length) continue;
        r += view.pixels[offset];
        g += view.pixels[offset + 1];
        b += view.pixels[offset + 2];
        count++;
      }
    }
    if (count == 0) return null;
    return (r / count, g / count, b / count);
  }
}

/// A decoded image's RGBA pixels and their grid.
@immutable
class ColorPixels {
  final Uint8List pixels;
  final int width;
  final int height;

  const ColorPixels({
    required this.pixels,
    required this.width,
    required this.height,
  });
}
