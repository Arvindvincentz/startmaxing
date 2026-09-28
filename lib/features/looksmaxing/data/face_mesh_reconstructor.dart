// lib/features/looksmaxing/data/face_mesh_reconstructor.dart

import 'dart:math' as math;
import 'dart:typed_data';

import '../domain/models/face_capture_frame.dart';
import '../domain/models/face_landmark_topology.dart';
import '../domain/models/face_reconstruction.dart';
import 'face_frame_aligner.dart';
import 'face_multi_view_triangulator.dart';

/// Builds one 3D face from many captured frames.
///
/// The method is generalized Procrustes over the frames' shared landmark
/// correspondence:
///
/// 1. every frame is normalised by its own interocular distance, so a frame
///    taken 20 cm further away carries the same numbers as one taken close up;
/// 2. frames are rigidly aligned to a frontal reference over the
///    expression-rigid landmark subset, with Huber reweighting so one bad
///    landmark cannot drag the transform;
/// 3. each reference vertex becomes the weighted mean of the frames that saw it,
///    where the weight falls off with how obliquely a frame viewed that part of
///    the face — a frame cannot be trusted about the far cheek it could barely
///    see;
/// 4. the reference is re-aligned against the updated shape until it stops
///    moving;
/// 5. the aligned shape is then handed to [FaceMultiViewTriangulator], which
///    recovers the person's own depth from how each landmark's *projected*
///    position moved as the head turned — the step that makes this a
///    reconstruction rather than an average of one model's relief.
///
/// Every vertex then carries how many views stood behind it and how much those
/// views disagreed. That is what separates a measurement from an assertion:
/// vertices with two or more agreeing views are `observed`, single-view vertices
/// are `weak`, and vertices no frame saw stay `unobserved` — absent from the mesh
/// rather than filled in from a template.
///
/// Nothing here is a morphable-model fit. No canonical face is warped onto the
/// user and no vertex is invented: the output is an average of the frames that
/// were actually captured, and the run reports its own residual and a split-half
/// consistency figure so a reader can judge it.
class FaceMeshReconstructor {
  /// Version of this maths. Bump when a change would move stored numbers.
  ///
  /// **2** is the triangulating pipeline: the Procrustes fusion still supplies
  /// the initial shape and the per-frame rotations, but the returned surface is
  /// the triangulated one wherever the frames' poses allowed it. A version-1
  /// sidecar's geometry was averaged, not triangulated, and the review panel
  /// says so rather than presenting the two as the same measurement.
  static const int algorithmVersion = 2;

  /// Fewest frames that can produce a reconstruction at all.
  static const int minimumFrames = 4;

  /// Views required before a vertex counts as observed rather than weak.
  static const int minViewsForObserved = 2;

  /// Most align-and-average rounds before the result is accepted as it stands.
  static const int maxIterations = 6;

  /// Mean vertex movement, in scale-free units, below which a run has converged.
  static const double convergenceTolerance = 2e-4;

  /// Weight below which a frame's contribution to a vertex is ignored.
  static const double minVertexWeight = 0.15;

  /// Residual, in scale-free units, above which two views are considered to
  /// disagree. 0.03 of an interocular distance is about 1.9 mm on an average
  /// adult: looser than landmark noise, tight enough to catch a frame that was
  /// aligned to the wrong thing.
  static const double observedResidualTolerance = 0.03;

  /// Alignment inliers required before a frame may contribute at all.
  static const int minAlignmentInliers = 8;

  /// Largest alignment residual, in scale-free units, at which a frame is still
  /// believed to be the same face.
  ///
  /// A frame that fits the reference this badly is not a slightly noisy view of
  /// the user — it is a different shape, most often the detector having locked
  /// onto someone else in the background. Down-weighting such a frame would still
  /// let it pull the mesh; it is excluded instead.
  static const double maxAlignmentResidual = 0.05;

  /// Most times a triangulated capture is re-solved after dropping a frame whose
  /// landmarks did not land on the shared surface.
  static const int maxViewPasses = 3;

  /// Mean reprojection residual, in interocular units, above which a frame is
  /// dropped from a triangulated capture. The same order as the alignment gate it
  /// replaces, and it is applied to the *projections* rather than to a rigid fit
  /// of a cloud that was never rigid.
  static const double maxViewReprojectionResidual = 0.06;

  /// The identity rotation, for a view whose pose is about to be solved from its
  /// projections rather than assumed.
  static final Float64List _identityRotation =
      Float64List.fromList(const [1, 0, 0, 0, 1, 0, 0, 0, 1]);

  /// Honest engine identity, quoted verbatim in the review screen.
  static const String engineId =
      'On-Device MediaPipe Face Landmarker · multi-view fusion';

  /// The model the vertices are indexed by.
  static const String meshModel = 'FaceMesh-V2 · 478 landmarks (incl. iris)';

