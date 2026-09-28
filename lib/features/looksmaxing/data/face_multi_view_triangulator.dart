// lib/features/looksmaxing/data/face_multi_view_triangulator.dart

import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/models/face_capture_frame.dart';

/// One frame's contribution to the multi-view solve: where each landmark
/// actually appeared, and an initial guess at how the camera sat relative to the
/// face when it did.
///
/// The projections are the model's own normalised landmark coordinates turned
/// back into a physical grid — pixels, divided by that frame's pixel interocular
/// distance so every view is in the same units. They are deliberately *not* the
/// model's z channel: x and y are what the camera measured, and depth is what
/// this class recovers from how those measurements move as the head turns.
class TriangulationView {
  /// Two numbers per vertex, in frame units (pixels per interocular distance).
  final Float64List projections;

  /// The raw pixel-space projections, kept for the residual report.
  final Float64List pixelProjections;

  /// Row-major 3x3 starting rotation mapping the reconstruction's own frame into
  /// this frame's camera axes: `x_camera ≈ rotation * x_reconstruction`. An
  /// estimate, refined by the solve.
  final Float64List rotation;

  /// Direction from the face towards this frame's camera, in the
  /// reconstruction's frame. The same quantity the fusion's facing weight uses.
  final (double, double, double) cameraDirection;

  /// Sharpness-derived weight in [0.25, 1], as the fusion uses.
  final double qualityWeight;

  /// Alignment-residual-derived weight in (0, 1].
  final double agreementWeight;

  /// True when [rotation] started from the plugin's geometry fit rather than
  /// from the app's own rigid alignment.
  final bool rotationFromPoseFit;

  final int frameId;
  final int binIndex;
  final double yawDeg;
  final int vertexCount;

  const TriangulationView({
    required this.projections,
    required this.pixelProjections,
    required this.rotation,
    required this.cameraDirection,
    required this.qualityWeight,
    required this.agreementWeight,
    required this.rotationFromPoseFit,
    required this.frameId,
    required this.binIndex,
    required this.yawDeg,
    required this.vertexCount,
  });

  double get baseWeight => qualityWeight * agreementWeight;
}

/// What the triangulation produced.
class TriangulationResult {
  /// Flat vertex positions in the reconstruction's frame, at whatever scale the
  /// inputs carried. The caller normalises; this class never invents a unit.
  final Float64List positions;

  /// Number of views that survived for each vertex.
  final Uint8List viewCounts;

  /// Weighted RMS reprojection residual per vertex, in frame units.
  final Float64List residuals;

  /// Vertices whose normal matrix was well enough conditioned to solve for a
  /// genuine 3-D position. A vertex seen by two nearly identical rotations is
  /// *not* resolved: its depth is unobservable, and it keeps the position the
  /// Procrustes pass gave it.
  final Uint8List resolved;

  final int iterations;

  /// Mean reprojection residual over resolved vertices, in frame units (so it is
  /// a fraction of an interocular distance, comparable with the fusion's own
  /// residual figures).
  final double residualRms;

  /// Typical per-view projection scale. Near 1.0 means the frames were captured
  /// at similar distances, which the frame-unit normalisation makes explicit.
  final double meanScale;

  final int viewsUsed;
  final int resolvedVertices;
  final int unresolvedVertices;

  /// How far the views' rotations moved from the estimate they started at,
  /// averaged over the views, in degrees. A large figure says the starting pose
  /// was wrong and the projections corrected it.
  final double meanPoseRefinementDeg;

  /// The starting poses' mean reprojection residual minus the final one, in
  /// frame units. Positive means the solve bought a better fit than it started
  /// with — the only reason to trust the depth it produced.
  final double residualImprovement;

  /// The solved pose of each view, in the order the views were given, so a
  /// caller can report per-frame provenance and compute each frame's own fit.
  final List<Float64List> solvedRotations;

  /// The solved projection scale and 2D offset of each view.
  final Float64List solvedScales;
  final Float64List solvedOffsets;

  /// The weight each view ended with at each vertex. Kept so a per-frame audit
  /// measures a view on the vertices it actually saw — a mean over every vertex
  /// would be dominated by the far cheek the view was right to ignore, and would
  /// report a good view as a bad one.
  final List<Float64List> solvedWeights;

  const TriangulationResult({
    required this.positions,
    required this.viewCounts,
    required this.residuals,
    required this.resolved,
    required this.iterations,
    required this.residualRms,
    required this.meanScale,
    required this.viewsUsed,
    required this.resolvedVertices,
    required this.unresolvedVertices,
    required this.meanPoseRefinementDeg,
    required this.residualImprovement,
    required this.solvedRotations,
    required this.solvedScales,
    required this.solvedOffsets,
    required this.solvedWeights,
  });
}