  /// Fuses [frames] into a reconstruction, or returns null when the capture
  /// cannot support one.
  ///
  /// Null is a legitimate, expected outcome — too few frames, frames with no
  /// scale reference, or alignments that never converged — and the caller tells
  /// the user which requirement was missed instead of showing a mesh.
  static FaceReconstruction? reconstruct({
    required List<FaceCaptureFrame> frames,
    required List<int> triangleIndices,
    FaceScale scale = FaceScale.scaleFree,
    DateTime? createdAt,
  }) {
    final usable = <FaceCaptureFrame>[];
    for (final frame in frames) {
      if (!frame.landmarks.hasScaleReference) continue;
      final count = frame.landmarks.count;
      if (count < FaceLandmarkTopology.landmarkCount) continue;
      if (count * 3 != frame.landmarks.coordinates.length) continue;
      usable.add(frame);
    }
    if (usable.length < minimumFrames) return null;

    final vertexCount = usable.first.landmarks.count;
    final triangles = _sanitiseTriangles(triangleIndices, vertexCount);
    if (triangles.isEmpty) return null;

    // Two ways to build one face from many frames, tried in order of what they
    // can measure.
    //
    // The triangulating path runs first whenever the frames carry the pixel grid
    // their landmarks were measured in, because it is the only one that recovers
    // the *person*: it solves the pose of every frame against the projections the
    // camera actually recorded. The Procrustes path is the fallback for captures
    // that cannot project — landmark-only fixtures, and every scan stored before
    // the pixel grid was recorded — and it is also the safer answer when the
    // triangulation cannot get a baseline.
    //
    // It matters that these are separate paths rather than one refining the
    // other. The Procrustes path admits a frame only when its landmark cloud
    // rigidly matches the reference, and a MediaPipe cloud does not: its depth
    // channel is the canonical model's relief and does not turn with the head, so
    // a genuinely turned frame is rejected as a bad alignment. That gate is what
    // emptied real scans of their side views — the run the review screen showed
    // as "5 frames fused, 11 rejected in alignment, 1 pose" — and the turned
    // frames are exactly the ones depth comes from. The triangulation therefore
    // admits frames by whether their projections land on the shared surface, and
    // never asks the cloud to be rigid.
    final outcome = _fusionByTriangulation(
          frames: usable,
          triangles: triangles,
          vertexCount: vertexCount,
        ) ??
        _fusionByProcrustes(
          frames: usable,
          triangles: triangles,
          vertexCount: vertexCount,
        );
    if (outcome == null) return null;

    final support = _classify(
      counts: outcome.observationCounts,
      residuals: outcome.residuals,
      vertexCount: vertexCount,
      resolved: outcome.resolved,
    );
    final splitHalf = _splitHalfConsistency(
      frames: outcome.usedFrames,
      triangles: triangles,
      vertexCount: vertexCount,
    );

    var observed = 0, weak = 0, unobserved = 0, modelled = 0;
    for (final value in support) {
      switch (value) {
        case GeometrySupport.observed:
          observed++;
        case GeometrySupport.weak:
          weak++;
        case GeometrySupport.unobserved:
          unobserved++;
        case GeometrySupport.modelled:
          modelled++;
      }
    }

    final meta = ReconstructionMeta(
      algorithmVersion: algorithmVersion,
      topologyVersion: FaceLandmarkTopology.version,
      framesUsed: outcome.framesUsed,
      framesDiscarded: outcome.framesDiscarded,
      binsCovered: outcome.binsCovered,
      yawSpanDeg: outcome.yawSpanDeg,
      residualRms: outcome.residualRms,
      splitHalfRms: splitHalf,
      iterations: outcome.iterations,
      observedVertices: observed,
      weakVertices: weak,
      unobservedVertices: unobserved,
      modelledVertices: modelled,
      triangulatedVertices: outcome.triangulatedVertices,
      reprojectionResidual: outcome.reprojectionResidual,
      meanPoseRefinementDeg: outcome.meanPoseRefinementDeg,
      engineId: engineId,
      meshModel: meshModel,
      createdAt: createdAt ?? DateTime.now(),
      frames: outcome.records,
    );

    return FaceReconstruction(
      positions: outcome.positions,
      triangleIndices: triangles,
      vertexCount: vertexCount,
      observationCounts: outcome.observationCounts,
      residuals: outcome.residuals,
      support: support,
      meta: meta,
      scale: scale,
    );
  }

  // ---------------------------------------------------------------------------
  // The two paths
  // ---------------------------------------------------------------------------

  /// The Procrustes path: align the landmark clouds, average what they agree
  /// about. Version 1 of the maths, still the fallback for captures that cannot
  /// project a frame.
  static _FusionOutcome? _fusionByProcrustes({
    required List<FaceCaptureFrame> frames,
    required List<int> triangles,
    required int vertexCount,
  }) {
    final fused = _fuse(
      frames: frames,
      triangles: triangles,
      vertexCount: vertexCount,
      iterations: maxIterations,
    );
    if (fused == null) return null;
    _centreOnEyes(fused.positions, vertexCount);

    final used = <FaceCaptureFrame>[];
    for (final state in fused.states) {
      if (state.used) used.add(state.frame);
    }

    return _FusionOutcome(
      positions: fused.positions,
      observationCounts: fused.observationCounts,
      residuals: fused.residuals,
      usedFrames: used,
      records: fused.records,
      framesUsed: fused.framesUsed,
      framesDiscarded: fused.framesDiscarded,
      binsCovered: fused.binsCovered,
      yawSpanDeg: fused.yawSpanDeg,
      residualRms: fused.residualRms,
      iterations: fused.iterations,
      triangulatedVertices: 0,
      reprojectionResidual: null,
      meanPoseRefinementDeg: null,
    );
  }