/// Recovers one face in three dimensions by **triangulating the same landmarks
/// across frames whose relative rotation is solved for**.
///
/// This is the difference between a reconstruction and a relief. MediaPipe's
/// landmarks are a *canonical* face fitted to each frame: its `x` and `y` are
/// that model's projection, so they carry the pose, but its `z` is the model's
/// own relative depth and carries almost nothing about the person. Averaging
/// those z values — however many frames contributed — returns the model's face.
///
/// What does carry the person is the way a landmark's *projected* position moves
/// as the head turns. Under a scaled-orthographic projection of a rotation `A`, a
/// point at depth `z` moves in the image by roughly `z·sin(Δθ)`: measure the same
/// landmark at two poses and its depth is determined. So this class solves,
/// jointly,
///
/// * `x_v` — one 3-D position per vertex,
/// * `s_f`, `t_f` — one scale and 2-D offset per frame, and
/// * `A_f` — one rotation per frame,
///
/// against the constraint `projection_v_f ≈ s_f · P · A_f · x_v + t_f`, with `P`
/// the drop-the-depth operator, alternating the three blocks to convergence.
/// Depth enters only through the rotation, which is why a scan that never turned
/// has no depth to recover and says so instead of guessing.
///
/// **Where the rotation comes from, and why it is solved here.** The obvious
/// source is the app's own rigid alignment of the frames' landmark clouds — and
/// it is what each view starts from — but it is not a head pose. MediaPipe's `z`
/// is a *canonical* model's relief: it describes the face as if it were facing
/// the camera and barely changes as the head turns (measured on real captured
/// frames, the nose tip's normalised depth stays within 0.35–0.53 of an
/// interocular distance from −17.5° to +38.5° of yaw, while the outline points
/// slide along the visible contour). A cloud whose two in-plane axes rotate and
/// whose depth axis does not is not a rigid rotation of the frontal cloud, so a
/// Horn fit of it approximates the turn rather than measuring it. The plugin's
/// geometry fit has the same limitation from the other side: its matrix is in a
/// camera basis of its own, fitted to that same non-rotating depth.
///
/// So the rotation is *estimated from the projections themselves*, by
/// orthographic pose refinement: with the shape and each view's scale and offset
/// held, the three rotation parameters that best explain where the landmarks
/// actually appeared are solved from the residual's own Jacobian. That is
/// self-consistent — every number is in the reconstruction's own axes — and it is
/// verifiable, because the residual the refinement improves is reported next to
/// the result.
///
/// Three properties are deliberate:
///
/// * **Deterministic.** Fixed iteration order, no sampling, no randomness: the
///   same frames in any order give the same surface to within floating point.
/// * **Honest about rank.** A vertex seen by two frames of nearly the same pose
///   has an unobservable depth. Its normal matrix is rank-deficient, the solve
///   detects it, and the vertex keeps the position the Procrustes pass gave it
///   and is reported as unresolved rather than silently flattened.
/// * **Unit-free.** Only projection *relative* to each frame's interocular
///   distance is ever used, so nothing here claims a millimetre.
class FaceMultiViewTriangulator {
  /// Version of this maths. Bumped when a change would move stored numbers.
  static const int algorithmVersion = 2;

  /// Fewest views from which a vertex's depth can be solved at all.
  static const int minimumViews = 2;

  /// Most alternate-and-update rounds.
  static const int maxIterations = 8;

  /// Mean vertex movement, in frame units, below which a run has converged.
  static const double convergenceTolerance = 2e-5;

  /// Smallest eigenvalue ratio (λmin / λmax) of a vertex's normal matrix at
  /// which its depth is treated as observable. Below this the views are
  /// effectively one viewpoint and the solve is left to the prior.
  static const double minimumConditioning = 0.01;

  /// Ridge towards the Procrustes position, as a share of the normal matrix's
  /// mean diagonal. Large enough to keep a barely-observed vertex sane, small
  /// enough that a well-observed one is untouched.
  static const double ridgeFraction = 0.02;

  /// Reprojection residual, in frame units, at which a view's contribution to a
  /// vertex is Huber-downweighted.
  static const double residualTolerance = 0.03;

  /// Residual, in frame units, at which a view is treated as a mismatch — a
  /// different face part, or a landmark the model misplaced.
  static const double outlierTolerance = 0.12;

  /// Huber constant, matching the rigid aligner so the two robustifiers agree.
  static const double huberK = 1.345;

  /// Weight below which a view's contribution to a vertex is dropped.
  static const double minimumWeight = 0.05;

  /// Largest rotation correction one refinement step may apply, in degrees.
  /// Keeps a single ambiguous frame from spinning to fit noise.
  static const double maxRotationStepDeg = 8.0;