  /// The triangulating path: solve every frame's pose against the projections
  /// the camera recorded, then solve one 3-D surface that explains all of them.
  ///
  /// Returns null when fewer than two frames can project, when they do not span
  /// two poses, or when no surface explains them. The caller then falls back to
  /// the Procrustes path rather than showing nothing.
  static _FusionOutcome? _fusionByTriangulation({
    required List<FaceCaptureFrame> frames,
    required List<int> triangles,
    required int vertexCount,
  }) {
    final projectable = <FaceCaptureFrame>[];
    for (final frame in frames) {
      if (!frame.hasProjection) continue;
      if (!frame.landmarks.hasScaleReference) continue;
      if (frame.landmarks.count != vertexCount) continue;
      projectable.add(frame);
    }
    if (projectable.length < FaceMultiViewTriangulator.minimumViews) {
      return null;
    }
    if (_distinctBins(projectable) < 2) return null;

    // The starting shape is one frame's own landmarks — the sharpest view
    // closest to straight ahead — in the reconstruction's units. It is not a
    // result: it is where the optimiser starts, and the surface it returns is the
    // one the projections agreed on.
    var seed = projectable.first;
    for (final frame in projectable) {
      final better = frame.yawDeg.abs() < seed.yawDeg.abs() - 1e-9 ||
          ((frame.yawDeg.abs() - seed.yawDeg.abs()).abs() <= 1e-9 &&
              frame.quality.sharpness > seed.quality.sharpness);
      if (better) seed = frame;
    }
    var initial = Float64List(vertexCount * 3);
    seed.landmarks.writeScaleFree(initial);
    initial = _centreOnEyesCopy(initial, vertexCount);

    // Per-frame quality weights, relative to the sharpest frame, with the same
    // floor the Procrustes path uses so a soft frame still counts for something.
    var maxSharpness = 0.0;
    for (final frame in projectable) {
      maxSharpness = math.max(maxSharpness, frame.quality.sharpness);
    }

    var active = projectable;
    _FusionOutcome? outcome;

    for (int pass = 0; pass < maxViewPasses; pass++) {
      final baselineViews = <TriangulationView>[];
      for (final frame in active) {
        final view = FaceMultiViewTriangulator.viewFor(
          frame: frame,
          referenceToCamera: _identityRotation,
          qualityWeight: maxSharpness > 1e-6
              ? (frame.quality.sharpness / maxSharpness).clamp(0.25, 1.0)
              : 1.0,
          agreementWeight: 1.0,
        );
        if (view != null) baselineViews.add(view);
      }
      if (baselineViews.length < FaceMultiViewTriangulator.minimumViews) {
        return outcome;
      }

      final solvedRotations = FaceMultiViewTriangulator.solveInitialRotations(
        views: baselineViews,
        startShape: initial,
        vertexCount: vertexCount,
      );
      if (solvedRotations == null) return outcome;

      final views = <TriangulationView>[];
      for (int i = 0; i < baselineViews.length; i++) {
        final view = FaceMultiViewTriangulator.viewFor(
          frame: active[i],
          referenceToCamera: solvedRotations[i],
          qualityWeight: baselineViews[i].qualityWeight,
          agreementWeight: 1.0,
        );
        if (view != null) views.add(view);
      }
      if (views.length < FaceMultiViewTriangulator.minimumViews) return outcome;

      final normals = _vertexNormals(initial, triangles, vertexCount);
      final result = FaceMultiViewTriangulator.triangulate(
        views: views,
        initialPositions: initial,
        vertexCount: vertexCount,
        normals: normals,
      );
      if (result == null) return outcome;

      // The solve's own frame, kept before the result is re-normalised and
      // re-centred: each view's fitted scale and offset belong to *these*
      // coordinates, so a residual measured after the transform would be mostly
      // the transform.
      final solvedFramePositions = Float64List.fromList(result.positions);
      _normaliseToInterocular(result.positions, vertexCount);
      _centreOnEyes(result.positions, vertexCount);

      // Per-frame provenance, and the per-view residual that decides whether a
      // frame belongs in the capture at all.
      final usedFrames = <FaceCaptureFrame>[];
      final discardedFrames = <FaceCaptureFrame>[];
      final records = <FrameAlignmentRecord>[];
      var worstViewResidual = 0.0;
      for (int i = 0; i < views.length; i++) {
        final viewWeights = i < result.solvedWeights.length
            ? result.solvedWeights[i]
            : null;
        final residual = FaceMultiViewTriangulator.viewMeanResidual(
          view: views[i],
          rotation: result.solvedRotations[i],
          scale: result.solvedScales[i],
          offsetU: result.solvedOffsets[i * 2],
          offsetV: result.solvedOffsets[(i * 2) + 1],
          positions: solvedFramePositions,
          vertexCount: vertexCount,
          weights: viewWeights,
        );
        worstViewResidual = math.max(worstViewResidual, residual);
        final frame = active[i];
        final keep = residual <= maxViewReprojectionResidual;
        (keep ? usedFrames : discardedFrames).add(frame);

        var inliers = 0;
        var weightSum = 0.0;
        if (viewWeights != null) {
          for (int v = 0; v < viewWeights.length; v++) {
            if (viewWeights[v] > 0.0) inliers++;
            weightSum += viewWeights[v];
          }
        }
        records.add(
          FrameAlignmentRecord(
            frameId: frame.frameId,
            binIndex: frame.binIndex,
            yawDeg: frame.yawDeg,
            pitchDeg: frame.pitchDeg,
            rollDeg: frame.rollDeg,
            residualRms: residual,
            inlierCount: inliers.clamp(0, vertexCount),
            meanVertexWeight:
                inliers == 0 ? 0.0 : weightSum / inliers,
            used: keep,
          ),
        );
      }

      final usedBins = _distinctBins(usedFrames);
      outcome = _FusionOutcome(
        positions: result.positions,
        observationCounts: result.viewCounts,
        residuals: result.residuals,
        resolved: result.resolved,
        usedFrames: usedFrames,
        records: records,
        framesUsed: usedFrames.length,
        framesDiscarded: discardedFrames.length,
        binsCovered: usedBins,
        yawSpanDeg: _yawSpanOf(usedFrames),
        residualRms: result.residualRms,
        iterations: result.iterations,
        triangulatedVertices: result.resolvedVertices,
        reprojectionResidual: result.residualRms,
        meanPoseRefinementDeg: result.meanPoseRefinementDeg,
      );

      // A frame whose landmarks do not land on the shared surface is not a view
      // of this face. Drop the worst offender and solve again, so one bad frame
      // cannot tilt the geometry of a whole scan.
      final allResiduals = <double>[for (final record in records) record.residualRms]
        ..sort();
      final median = allResiduals[allResiduals.length ~/ 2];
      if (discardedFrames.isEmpty ||
          worstViewResidual <= math.max(maxViewReprojectionResidual, median * 3)) {
        break;
      }
      if (usedFrames.length <= FaceMultiViewTriangulator.minimumViews) break;

      // Re-solve from the frames that fit, using this surface as the next
      // starting shape — the person's own geometry, not the canonical relief.
      initial = Float64List.fromList(result.positions);
      active = usedFrames;
    }

    return outcome;
  }