  /// Triangulates [initialPositions] against [views].
  ///
  /// [initialPositions] is the Procrustes fusion's answer: the starting shape, in
  /// the units and frame the result is returned in. [normals], when given, are
  /// the starting surface's outward vertex normals, used exactly as the fusion
  /// uses them — a view that could not see a vertex must not be believed about
  /// it. Returns null when too few views carry projections, which leaves the
  /// caller on the Procrustes result rather than on an empty surface.
  static TriangulationResult? triangulate({
    required List<TriangulationView> views,
    required Float64List initialPositions,
    required int vertexCount,
    Float64List? normals,
    int iterations = maxIterations,
  }) {
    if (views.length < minimumViews) return null;
    if (initialPositions.length < vertexCount * 3) return null;

    final positions = Float64List.fromList(initialPositions);
    final rotations = [
      for (final view in views) Float64List.fromList(view.rotation),
    ];
    final startRotations = [
      for (final view in views) Float64List.fromList(view.rotation),
    ];
    final scales = Float64List(views.length)..fillRange(0, views.length, 1.0);
    final offsets = Float64List(views.length * 2);

    // Working weights, one per (view, vertex): the view's own quality, times the
    // agreement its alignment achieved, times whether it could see the vertex at
    // all.
    final weights = List<Float64List>.generate(
      views.length,
      (_) => Float64List(vertexCount),
    );
    for (int f = 0; f < views.length; f++) {
      final view = views[f];
      final base = view.baseWeight;
      for (int v = 0; v < vertexCount; v++) {
        weights[f][v] = base * _facingWeight(normals, v, view.cameraDirection);
      }
    }

    var iterationsRun = 0;
    var movement = 0.0;
    var startResidual = 0.0;

    for (int iteration = 0; iteration < iterations; iteration++) {
      iterationsRun = iteration + 1;

      // --- Pose block: scale, offset and rotation for every view. ---
      _solveViewScales(
        views: views,
        rotations: rotations,
        positions: positions,
        weights: weights,
        vertexCount: vertexCount,
        scales: scales,
        offsets: offsets,
      );
      for (int f = 0; f < views.length; f++) {
        _refineViewRotation(
          view: views[f],
          rotation: rotations[f],
          positions: positions,
          weights: weights[f],
          vertexCount: vertexCount,
          scale: scales[f],
          offsetU: offsets[f * 2],
          offsetV: offsets[(f * 2) + 1],
        );
      }
      _solveViewScales(
        views: views,
        rotations: rotations,
        positions: positions,
        weights: weights,
        vertexCount: vertexCount,
        scales: scales,
        offsets: offsets,
      );

      if (iteration == 0) {
        startResidual = _meanResidual(
          views: views,
          rotations: rotations,
          positions: initialPositions,
          weights: weights,
          vertexCount: vertexCount,
        );
      }

      // --- Shape block: each vertex's 3-D position, poses held fixed. ---
      movement = _solveShapes(
        views: views,
        rotations: rotations,
        positions: positions,
        weights: weights,
        vertexCount: vertexCount,
        scales: scales,
        offsets: offsets,
      );

      // --- Robust reweighting against this iteration's own residual. ---
      _reweight(
        views: views,
        rotations: rotations,
        positions: positions,
        weights: weights,
        vertexCount: vertexCount,
        scales: scales,
        offsets: offsets,
      );

      if (movement < convergenceTolerance) break;
    }

    // Final statistics against the converged geometry and poses.
    final counts = Uint8List(vertexCount);
    final residuals = Float64List(vertexCount);
    final resolved = Uint8List(vertexCount);
    var resolvedCount = 0;
    var residualSum = 0.0;
    var residualCount = 0;

    for (int v = 0; v < vertexCount; v++) {
      var weightSum = 0.0;
      var squaredSum = 0.0;
      var count = 0;
      var a00 = 0.0, a01 = 0.0, a02 = 0.0;
      var a11 = 0.0, a12 = 0.0, a22 = 0.0;

      for (int f = 0; f < views.length; f++) {
        final weight = weights[f][v];
        if (weight < minimumWeight) continue;
        final rotation = rotations[f];
        final s = scales[f];
        final m00 = rotation[0] * s;
        final m01 = rotation[1] * s;
        final m02 = rotation[2] * s;
        final m10 = rotation[3] * s;
        final m11 = rotation[4] * s;
        final m12 = rotation[5] * s;
        a00 += weight * ((m00 * m00) + (m10 * m10));
        a01 += weight * ((m00 * m01) + (m10 * m11));
        a02 += weight * ((m00 * m02) + (m10 * m12));
        a11 += weight * ((m01 * m01) + (m11 * m11));
        a12 += weight * ((m01 * m02) + (m11 * m12));
        a22 += weight * ((m02 * m02) + (m12 * m12));

        final u = _projectU(views[f], rotation, v, positions, s, offsets[f * 2]);
        final w = _projectV(
          views[f],
          rotation,
          v,
          positions,
          s,
          offsets[(f * 2) + 1],
        );
        final du = u - views[f].projections[v * 2];
        final dv = w - views[f].projections[(v * 2) + 1];
        squaredSum += weight * ((du * du) + (dv * dv));
        weightSum += weight;
        count++;
      }

      counts[v] = count > 255 ? 255 : count;
      if (count == 0 || weightSum <= 0) continue;
      residuals[v] = math.sqrt(squaredSum / weightSum);
      residualSum += residuals[v];
      residualCount++;

      // A vertex counts as resolved only when at least two views supported it
      // with a rotational baseline wide enough to observe depth. Two frames of
      // the same pose give a rank-2 system: the solve then returned the ridge's
      // own prior, and calling that a measurement is exactly the dishonesty this
      // app is built to avoid.
      if (count >= minimumViews &&
          conditionRatio(a00, a01, a02, a11, a12, a22) >=
              minimumConditioning) {
        resolved[v] = 1;
        resolvedCount++;
      }
    }

    var scaleSum = 0.0;
    for (final scale in scales) {
      scaleSum += scale;
    }

    var refinementSum = 0.0;
    for (int f = 0; f < views.length; f++) {
      refinementSum += rotationDisagreementDeg(startRotations[f], rotations[f]);
    }

    final finalResidual = _meanResidual(
      views: views,
      rotations: rotations,
      positions: positions,
      weights: weights,
      vertexCount: vertexCount,
    );

    return TriangulationResult(
      positions: positions,
      viewCounts: counts,
      residuals: residuals,
      resolved: resolved,
      iterations: iterationsRun,
      residualRms: residualCount == 0 ? 0.0 : residualSum / residualCount,
      meanScale: views.isEmpty ? 1.0 : scaleSum / views.length,
      viewsUsed: views.length,
      resolvedVertices: resolvedCount,
      unresolvedVertices: vertexCount - resolvedCount,
      meanPoseRefinementDeg:
          views.isEmpty ? 0.0 : refinementSum / views.length,
      residualImprovement: startResidual - finalResidual,
      solvedRotations: rotations,
      solvedScales: scales,
      solvedOffsets: offsets,
      solvedWeights: weights,
    );
  }

  /// Mean reprojection residual of one view against [positions], with its own
  /// solved scale and offset. The number a per-frame audit wants: a view whose
  /// landmarks do not land on the shared surface is the view to distrust.
  static double viewMeanResidual({
    required TriangulationView view,
    required Float64List rotation,
    required double scale,
    required double offsetU,
    required double offsetV,
    required Float64List positions,
    required int vertexCount,
    Float64List? weights,
  }) {
    var total = 0.0;
    var count = 0;
    for (int v = 0; v < vertexCount; v++) {
      if (weights != null && weights[v] < minimumWeight) continue;
      total += _reprojectionResidual(
        view: view,
        rotation: rotation,
        vertex: v,
        positionX: positions[v * 3],
        positionY: positions[(v * 3) + 1],
        positionZ: positions[(v * 3) + 2],
        scale: scale,
        offsetU: offsetU,
        offsetV: offsetV,
      );
      count++;
    }
    return count == 0 ? 0.0 : total / count;
  }

  /// Candidate turns a view's starting pose is searched over when nothing better
  /// is on hand. Symmetric, so the model's own sign convention for a turn never
  /// has to be known: the projections pick the sign.
  static const List<double> defaultInitialYawCandidatesDeg = [
    -40.0, -30.0, -20.0, -10.0, 0.0, 10.0, 20.0, 30.0, 40.0,
  ];

  /// Rotation about the vertical axis, in degrees, in the reconstruction's own
  /// axes — the starting guess a scan's turning frames are built from.
  static Float64List rotationAboutYDeg(double degrees) {
    final radians = degrees * math.pi / 180.0;
    final c = math.cos(radians);
    final s = math.sin(radians);
    return Float64List.fromList([c, 0.0, s, 0.0, 1.0, 0.0, -s, 0.0, c]);
  }

  /// Solves each view's starting pose from its projections alone.
  ///
  /// A capture whose frames have no usable pose — which is every capture on a
  /// device whose landmark model reports a canonical depth, because such a
  /// frame's landmark cloud is not a rigid rotation of any other's — would
  /// otherwise have no starting point at all. Each view is therefore fitted
  /// independently against the starting shape, from a small set of candidate
  /// turns, and the best fit wins. It costs a few thousand multiply-adds per
  /// frame and it needs nothing the capture did not already measure.
  static List<Float64List>? solveInitialRotations({
    required List<TriangulationView> views,
    required Float64List startShape,
    required int vertexCount,
    List<double> candidatesDeg = defaultInitialYawCandidatesDeg,
    int refineSteps = 14,
  }) {
    if (views.isEmpty) return null;
    if (startShape.length < vertexCount * 3) return null;

    final solved = <Float64List>[];
    for (final view in views) {
      final weights = Float64List(vertexCount)..fillRange(0, vertexCount, 1.0);
      Float64List? best;
      var bestResidual = double.infinity;
      for (final candidate in candidatesDeg) {
        final rotation = rotationAboutYDeg(candidate);
        var scale = 1.0;
        var offsetU = 0.0;
        var offsetV = 0.0;
        for (int step = 0; step < 4; step++) {
          _fitScaleOffset(
            view: view,
            rotation: rotation,
            positions: startShape,
            weights: weights,
            vertexCount: vertexCount,
            scale: scale,
            offsetU: offsetU,
            offsetV: offsetV,
          );
          final fitted = _fitScaleOffsetResult;
          scale = fitted.$1;
          offsetU = fitted.$2;
          offsetV = fitted.$3;
          _refineViewRotation(
            view: view,
            rotation: rotation,
            positions: startShape,
            weights: weights,
            vertexCount: vertexCount,
            scale: scale,
            offsetU: offsetU,
            offsetV: offsetV,
            steps: refineSteps,
          );
        }
        final residual = viewMeanResidual(
          view: view,
          rotation: rotation,
          scale: scale,
          offsetU: offsetU,
          offsetV: offsetV,
          positions: startShape,
          vertexCount: vertexCount,
        );
        if (residual < bestResidual) {
          bestResidual = residual;
          best = Float64List.fromList(rotation);
        }
      }
      if (best == null || !bestResidual.isFinite) return null;
      solved.add(best);
    }
    return solved;
  }

  /// Last fitted scale and offset from [_fitScaleOffset]. A tiny out-parameter
  /// rather than a tuple allocation per vertex loop.
  static (double, double, double) _fitScaleOffsetResult =
      (1.0, 0.0, 0.0);

  /// Weighted 2-D similarity fit of `scale · P·A·x + t` to a view's projections,
  /// with the shape and rotation held. Records the result for the caller.
  static void _fitScaleOffset({
    required TriangulationView view,
    required Float64List rotation,
    required Float64List positions,
    required Float64List weights,
    required int vertexCount,
    required double scale,
    required double offsetU,
    required double offsetV,
  }) {
    var sumW = 0.0;
    var sumQx = 0.0, sumQy = 0.0, sumPx = 0.0, sumPy = 0.0;
    for (int v = 0; v < vertexCount; v++) {
      final w = weights[v];
      if (w < minimumWeight) continue;
      final x = positions[v * 3];
      final y = positions[(v * 3) + 1];
      final z = positions[(v * 3) + 2];
      sumW += w;
      sumQx +=
          w * ((rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z));
      sumQy +=
          w * ((rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z));
      sumPx += w * view.projections[v * 2];
      sumPy += w * view.projections[(v * 2) + 1];
    }
    if (sumW < 1e-9) {
      _fitScaleOffsetResult = (scale, offsetU, offsetV);
      return;
    }
    final meanQx = sumQx / sumW;
    final meanQy = sumQy / sumW;
    final meanPx = sumPx / sumW;
    final meanPy = sumPy / sumW;

    var numerator = 0.0;
    var denominator = 0.0;
    for (int v = 0; v < vertexCount; v++) {
      final w = weights[v];
      if (w < minimumWeight) continue;
      final x = positions[v * 3];
      final y = positions[(v * 3) + 1];
      final z = positions[(v * 3) + 2];
      final qx =
          ((rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z)) - meanQx;
      final qy =
          ((rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z)) - meanQy;
      final px = view.projections[v * 2] - meanPx;
      final py = view.projections[(v * 2) + 1] - meanPy;
      numerator += w * ((qx * px) + (qy * py));
      denominator += w * ((qx * qx) + (qy * qy));
    }
    final fitted = denominator > 1e-12 ? numerator / denominator : scale;
    if (!fitted.isFinite || fitted <= 0.05 || fitted > 20.0) {
      _fitScaleOffsetResult = (scale, offsetU, offsetV);
      return;
    }
    _fitScaleOffsetResult =
        (fitted, meanPx - (fitted * meanQx), meanPy - (fitted * meanQy));
  }

  // ---------------------------------------------------------------------------
  // Weights
  // ---------------------------------------------------------------------------

  /// How much a view can be believed about one vertex: the square of the cosine
  /// between the vertex's outward normal and the direction that view's camera
  /// sat in. A vertex facing away from a frame was not seen by it, whatever the
  /// model reported for it. With no normals on hand every vertex counts as
  /// visible, which is the same rule the fusion applies to a topology it cannot
  /// orient.
  static double _facingWeight(
    Float64List? normals,
    int vertex,
    (double, double, double) direction,
  ) {
    if (normals == null || (vertex * 3) + 2 >= normals.length) return 1.0;
    final nx = normals[vertex * 3];
    final ny = normals[(vertex * 3) + 1];
    final nz = normals[(vertex * 3) + 2];
    if ((nx * nx) + (ny * ny) + (nz * nz) < 1e-12) return 1.0;
    final cos = (nx * direction.$1) + (ny * direction.$2) + (nz * direction.$3);
    if (cos <= 0.0) return 0.0;
    return cos * cos;
  }