  /// Distinct pose bins in a frame list.
  static int _distinctBins(List<FaceCaptureFrame> frames) {
    final bins = <int>{};
    for (final frame in frames) {
      bins.add(frame.binIndex);
    }
    return bins.length;
  }

  /// Yaw range a frame list spans, in degrees.
  static double _yawSpanOf(List<FaceCaptureFrame> frames) {
    if (frames.isEmpty) return 0.0;
    var minimum = double.infinity;
    var maximum = -double.infinity;
    for (final frame in frames) {
      minimum = math.min(minimum, frame.yawDeg);
      maximum = math.max(maximum, frame.yawDeg);
    }
    return maximum - minimum;
  }

  // ---------------------------------------------------------------------------
  // Triangulation
  // ---------------------------------------------------------------------------

  /// Divides [positions] by the three-dimensional pupil distance, in place.
  ///
  /// No-op when the iris points are not on the mesh, which leaves the caller on
  /// whatever units it already had rather than inventing a length.
  static void _normaliseToInterocular(Float64List positions, int vertexCount) {
    const a = FaceLandmarkTopology.leftIrisCentre;
    const b = FaceLandmarkTopology.rightIrisCentre;
    if (a >= vertexCount || b >= vertexCount) return;
    final dx = positions[b * 3] - positions[a * 3];
    final dy = positions[(b * 3) + 1] - positions[(a * 3) + 1];
    final dz = positions[(b * 3) + 2] - positions[(a * 3) + 2];
    final distance = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
    if (!distance.isFinite || distance < 1e-9) return;
    for (int i = 0; i < vertexCount * 3; i++) {
      positions[i] /= distance;
    }
  }

  // ---------------------------------------------------------------------------
  // Fusion
  // ---------------------------------------------------------------------------

  static _FusionResult? _fuse({
    required List<FaceCaptureFrame> frames,
    required List<int> triangles,
    required int vertexCount,
    required int iterations,
  }) {
    final states = <_FrameState>[];
    for (final frame in frames) {
      final positions = Float64List(vertexCount * 3);
      frame.landmarks.writeScaleFree(positions);
      states.add(_FrameState(frame: frame, positions: positions));
    }

    // Relative sharpness, floor 0.25: a soft frame still counts, it just counts
    // less than a crisp one.
    final maxSharpness = states
        .map((state) => state.frame.quality.sharpness)
        .reduce(math.max);
    if (maxSharpness > 1e-6) {
      for (final state in states) {
        state.qualityWeight =
            (state.frame.quality.sharpness / maxSharpness).clamp(0.25, 1.0);
      }
    }

    final seed = _seedFrame(states);
    if (seed == null) return null;

    final reference = Float64List.fromList(seed.positions);
    var iterationsRun = 0;
    var yawSpanDeg = 0.0;

    for (int iteration = 0; iteration < iterations; iteration++) {
      iterationsRun = iteration + 1;

      final alignedCount = _alignAll(states, reference);
      if (alignedCount == 0) return null;

      final normals = _vertexNormals(reference, triangles, vertexCount);
      yawSpanDeg = _yawSpan(states);

      final updated = Float64List(vertexCount * 3);
      final movement = _accumulateReference(
        states: states,
        reference: reference,
        normals: normals,
        vertexCount: vertexCount,
        out: updated,
      );

      reference.setAll(0, updated);
      if (movement < convergenceTolerance) break;
    }

    // One last alignment against the finished shape, so the counts and residuals
    // belong to the geometry that is actually returned.
    if (_alignAll(states, reference) == 0) return null;

    // Centred on the midpoint of the inner eye corners, so the stored geometry
    // sits around the origin instead of wherever the face happened to sit in the
    // seed frame. Shape is unaffected — this is a translation — but it keeps two
    // scans of the same face directly comparable and keeps the numbers the
    // measurements read at a sane magnitude.
    _centreOnEyes(reference, vertexCount);

    final normals = _vertexNormals(reference, triangles, vertexCount);
    final statistics = _vertexStatistics(
      states: states,
      reference: reference,
      normals: normals,
      vertexCount: vertexCount,
    );

    final usedCount = states.where((state) => state.used).length;
    final bins = <int>{};
    for (final state in states) {
      if (state.used) bins.add(state.frame.binIndex);
    }

    return _FusionResult(
      states: states,
      positions: reference,
      observationCounts: statistics.counts,
      residuals: statistics.residuals,
      records: [for (final state in states) state.toRecord()],
      residualRms: _meanResidual(states),
      iterations: iterationsRun,
      framesUsed: usedCount,
      framesDiscarded: states.length - usedCount,
      binsCovered: bins.length,
      yawSpanDeg: yawSpanDeg,
      vertexCount: vertexCount,
    );
  }

  /// Translates [positions] so the midpoint of the two inner eye corners is the
  /// origin.
  /// [_centreOnEyes] on a copy, for callers that need the original untouched.
  static Float64List _centreOnEyesCopy(Float64List positions, int vertexCount) {
    final copy = Float64List.fromList(positions);
    _centreOnEyes(copy, vertexCount);
    return copy;
  }

  static void _centreOnEyes(Float64List positions, int vertexCount) {
    const a = FaceLandmarkTopology.endocanthionA;
    const b = FaceLandmarkTopology.endocanthionB;
    if (a >= vertexCount || b >= vertexCount) return;
    final cx = (positions[a * 3] + positions[b * 3]) / 2.0;
    final cy = (positions[(a * 3) + 1] + positions[(b * 3) + 1]) / 2.0;
    final cz = (positions[(a * 3) + 2] + positions[(b * 3) + 2]) / 2.0;
    for (int vertex = 0; vertex < vertexCount; vertex++) {
      positions[vertex * 3] -= cx;
      positions[(vertex * 3) + 1] -= cy;
      positions[(vertex * 3) + 2] -= cz;
    }
  }