  // ---------------------------------------------------------------------------
  // Pose block
  // ---------------------------------------------------------------------------

  /// Solves each view's projection scale and 2-D offset.
  ///
  /// With the shape and rotation fixed, the projection of every vertex is a known
  /// 2-D point `q_v = P·A_f·x_v` and the observation is `p_v`. Fitting
  /// `s·q + t = p` is a weighted 2-D similarity fit with no rotation, which has a
  /// closed form.
  static void _solveViewScales({
    required List<TriangulationView> views,
    required List<Float64List> rotations,
    required Float64List positions,
    required List<Float64List> weights,
    required int vertexCount,
    required Float64List scales,
    required Float64List offsets,
  }) {
    for (int f = 0; f < views.length; f++) {
      final rotation = rotations[f];
      final weight = weights[f];

      var sumW = 0.0;
      var sumQx = 0.0, sumQy = 0.0, sumPx = 0.0, sumPy = 0.0;
      for (int v = 0; v < vertexCount; v++) {
        final w = weight[v];
        if (w < minimumWeight) continue;
        final x = positions[v * 3];
        final y = positions[(v * 3) + 1];
        final z = positions[(v * 3) + 2];
        sumW += w;
        sumQx += w * ((rotation[0] * x) + (rotation[1] * y) + (rotation[2] * z));
        sumQy += w * ((rotation[3] * x) + (rotation[4] * y) + (rotation[5] * z));
        sumPx += w * views[f].projections[v * 2];
        sumPy += w * views[f].projections[(v * 2) + 1];
      }
      if (sumW < 1e-9) {
        scales[f] = 1.0;
        offsets[f * 2] = 0.0;
        offsets[(f * 2) + 1] = 0.0;
        continue;
      }
      final meanQx = sumQx / sumW;
      final meanQy = sumQy / sumW;
      final meanPx = sumPx / sumW;
      final meanPy = sumPy / sumW;

      var numerator = 0.0;
      var denominator = 0.0;
      for (int v = 0; v < vertexCount; v++) {
        final w = weight[v];
        if (w < minimumWeight) continue;
        final x = positions[v * 3];
        final y = positions[(v * 3) + 1];
        final z = positions[(v * 3) + 2];
        final qx = ((rotation[0] * x) +
                (rotation[1] * y) +
                (rotation[2] * z)) -
            meanQx;
        final qy = ((rotation[3] * x) +
                (rotation[4] * y) +
                (rotation[5] * z)) -
            meanQy;
        final px = views[f].projections[v * 2] - meanPx;
        final py = views[f].projections[(v * 2) + 1] - meanPy;
        numerator += w * ((qx * px) + (qy * py));
        denominator += w * ((qx * qx) + (qy * qy));
      }

      final scale = denominator > 1e-12 ? numerator / denominator : 1.0;
      // A non-positive or absurd scale is a fit that went wrong — usually a view
      // whose weights collapsed. Keeping the previous scale is the honest
      // fallback; the view's residual then shows up in the report.
      if (!scale.isFinite || scale <= 0.05 || scale > 20.0) continue;
      scales[f] = scale;
      offsets[f * 2] = meanPx - (scale * meanQx);
      offsets[(f * 2) + 1] = meanPy - (scale * meanQy);
    }
  }

  /// Refines one view's rotation against its projections.
  ///
  /// Gauss-Newton on three parameters with the shape, scale and offset held:
  /// perturbing the rotation in its own body frame as `A ← A·(1 + [δω]×)` moves a
  /// vertex's camera-space position by `−A·[x]×·δω`, whose projection is the
  /// Jacobian. Solving the 2N×3 weighted system once per step is enough for a
  /// feature-rich face; two steps are run, each capped so a single ambiguous
  /// frame cannot spin to fit noise.
  static void _refineViewRotation({
    required TriangulationView view,
    required Float64List rotation,
    required Float64List positions,
    required Float64List weights,
    required int vertexCount,
    required double scale,
    required double offsetU,
    required double offsetV,
    int steps = 2,
  }) {
    for (int step = 0; step < steps; step++) {
      const r0 = 0, r1 = 1, r2 = 2, r3 = 3, r4 = 4, r5 = 5;

      var a00 = 0.0, a01 = 0.0, a02 = 0.0;
      var a11 = 0.0, a12 = 0.0, a22 = 0.0;
      var b0 = 0.0, b1 = 0.0, b2 = 0.0;
      var seen = 0.0;

      for (int v = 0; v < vertexCount; v++) {
        final w = weights[v];
        if (w < minimumWeight) continue;
        final x = positions[v * 3];
        final y = positions[(v * 3) + 1];
        final z = positions[(v * 3) + 2];

        final rx =
            (rotation[r0] * x) + (rotation[r1] * y) + (rotation[r2] * z);
        final ry =
            (rotation[r3] * x) + (rotation[r4] * y) + (rotation[r5] * z);
        final px = (scale * rx) + offsetU;
        final py = (scale * ry) + offsetV;
        final ex = px - view.projections[v * 2];
        final ey = py - view.projections[(v * 2) + 1];

        // J = −(row0, row1) of A·[x]×, i.e. the 2x3 derivative of the projected
        // point with respect to the body-frame rotation increment.
        final j00 = -((rotation[r1] * z) - (rotation[r2] * y));
        final j01 = -((-rotation[r0] * z) + (rotation[r2] * x));
        final j02 = -((rotation[r0] * y) - (rotation[r1] * x));
        final j10 = -((rotation[r4] * z) - (rotation[r5] * y));
        final j11 = -((-rotation[r3] * z) + (rotation[r5] * x));
        final j12 = -((rotation[r3] * y) - (rotation[r4] * x));

        final ws = w * scale * scale;
        a00 += ws * ((j00 * j00) + (j10 * j10));
        a01 += ws * ((j00 * j01) + (j10 * j11));
        a02 += ws * ((j00 * j02) + (j10 * j12));
        a11 += ws * ((j01 * j01) + (j11 * j11));
        a12 += ws * ((j01 * j02) + (j11 * j12));
        a22 += ws * ((j02 * j02) + (j12 * j12));

        final wb = w * scale;
        b0 -= wb * ((j00 * ex) + (j10 * ey));
        b1 -= wb * ((j01 * ex) + (j11 * ey));
        b2 -= wb * ((j02 * ex) + (j12 * ey));
        seen += w;
      }

      if (seen < 1e-9) return;
      final delta = _solveSymmetric3(
        a00, a01, a02, a11, a12, a22,
        b0, b1, b2,
      );
      if (delta == null) return;

      var (dx, dy, dz) = delta;
      final magnitude = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
      final limit = maxRotationStepDeg * math.pi / 180.0;
      if (!magnitude.isFinite) return;
      if (magnitude > limit) {
        final factor = limit / magnitude;
        dx *= factor;
        dy *= factor;
        dz *= factor;
      }

      // A ← A·(1 + [δω]×), then re-orthonormalised: an accumulated rotation must
      // stay a rotation, or the projection stops being a camera at all.
      final updated = Float64List(9);
      for (int row = 0; row < 3; row++) {
        final ax = rotation[row * 3];
        final ay = rotation[(row * 3) + 1];
        final az = rotation[(row * 3) + 2];
        updated[row * 3] = ax + ((ay * dz) - (az * dy));
        updated[(row * 3) + 1] = ay + ((az * dx) - (ax * dz));
        updated[(row * 3) + 2] = az + ((ax * dy) - (ay * dx));
      }
      _orthonormalise(updated, rotation);
    }
  }