  /// Aligns every usable frame to [reference], returning how many succeeded.
  static int _alignAll(List<_FrameState> states, Float64List reference) {
    var succeeded = 0;
    for (final state in states) {
      final alignment = FaceFrameAligner.solve(
        source: state.positions,
        target: reference,
        subset: FaceLandmarkTopology.rigidAlignmentSubset,
        baseWeights: _alignmentWeights(state.frame),
      );

      if (alignment == null ||
          alignment.inlierCount < minAlignmentInliers ||
          alignment.residualRms > maxAlignmentResidual) {
        state
          ..aligned = null
          ..alignment = null
          ..used = false;
        continue;
      }

      final transformed = Float64List(state.positions.length);
      alignment.applyTo(state.positions, transformed);
      state
        ..aligned = transformed
        ..alignment = alignment
        ..used = true;
      succeeded++;
    }
    return succeeded;
  }

  static double _meanResidual(List<_FrameState> states) {
    var sum = 0.0;
    var count = 0;
    for (final state in states) {
      if (!state.used) continue;
      sum += state.alignment!.residualRms;
      count++;
    }
    return count == 0 ? 0.0 : sum / count;
  }

  static double _yawSpan(List<_FrameState> states) {
    var minYaw = double.infinity;
    var maxYaw = -double.infinity;
    for (final state in states) {
      if (!state.used) continue;
      minYaw = math.min(minYaw, state.frame.yawDeg);
      maxYaw = math.max(maxYaw, state.frame.yawDeg);
    }
    if (minYaw == double.infinity) return 0.0;
    return maxYaw - minYaw;
  }

  /// Recomputes every vertex as the weighted mean of the frames that saw it.
  ///
  /// Returns the mean vertex movement, which is the loop's convergence measure.
  static double _accumulateReference({
    required List<_FrameState> states,
    required Float64List reference,
    required Float64List normals,
    required int vertexCount,
    required Float64List out,
  }) {
    final weightTotals = Float64List(vertexCount);
    final positionSums = Float64List(vertexCount * 3);

    for (final state in states) {
      if (!state.used || state.aligned == null) continue;
      final direction = state.alignment!.cameraDirection;
      final baseWeight = state.qualityWeight * _agreementWeight(state);
      final transformed = state.aligned!;

      for (int vertex = 0; vertex < vertexCount; vertex++) {
        final facing = _facingWeight(normals, vertex, direction);
        if (facing <= 0.0) continue;
        final weight = baseWeight * facing;
        if (weight < minVertexWeight) continue;
        weightTotals[vertex] += weight;
        positionSums[vertex * 3] += weight * transformed[vertex * 3];
        positionSums[(vertex * 3) + 1] +=
            weight * transformed[(vertex * 3) + 1];
        positionSums[(vertex * 3) + 2] +=
            weight * transformed[(vertex * 3) + 2];
      }
    }

    var movement = 0.0;
    var movedVertices = 0;
    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final total = weightTotals[vertex];
      if (total < 1e-9) {
        // Never seen by any frame. Carried over unchanged; the support pass will
        // mark it unobserved and nothing will draw or measure it.
        out[vertex * 3] = reference[vertex * 3];
        out[(vertex * 3) + 1] = reference[(vertex * 3) + 1];
        out[(vertex * 3) + 2] = reference[(vertex * 3) + 2];
        continue;
      }
      final nx = positionSums[vertex * 3] / total;
      final ny = positionSums[(vertex * 3) + 1] / total;
      final nz = positionSums[(vertex * 3) + 2] / total;
      movement += math.sqrt(
        math.pow(nx - reference[vertex * 3], 2) +
            math.pow(ny - reference[(vertex * 3) + 1], 2) +
            math.pow(nz - reference[(vertex * 3) + 2], 2),
      );
      movedVertices++;
      out[vertex * 3] = nx;
      out[(vertex * 3) + 1] = ny;
      out[(vertex * 3) + 2] = nz;
    }

    return movedVertices == 0 ? 0.0 : movement / movedVertices;
  }

  /// Per-vertex view counts and view disagreement, against the final shape.
  static _VertexStatistics _vertexStatistics({
    required List<_FrameState> states,
    required Float64List reference,
    required Float64List normals,
    required int vertexCount,
  }) {
    final counts = Uint8List(vertexCount);
    final residuals = Float64List(vertexCount);

    final weightTotals = Float64List(vertexCount);
    final positionSums = Float64List(vertexCount * 3);

    for (final state in states) {
      if (!state.used || state.aligned == null) continue;
      final direction = state.alignment!.cameraDirection;
      final baseWeight = state.qualityWeight * _agreementWeight(state);
      final transformed = state.aligned!;

      for (int vertex = 0; vertex < vertexCount; vertex++) {
        final facing = _facingWeight(normals, vertex, direction);
        if (facing <= 0.0) continue;
        final weight = baseWeight * facing;
        if (weight < minVertexWeight) continue;
        counts[vertex] = (counts[vertex] + 1).clamp(0, 255);
        weightTotals[vertex] += weight;
        positionSums[vertex * 3] += weight * transformed[vertex * 3];
        positionSums[(vertex * 3) + 1] +=
            weight * transformed[(vertex * 3) + 1];
        positionSums[(vertex * 3) + 2] +=
            weight * transformed[(vertex * 3) + 2];
      }
    }

    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final total = weightTotals[vertex];
      if (total < 1e-9 || counts[vertex] == 0) {
        residuals[vertex] = 0.0;
        continue;
      }
      final meanX = positionSums[vertex * 3] / total;
      final meanY = positionSums[(vertex * 3) + 1] / total;
      final meanZ = positionSums[(vertex * 3) + 2] / total;

      var squaredSum = 0.0;
      var weightSum = 0.0;
      for (final state in states) {
        if (!state.used || state.aligned == null) continue;
        final direction = state.alignment!.cameraDirection;
        final facing = _facingWeight(normals, vertex, direction);
        final weight = state.qualityWeight * _agreementWeight(state) * facing;
        if (weight < minVertexWeight) continue;
        final transformed = state.aligned!;
        squaredSum += weight *
            (math.pow(transformed[vertex * 3] - meanX, 2) +
                math.pow(transformed[(vertex * 3) + 1] - meanY, 2) +
                math.pow(transformed[(vertex * 3) + 2] - meanZ, 2));
        weightSum += weight;
      }
      residuals[vertex] =
          weightSum < 1e-9 ? 0.0 : math.sqrt(squaredSum / weightSum);
    }

    return _VertexStatistics(counts: counts, residuals: residuals);
  }

  /// The most frontal, sharpest frame — the reference the others align to.
  static _FrameState? _seedFrame(List<_FrameState> states) {
    _FrameState? best;
    var bestScore = -double.infinity;
    for (final state in states) {
      final yaw = state.frame.yawDeg.abs();
      if (yaw > FaceScanPoseBin.maxAbsoluteYaw) continue;
      final score = state.qualityWeight *
          (1.0 - (yaw / FaceScanPoseBin.maxAbsoluteYaw));
      if (score > bestScore) {
        bestScore = score;
        best = state;
      }
    }
    return best;
  }

  /// Per-landmark weights for the rigid alignment.
  ///
  /// The model's own far-side landmarks are unreliable on a turned head, so they
  /// are damped by how far the frame is turned rather than trusted the same as
  /// the midline points. Mouth landmarks are damped for a different reason:
  /// their position depends on the user's expression, and the alignment is
  /// supposed to be independent of it.
  static Float64List _alignmentWeights(FaceCaptureFrame frame) {
    final weights = Float64List(frame.landmarks.count);
    for (int i = 0; i < weights.length; i++) {
      weights[i] = 1.0;
    }
    final yaw = frame.yawDeg.abs();
    final farSideDamping = yaw <= 12.0 ? 1.0 : (12.0 / yaw).clamp(0.2, 1.0);
    for (final index in FaceLandmarkTopology.unreliableAtYaw) {
      if (index < weights.length) weights[index] = farSideDamping;
    }
    for (final index in FaceLandmarkTopology.expressionSensitiveSubset) {
      if (index < weights.length) weights[index] = 0.1;
    }
    return weights;
  }

  /// How much a frame's overall agreement with the reference counts.
  static double _agreementWeight(_FrameState state) {
    final alignment = state.alignment;
    if (alignment == null) return 0.0;
    final residual = math.max(alignment.residualRms, 1e-6);
    final residualWeight =
        (observedResidualTolerance / residual).clamp(0.15, 1.0);
    return alignment.meanWeight * residualWeight;
  }

  /// How much a frame can be believed about one vertex.
  ///
  /// Falls off with the angle between the vertex's outward normal and the
  /// direction that frame's camera sat in: a vertex facing away from a frame was
  /// not seen by it, whatever the model reported for it. Vertices with a length
  /// of zero — a topology with no triangles to orient them from — count as
  /// visible everywhere, because nothing says otherwise.
  static double _facingWeight(
    Float64List normals,
    int vertex,
    (double, double, double) direction,
  ) {
    final nx = normals[vertex * 3];
    final ny = normals[(vertex * 3) + 1];
    final nz = normals[(vertex * 3) + 2];
    if ((nx * nx) + (ny * ny) + (nz * nz) < 1e-12) return 1.0;
    final cos = (nx * direction.$1) + (ny * direction.$2) + (nz * direction.$3);
    if (cos <= 0.0) return 0.0;
    return cos * cos;
  }

  /// Outward normals for every vertex, oriented per vertex rather than per mesh.
  ///
  /// Three steps, each of which exists because of something the model gives us:
  ///
  /// 1. **Accumulate** area-weighted normals from the triangle list. The cross
  ///    product's magnitude is twice the triangle's area, so larger triangles
  ///    contribute more.
  /// 2. **Fill the gaps.** The ten iris points are reported alongside the mesh but
  ///    are not in its triangle list, so they accumulate nothing. Each takes the
  ///    direction of the eyelid landmark beside it (see
  ///    [FaceLandmarkTopology.normalProxyByIndex]); anything else with no
  ///    triangles takes its nearest indexed neighbour's direction.
  /// 3. **Orient outward, per vertex.** The winding order is the model's, not
  ///    ours, and a single global sign cannot fix a topology whose triangles are
  ///    not all wound the same way. Pointing each normal away from the mesh
  ///    centroid does: a head is convex enough in every region this app measures
  ///    that "away from the centre" and "out of the surface" agree.
  ///
  /// Getting any of this wrong is not a cosmetic problem. A vertex whose normal
  /// faces the wrong way is weighted to zero in every frame that could see it, so
  /// it ends up unobserved and the measurements that rest on it silently vanish.
  /// Outward unit normals of the fused surface, or null when the mesh cannot
  /// orient them.
  ///
  /// The colour baker needs the same per-vertex outward directions the fusion
  /// itself used to decide which frame could see which vertex — sampling a
  /// colour from a photograph that never saw that part of the face would paint
  /// one region with another's pixels. Delegating to the private pass keeps the
  /// two visibility tests from drifting apart.
  static Float64List? vertexNormals(
    Float64List positions,
    List<int> triangles,
    int vertexCount,
  ) {
    if (vertexCount == 0 || positions.length < vertexCount * 3) return null;
    return _vertexNormals(positions, triangles, vertexCount);
  }

  static Float64List _vertexNormals(
    Float64List positions,
    List<int> triangles,
    int vertexCount,
  ) {
    final normals = Float64List(vertexCount * 3);
    for (int t = 0; t + 2 < triangles.length; t += 3) {
      final a = triangles[t];
      final b = triangles[t + 1];
      final c = triangles[t + 2];
      if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;

      final ax = positions[a * 3];
      final ay = positions[(a * 3) + 1];
      final az = positions[(a * 3) + 2];
      final abx = positions[b * 3] - ax;
      final aby = positions[(b * 3) + 1] - ay;
      final abz = positions[(b * 3) + 2] - az;
      final acx = positions[c * 3] - ax;
      final acy = positions[(c * 3) + 1] - ay;
      final acz = positions[(c * 3) + 2] - az;

      final nx = (aby * acz) - (abz * acy);
      final ny = (abz * acx) - (abx * acz);
      final nz = (abx * acy) - (aby * acx);

      for (final vertex in [a, b, c]) {
        normals[vertex * 3] += nx;
        normals[(vertex * 3) + 1] += ny;
        normals[(vertex * 3) + 2] += nz;
      }
    }

    double? lengthAt(int vertex) {
      final nx = normals[vertex * 3];
      final ny = normals[(vertex * 3) + 1];
      final nz = normals[(vertex * 3) + 2];
      return math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
    }

    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final length = lengthAt(vertex)!;
      if (length > 1e-9) continue;

      final proxy = FaceLandmarkTopology.normalProxyByIndex[vertex];
      if (proxy != null && proxy < vertexCount && lengthAt(proxy)! > 1e-9) {
        normals[vertex * 3] = normals[proxy * 3];
        normals[(vertex * 3) + 1] = normals[(proxy * 3) + 1];
        normals[(vertex * 3) + 2] = normals[(proxy * 3) + 2];
        continue;
      }

      // Nearest indexed neighbour with a direction of its own.
      for (int offset = 1; offset < 32; offset++) {
        final before = vertex - offset;
        final after = vertex + offset;
        final candidate = before >= 0 && lengthAt(before)! > 1e-9
            ? before
            : (after < vertexCount && lengthAt(after)! > 1e-9 ? after : -1);
        if (candidate < 0) continue;
        normals[vertex * 3] = normals[candidate * 3];
        normals[(vertex * 3) + 1] = normals[(candidate * 3) + 1];
        normals[(vertex * 3) + 2] = normals[(candidate * 3) + 2];
        break;
      }
    }

    // Mesh centre, the reference "away from" is measured against.
    var centreX = 0.0, centreY = 0.0, centreZ = 0.0;
    for (int vertex = 0; vertex < vertexCount; vertex++) {
      centreX += positions[vertex * 3];
      centreY += positions[(vertex * 3) + 1];
      centreZ += positions[(vertex * 3) + 2];
    }
    centreX /= vertexCount;
    centreY /= vertexCount;
    centreZ /= vertexCount;

    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final length = lengthAt(vertex)!;
      if (length < 1e-12) continue;
      var nx = normals[vertex * 3] / length;
      var ny = normals[(vertex * 3) + 1] / length;
      var nz = normals[(vertex * 3) + 2] / length;

      final outX = positions[vertex * 3] - centreX;
      final outY = positions[(vertex * 3) + 1] - centreY;
      final outZ = positions[(vertex * 3) + 2] - centreZ;
      if (((nx * outX) + (ny * outY) + (nz * outZ)) < 0) {
        nx = -nx;
        ny = -ny;
        nz = -nz;
      }

      normals[vertex * 3] = nx;
      normals[(vertex * 3) + 1] = ny;
      normals[(vertex * 3) + 2] = nz;
    }

    return normals;
  }

  /// Turns view counts and view disagreement into support classes.
  ///
  /// [resolved], when the triangulation ran, is the additional condition that a
  /// vertex's *depth* was observable at all. A vertex two frames of the same
  /// pose agreed about is not observed geometry: they saw the same projection of
  /// it, which says nothing about where it sits along the view axis. Such a
  /// vertex is reported as weak and keeps the position the fusion gave it.
  static List<GeometrySupport> _classify({
    required Uint8List counts,
    required Float64List residuals,
    required int vertexCount,
    Uint8List? resolved,
  }) {
    final result = <GeometrySupport>[];
    for (int vertex = 0; vertex < vertexCount; vertex++) {
      final count = counts[vertex];
      if (count == 0) {
        result.add(GeometrySupport.unobserved);
      } else if (count >= minViewsForObserved &&
          residuals[vertex] <= observedResidualTolerance &&
          (resolved == null || resolved[vertex] == 1)) {
        result.add(GeometrySupport.observed);
      } else {
        result.add(GeometrySupport.weak);
      }
    }
    return result;
  }

  /// Reconstructs twice from disjoint halves of the frames and reports how far
  /// apart the two results sit, in scale-free units.
  ///
  /// This is the run's own consistency check and the number that shows whether a
  /// single scan is stable. Null when either half is too small to fuse.
  static double? _splitHalfConsistency({
    required List<FaceCaptureFrame> frames,
    required List<int> triangles,
    required int vertexCount,
  }) {
    if (frames.length < minimumFrames * 2) return null;

    final firstHalf = <FaceCaptureFrame>[];
    final secondHalf = <FaceCaptureFrame>[];
    // Interleaved by capture order rather than split into an early and a late
    // block: a contiguous split would hand one half a different pose range than
    // the other and measure the capture instead of the reconstruction.
    for (int i = 0; i < frames.length; i++) {
      (i.isEven ? firstHalf : secondHalf).add(frames[i]);
    }
    if (firstHalf.length < minimumFrames || secondHalf.length < minimumFrames) {
      return null;
    }

    // Both halves go through the same path the full run did, so the figure
    // compares two reconstructions of one kind. Comparing a triangulated surface
    // against an averaged one would report the change of method as disagreement
    // between scans.
    _FusionOutcome fusionFor(List<FaceCaptureFrame> frames) {
      final triangulated = _fusionByTriangulation(
        frames: frames,
        triangles: triangles,
        vertexCount: vertexCount,
      );
      if (triangulated != null) return triangulated;
      return _fusionByProcrustes(
            frames: frames,
            triangles: triangles,
            vertexCount: vertexCount,
          ) ??
          _FusionOutcome.empty(vertexCount);
    }

    final left = fusionFor(firstHalf);
    final right = fusionFor(secondHalf);
    if (left.framesUsed == 0 || right.framesUsed == 0) return null;

    final alignment = FaceFrameAligner.solve(
      source: right.positions,
      target: left.positions,
      subset: FaceLandmarkTopology.rigidAlignmentSubset,
    );

    if (alignment == null) return null;

    final alignedRight = Float64List(vertexCount * 3);
    alignment.applyTo(right.positions, alignedRight, count: vertexCount);

    var squaredSum = 0.0;
    var compared = 0;
    for (int vertex = 0; vertex < vertexCount; vertex++) {
      // Only vertices both halves measured: a vertex one half never saw would
      // contribute a comparison of nothing.
      if (left.observationCounts[vertex] == 0) continue;
      if (right.observationCounts[vertex] == 0) continue;
      squaredSum +=
          math.pow(alignedRight[vertex * 3] - left.positions[vertex * 3], 2) +
          math.pow(
            alignedRight[(vertex * 3) + 1] - left.positions[(vertex * 3) + 1],
            2,
          ) +
          math.pow(
            alignedRight[(vertex * 3) + 2] - left.positions[(vertex * 3) + 2],
            2,
          );
      compared++;
    }
    if (compared < 16) return null;
    return math.sqrt(squaredSum / compared);
  }

  /// Drops triangles that index outside the vertex set or repeat a vertex, which
  /// would produce a degenerate normal.
  static List<int> _sanitiseTriangles(List<int> triangles, int vertexCount) {
    final result = <int>[];
    for (int i = 0; i + 2 < triangles.length; i += 3) {
      final a = triangles[i];
      final b = triangles[i + 1];
      final c = triangles[i + 2];
      if (a == b || b == c || a == c) continue;
      if (a < 0 || b < 0 || c < 0) continue;
      if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
      result
        ..add(a)
        ..add(b)
        ..add(c);
    }
    return result;
  }
}