  /// Gram-Schmidt on the rows, so a slightly-scaled or skewed rotation matrix
  /// becomes a proper rotation with no reflection.
  static void _orthonormalise(Float64List source, Float64List out) {
    var x0 = source[0], x1 = source[1], x2 = source[2];
    var norm = math.sqrt((x0 * x0) + (x1 * x1) + (x2 * x2));
    if (norm < 1e-12) return;
    x0 /= norm;
    x1 /= norm;
    x2 /= norm;

    var y0 = source[3], y1 = source[4], y2 = source[5];
    final projection = (y0 * x0) + (y1 * x1) + (y2 * x2);
    y0 -= projection * x0;
    y1 -= projection * x1;
    y2 -= projection * x2;
    norm = math.sqrt((y0 * y0) + (y1 * y1) + (y2 * y2));
    if (norm < 1e-12) return;
    y0 /= norm;
    y1 /= norm;
    y2 /= norm;

    final z0 = (x1 * y2) - (x2 * y1);
    final z1 = (x2 * y0) - (x0 * y2);
    final z2 = (x0 * y1) - (x1 * y0);

    out[0] = x0;
    out[1] = x1;
    out[2] = x2;
    out[3] = y0;
    out[4] = y1;
    out[5] = y2;
    out[6] = z0;
    out[7] = z1;
    out[8] = z2;
  }

  // ---------------------------------------------------------------------------
  // Shape block
  // ---------------------------------------------------------------------------

  /// Solves each vertex's 3-D position from the views that saw it.
  ///
  /// The per-vertex system is the standard closest-point-to-many-rays normal
  /// equation with a small ridge towards the Procrustes position, which both
  /// keeps a rank-deficient vertex from exploding and makes it keep the position
  /// the fusion gave it when the baseline was too narrow to measure depth.
  static double _solveShapes({
    required List<TriangulationView> views,
    required List<Float64List> rotations,
    required Float64List positions,
    required List<Float64List> weights,
    required int vertexCount,
    required Float64List scales,
    required Float64List offsets,
  }) {
    var movement = 0.0;
    var moved = 0;

    for (int v = 0; v < vertexCount; v++) {
      var a00 = 0.0, a01 = 0.0, a02 = 0.0;
      var a11 = 0.0, a12 = 0.0, a22 = 0.0;
      var b0 = 0.0, b1 = 0.0, b2 = 0.0;
      var weightSeen = 0.0;

      for (int f = 0; f < views.length; f++) {
        final w = weights[f][v];
        if (w < minimumWeight) continue;
        final rotation = rotations[f];
        final s = scales[f];
        final m00 = rotation[0] * s;
        final m01 = rotation[1] * s;
        final m02 = rotation[2] * s;
        final m10 = rotation[3] * s;
        final m11 = rotation[4] * s;
        final m12 = rotation[5] * s;

        a00 += w * ((m00 * m00) + (m10 * m10));
        a01 += w * ((m00 * m01) + (m10 * m11));
        a02 += w * ((m00 * m02) + (m10 * m12));
        a11 += w * ((m01 * m01) + (m11 * m11));
        a12 += w * ((m01 * m02) + (m11 * m12));
        a22 += w * ((m02 * m02) + (m12 * m12));

        final pu = views[f].projections[v * 2] - offsets[f * 2];
        final pv = views[f].projections[(v * 2) + 1] - offsets[(f * 2) + 1];
        b0 += w * ((m00 * pu) + (m10 * pv));
        b1 += w * ((m01 * pu) + (m11 * pv));
        b2 += w * ((m02 * pu) + (m12 * pv));
        weightSeen += w;
      }

      if (weightSeen < 1e-9) continue;

      final priorX = positions[v * 3];
      final priorY = positions[(v * 3) + 1];
      final priorZ = positions[(v * 3) + 2];

      final lambda = ridgeFraction * ((a00 + a11 + a22) / 3.0);
      a00 += lambda;
      a11 += lambda;
      a22 += lambda;
      b0 += lambda * priorX;
      b1 += lambda * priorY;
      b2 += lambda * priorZ;

      final solved = _solveSymmetric3(a00, a01, a02, a11, a12, a22, b0, b1, b2);
      if (solved == null) continue;
      final (nx, ny, nz) = solved;

      movement += math.sqrt(
        math.pow(nx - priorX, 2) +
            math.pow(ny - priorY, 2) +
            math.pow(nz - priorZ, 2),
      );
      moved++;
      positions[v * 3] = nx;
      positions[(v * 3) + 1] = ny;
      positions[(v * 3) + 2] = nz;
    }

    return moved == 0 ? 0.0 : movement / moved;
  }