/// One finished fusion: the surface, what supported it, and how it was made.
///
/// Both paths — triangulating and Procrustes — answer in this shape, so everything
/// downstream (support classes, the meta block, the split-half check, the review
/// panel) reads one kind of result and never has to know which path produced it.
class _FusionOutcome {
  final Float64List positions;
  final Uint8List observationCounts;
  final Float64List residuals;

  /// Vertices whose depth was actually resolved. Null on the Procrustes path,
  /// which does not test rank; the support classes then rest on view count and
  /// disagreement alone, exactly as version 1 reported them.
  final Uint8List? resolved;

  final List<FaceCaptureFrame> usedFrames;
  final List<FrameAlignmentRecord> records;
  final int framesUsed;
  final int framesDiscarded;
  final int binsCovered;
  final double yawSpanDeg;
  final double residualRms;
  final int iterations;
  final int triangulatedVertices;
  final double? reprojectionResidual;
  final double? meanPoseRefinementDeg;

  const _FusionOutcome({
    required this.positions,
    required this.observationCounts,
    required this.residuals,
    required this.usedFrames,
    required this.records,
    required this.framesUsed,
    required this.framesDiscarded,
    required this.binsCovered,
    required this.yawSpanDeg,
    required this.residualRms,
    required this.iterations,
    required this.triangulatedVertices,
    required this.reprojectionResidual,
    required this.meanPoseRefinementDeg,
    this.resolved,
  });

  /// An empty outcome, for a half that could not be fused at all.
  factory _FusionOutcome.empty(int vertexCount) => _FusionOutcome(
    positions: Float64List(vertexCount * 3),
    observationCounts: Uint8List(vertexCount),
    residuals: Float64List(vertexCount),
    usedFrames: const [],
    records: const [],
    framesUsed: 0,
    framesDiscarded: 0,
    binsCovered: 0,
    yawSpanDeg: 0.0,
    residualRms: 0.0,
    iterations: 0,
    triangulatedVertices: 0,
    reprojectionResidual: null,
    meanPoseRefinementDeg: null,
  );
}

/// A frame plus the working state one fusion run keeps for it.
class _FrameState {
  final FaceCaptureFrame frame;
  final Float64List positions;

  Float64List? aligned;
  FrameAlignment? alignment;
  bool used = false;
  double qualityWeight = 1.0;

  _FrameState({required this.frame, required this.positions});

  FrameAlignmentRecord toRecord() => FrameAlignmentRecord(
    frameId: frame.frameId,
    binIndex: frame.binIndex,
    yawDeg: frame.yawDeg,
    pitchDeg: frame.pitchDeg,
    rollDeg: frame.rollDeg,
    residualRms: alignment?.residualRms ?? 0.0,
    inlierCount: alignment?.inlierCount ?? 0,
    meanVertexWeight: alignment?.meanWeight ?? 0.0,
    used: used,
  );
}

class _FusionResult {
  /// Per-frame working state after the last alignment, so the triangulation can
  /// read each frame's rotation without re-solving the fusion.
  final List<_FrameState> states;

  final Float64List positions;
  final Uint8List observationCounts;
  final Float64List residuals;
  final List<FrameAlignmentRecord> records;
  final double residualRms;
  final int iterations;
  final int framesUsed;
  final int framesDiscarded;
  final int binsCovered;
  final double yawSpanDeg;
  final int vertexCount;

  const _FusionResult({
    required this.states,
    required this.positions,
    required this.observationCounts,
    required this.residuals,
    required this.records,
    required this.residualRms,
    required this.iterations,
    required this.framesUsed,
    required this.framesDiscarded,
    required this.binsCovered,
    required this.yawSpanDeg,
    required this.vertexCount,
  });
}

class _VertexStatistics {
  final Uint8List counts;
  final Float64List residuals;

  const _VertexStatistics({required this.counts, required this.residuals});
}