  // ---------------------------------------------------------------------------
  // Robust weighting
  // ---------------------------------------------------------------------------

  static void _reweight({
    required List<TriangulationView> views,
    required List<Float64List> rotations,
    required Float64List positions,
    required List<Float64List> weights,
    required int vertexCount,
    required Float64List scales,
    required Float64List offsets,
  }) {
    for (int f = 0; f < views.length; f++) {
      final view = views[f];
      // The base weight already folds in quality, agreement and facing; recover
      // the facing factor so reweighting cannot resurrect a hidden vertex.
      final base = view.baseWeight;
      final weight = weights[f];
      final rotation = rotations[f];
      for (int v = 0; v < vertexCount; v++) {
        final current = weight[v];
        if (current <= 0.0) continue;
        final residual = _reprojectionResidual(
          view: view,
          rotation: rotation,
          vertex: v,
          positionX: positions[v * 3],
          positionY: positions[(v * 3) + 1],
          positionZ: positions[(v * 3) + 2],
          scale: scales[f],
          offsetU: offsets[f * 2],
          offsetV: offsets[(f * 2) + 1],
        );
        if (residual > outlierTolerance) {
          weight[v] = 0.0;
          continue;
        }
        final huber = math.min(1.0, (huberK * residualTolerance) / residual);
        final facingFactor = base > 1e-9 ? (current / base) : 0.0;
        weight[v] = base * facingFactor * huber;
      }
    }
  }

  static double _projectU(
    TriangulationView view,
    Float64List rotation,
    int vertex,
    Float64List positions,
    double scale,
    double offsetU,
  ) =>
      (scale *
          ((rotation[0] * positions[vertex * 3]) +
              (rotation[1] * positions[(vertex * 3) + 1]) +
              (rotation[2] * positions[(vertex * 3) + 2]))) +
      offsetU;

  static double _projectV(
    TriangulationView view,
    Float64List rotation,
    int vertex,
    Float64List positions,
    double scale,
    double offsetV,
  ) =>
      (scale *
          ((rotation[3] * positions[vertex * 3]) +
              (rotation[4] * positions[(vertex * 3) + 1]) +
              (rotation[5] * positions[(vertex * 3) + 2]))) +
      offsetV;

  /// Perpendicular distance from a vertex to one view's projection of it, in
  /// frame units — the same units the projections are in, so the number is a
  /// fraction of an interocular distance.
  static double _reprojectionResidual({
    required TriangulationView view,
    required Float64List rotation,
    required int vertex,
    required double positionX,
    required double positionY,
    required double positionZ,
    required double scale,
    required double offsetU,
    required double offsetV,
  }) {
    final du = (scale *
            ((rotation[0] * positionX) +
                (rotation[1] * positionY) +
                (rotation[2] * positionZ))) +
        offsetU -
        view.projections[vertex * 2];
    final dv = (scale *
            ((rotation[3] * positionX) +
                (rotation[4] * positionY) +
                (rotation[5] * positionZ))) +
        offsetV -
        view.projections[(vertex * 2) + 1];
    return math.sqrt((du * du) + (dv * dv));
  }

  /// Weighted mean reprojection residual of [positions] against every view.
  static double _meanResidual({
    required List<TriangulationView> views,
    required List<Float64List> rotations,
    required Float64List positions,
    required List<Float64List> weights,
    required int vertexCount,
  }) {
    var total = 0.0;
    var seen = 0.0;
    for (int f = 0; f < views.length; f++) {
      final view = views[f];
      final rotation = rotations[f];
      for (int v = 0; v < vertexCount; v++) {
        final w = weights[f][v];
        if (w < minimumWeight) continue;
        final residual = _reprojectionResidual(
          view: view,
          rotation: rotation,
          vertex: v,
          positionX: positions[v * 3],
          positionY: positions[(v * 3) + 1],
          positionZ: positions[(v * 3) + 2],
          scale: 1.0,
          offsetU: 0.0,
          offsetV: 0.0,
        );
        total += w * residual;
        seen += w;
      }
    }
    return seen < 1e-9 ? 0.0 : total / seen;
  }

  // ---------------------------------------------------------------------------
  // Building views
  // ---------------------------------------------------------------------------

  /// Builds one view from a frame and the rotation that maps the
  /// reconstruction's frame into the frame's camera axes, or null when the frame
  /// cannot project — no pixel grid, no interocular reference or no landmarks.
  static TriangulationView? viewFor({
    required FaceCaptureFrame frame,
    required Float64List referenceToCamera,
    required double qualityWeight,
    required double agreementWeight,
    bool rotationFromPoseFit = false,
  }) {
    if (!frame.hasProjection) return null;
    if (!frame.landmarks.hasScaleReference) return null;
    final count = frame.landmarks.count;
    if (count < 8) return null;
    final interocularPx = frame.quality.interocularPx;
    final divisor = (interocularPx != null && interocularPx > 1e-6)
        ? interocularPx
        : frame.landmarks.scaleReference;
    if (!divisor.isFinite || divisor <= 1e-9) return null;

    final width = frame.imageWidth.toDouble();
    final height = frame.imageHeight.toDouble();
    final projections = Float64List(count * 2);
    final pixels = Float64List(count * 2);
    final coordinates = frame.landmarks.coordinates;
    for (int i = 0; i < count; i++) {
      final u = coordinates[i * 3] * width;
      final v = coordinates[(i * 3) + 1] * height;
      pixels[i * 2] = u;
      pixels[(i * 2) + 1] = v;
      projections[i * 2] = u / divisor;
      projections[(i * 2) + 1] = v / divisor;
    }

    if (referenceToCamera.length < 9) return null;
    final rotation = Float64List.fromList(referenceToCamera.sublist(0, 9));
    if (_determinant(rotation).abs() < 1e-6) return null;

    // Direction from the face towards the camera: minus the third row of the
    // reference-to-camera rotation, which is minus the third *column* of the
    // fusion's frame-to-reference rotation — exactly what the facing weight
    // already consumes.
    var dx = -rotation[6];
    var dy = -rotation[7];
    var dz = -rotation[8];
    final norm = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
    if (norm < 1e-9) {
      dx = 0.0;
      dy = 0.0;
      dz = 1.0;
    } else {
      dx /= norm;
      dy /= norm;
      dz /= norm;
    }

    return TriangulationView(
      projections: projections,
      pixelProjections: pixels,
      rotation: rotation,
      cameraDirection: (dx, dy, dz),
      qualityWeight: qualityWeight,
      agreementWeight: agreementWeight,
      rotationFromPoseFit: rotationFromPoseFit,
      frameId: frame.frameId,
      binIndex: frame.binIndex,
      yawDeg: frame.yawDeg,
      vertexCount: count,
    );
  }

  /// The rotation part of the plugin's pose matrix, or null when the matrix is
  /// absent or degenerate.
  ///
  /// The plugin's matrix maps *its* canonical face space into camera space, so it
  /// is device-consistent pose evidence — reported, and usable as a starting
  /// guess or a cross-check, but not a measurement of the turn for the reason
  /// this class' documentation gives.
  static Float64List? poseRotation(List<double>? matrix) {
    if (matrix == null || matrix.length < 16) return null;
    final rotation = Float64List(9);
    for (int row = 0; row < 3; row++) {
      var cx = matrix[row * 4];
      var cy = matrix[(row * 4) + 1];
      var cz = matrix[(row * 4) + 2];
      final norm = math.sqrt((cx * cx) + (cy * cy) + (cz * cz));
      if (!norm.isFinite || norm < 1e-9) return null;
      cx /= norm;
      cy /= norm;
      cz /= norm;
      rotation[row * 3] = cx;
      rotation[(row * 3) + 1] = cy;
      rotation[(row * 3) + 2] = cz;
    }
    if (_determinant(rotation).abs() < 1e-6) return null;
    return rotation;
  }

  /// Angle between two rotations, in degrees — how far the two disagree.
  static double rotationDisagreementDeg(Float64List a, Float64List b) {
    var trace = 0.0;
    for (int row = 0; row < 3; row++) {
      for (int column = 0; column < 3; column++) {
        trace += a[row * 3 + column] * b[row * 3 + column];
      }
    }
    final cos = ((trace - 1.0) / 2.0).clamp(-1.0, 1.0);
    return math.acos(cos) * 180.0 / math.pi;
  }

  static double _determinant(Float64List m) =>
      (m[0] * ((m[4] * m[8]) - (m[5] * m[7]))) -
      (m[1] * ((m[3] * m[8]) - (m[5] * m[6]))) +
      (m[2] * ((m[3] * m[7]) - (m[4] * m[6])));

  // ---------------------------------------------------------------------------
  // Linear algebra
  // ---------------------------------------------------------------------------

  /// Solves a symmetric 3x3 system, or null when it is singular to working
  /// precision.
  static (double, double, double)? _solveSymmetric3(
    double a00,
    double a01,
    double a02,
    double a11,
    double a12,
    double a22,
    double b0,
    double b1,
    double b2,
  ) {
    final c00 = (a11 * a22) - (a12 * a12);
    final c01 = (a02 * a12) - (a01 * a22);
    final c02 = (a01 * a12) - (a02 * a11);
    final c11 = (a00 * a22) - (a02 * a02);
    final c12 = (a02 * a01) - (a00 * a12);
    final c22 = (a00 * a11) - (a01 * a01);
    final det = (a00 * c00) + (a01 * c01) + (a02 * c02);
    if (!det.isFinite || det.abs() < 1e-18) return null;
    final x = ((c00 * b0) + (c01 * b1) + (c02 * b2)) / det;
    final y = ((c01 * b0) + (c11 * b1) + (c12 * b2)) / det;
    final z = ((c02 * b0) + (c12 * b1) + (c22 * b2)) / det;
    if (!x.isFinite || !y.isFinite || !z.isFinite) return null;
    return (x, y, z);
  }

  /// Condition ratio (smallest over largest eigenvalue) of a symmetric 3x3
  /// matrix, by the cyclic Jacobi method. Used to decide whether a vertex's
  /// depth was really observed; only the ratio is read, so the eigenvectors are
  /// discarded.
  static double conditionRatio(
    double a00,
    double a01,
    double a02,
    double a11,
    double a12,
    double a22,
  ) {
    final a = [
      [a00, a01, a02],
      [a01, a11, a12],
      [a02, a12, a22],
    ];
    for (int sweep = 0; sweep < 12; sweep++) {
      final off = a[0][1].abs() + a[0][2].abs() + a[1][2].abs();
      if (off < 1e-15) break;
      for (int p = 0; p < 2; p++) {
        for (int q = p + 1; q < 3; q++) {
          final apq = a[p][q];
          if (apq.abs() < 1e-18) continue;
          final theta = (a[q][q] - a[p][p]) / (2.0 * apq);
          final t = (theta >= 0 ? 1.0 : -1.0) /
              (theta.abs() + math.sqrt((theta * theta) + 1.0));
          final c = 1.0 / math.sqrt((t * t) + 1.0);
          final s = t * c;
          for (int k = 0; k < 3; k++) {
            final akp = a[k][p];
            final akq = a[k][q];
            a[k][p] = (c * akp) - (s * akq);
            a[k][q] = (s * akp) + (c * akq);
          }
          for (int k = 0; k < 3; k++) {
            final apk = a[p][k];
            final aqk = a[q][k];
            a[p][k] = (c * apk) - (s * aqk);
            a[q][k] = (s * apk) + (c * aqk);
          }
        }
      }
    }
    var minimum = double.infinity;
    var maximum = 0.0;
    for (int i = 0; i < 3; i++) {
      final value = a[i][i];
      if (value < minimum) minimum = value;
      if (value > maximum) maximum = value;
    }
    if (maximum <= 1e-18) return 0.0;
    return (minimum / maximum).clamp(0.0, 1.0);
  }
}
