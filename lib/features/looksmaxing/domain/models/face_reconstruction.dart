// lib/features/looksmaxing/domain/models/face_reconstruction.dart

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'face_landmark_topology.dart';

/// How well a reconstructed vertex is supported by the captured frames.
///
/// This distinction is the whole point of the reconstruction being honest. A
/// vertex is only called [observed] when more than one frame actually saw it and
/// those views agree within tolerance; a single-view vertex is [weak]; a vertex
/// no frame could see is [unobserved] and is never rendered or measured. No
/// template, canonical model or morphable fit fills a gap here — a hole is
/// reported as a hole.
enum GeometrySupport {
  /// Two or more views support this vertex and their disagreement is within
  /// tolerance.
  observed,

  /// Exactly one view supports it, or the views disagree beyond tolerance.
  /// Reported and rendered as low confidence; measurements resting on it are
  /// labelled accordingly.
  weak,

  /// No usable view. Not surface, not measurable, not drawn.
  unobserved,

  /// Surface this scan did not see and that the completion pass added instead:
  /// the cranium behind the hairline, the ears, the neck, the eyeball behind the
  /// lids. It is geometry, so it is drawn — and it is **not** a measurement, so
  /// no measurement and no support count may read it. Keeping it in the same
  /// enum as the observed classes is what makes that rule checkable rather than
  /// a comment: every support-consuming code path already has to name a case.
  modelled;

  static GeometrySupport fromStorage(int code) => switch (code) {
    0 => GeometrySupport.observed,
    1 => GeometrySupport.weak,
    3 => GeometrySupport.modelled,
    _ => GeometrySupport.unobserved,
  };

  /// Whether a measurement may read a vertex with this support. Modelled
  /// surface is never measured: the app reports what it saw, and says what it
  /// added.
  bool get isMeasurable => this == GeometrySupport.observed || this == weak;

  /// Whether the vertex is drawn at all.
  bool get isDrawn => this != GeometrySupport.unobserved;

  int get storageCode => index;
}

/// One vertex of the fused mesh.
@immutable
class ReconstructionVertex {
  /// Position in scale-free face units, where the interocular distance is 1.0.
  ///
  /// Not millimetres. See [FaceScale] for the one path that can attach an
  /// absolute scale, and note that it is a separate, explicitly-sourced value.
  final double x;
  final double y;
  final double z;

  /// Number of frames that contributed to this vertex with a usable weight.
  final int observationCount;

  /// Weighted mean residual of the contributing frames at this vertex, in
  /// scale-free units. Lower means the views agreed more closely.
  final double weightedResidual;

  final GeometrySupport support;

  const ReconstructionVertex({
    required this.x,
    required this.y,
    required this.z,
    required this.observationCount,
    required this.weightedResidual,
    required this.support,
  });
}

/// One frame's contribution, kept so a stored scan can be audited.
@immutable
class FrameAlignmentRecord {
  final int frameId;
  final int binIndex;
  final double yawDeg;
  final double pitchDeg;
  final double rollDeg;
  final double residualRms;
  final int inlierCount;
  final double meanVertexWeight;
  final bool used;

  const FrameAlignmentRecord({
    required this.frameId,
    required this.binIndex,
    required this.yawDeg,
    required this.pitchDeg,
    required this.rollDeg,
    required this.residualRms,
    required this.inlierCount,
    required this.meanVertexWeight,
    required this.used,
  });

  Map<String, dynamic> toJson() => {
    'frame_id': frameId,
    'bin': binIndex,
    'yaw_deg': double.parse(yawDeg.toStringAsFixed(2)),
    'pitch_deg': double.parse(pitchDeg.toStringAsFixed(2)),
    'roll_deg': double.parse(rollDeg.toStringAsFixed(2)),
    'residual_rms': double.parse(residualRms.toStringAsFixed(5)),
    'inlier_count': inlierCount,
    'mean_vertex_weight': double.parse(meanVertexWeight.toStringAsFixed(4)),
    'used': used,
  };

  factory FrameAlignmentRecord.fromJson(Map<String, dynamic> json) =>
      FrameAlignmentRecord(
        frameId: (json['frame_id'] as num?)?.toInt() ?? 0,
        binIndex: (json['bin'] as num?)?.toInt() ?? 0,
        yawDeg: (json['yaw_deg'] as num?)?.toDouble() ?? 0.0,
        pitchDeg: (json['pitch_deg'] as num?)?.toDouble() ?? 0.0,
        rollDeg: (json['roll_deg'] as num?)?.toDouble() ?? 0.0,
        residualRms: (json['residual_rms'] as num?)?.toDouble() ?? 0.0,
        inlierCount: (json['inlier_count'] as num?)?.toInt() ?? 0,
        meanVertexWeight:
            (json['mean_vertex_weight'] as num?)?.toDouble() ?? 0.0,
        used: json['used'] as bool? ?? false,
      );
}

/// How the reconstruction's scale-free units relate to the physical world.
///
/// Exactly one source can make the app report a length in millimetres: an
/// on-device depth measurement with camera intrinsics and absolute accuracy. On
/// every other device the app reports ratios and angles and says so — MediaPipe's
/// z channel is a relative depth, and no amount of arithmetic turns it into a
/// distance.
@immutable
class FaceScale {
  /// True only when [millimetresPerUnit] came from measured depth.
  final bool isAbsolute;

  /// Millimetres per scale-free unit (i.e. per interocular distance) when
  /// [isAbsolute]. Null otherwise.
  final double? millimetresPerUnit;

  /// Depth samples behind the estimate.
  final int sampleCount;

  /// Spread of those samples, in millimetres. A large spread means the estimate
  /// should not be trusted for fine measurements.
  final double spreadMm;

  /// Where it came from: `scale-free` or `lidar-absolute`.
  final String source;

  /// Anything the reader needs to know to interpret it, in plain words.
  final String note;

  const FaceScale({
    required this.isAbsolute,
    required this.millimetresPerUnit,
    required this.sampleCount,
    required this.spreadMm,
    required this.source,
    required this.note,
  });

  /// The default: ratios and angles only.
  static const FaceScale scaleFree = FaceScale(
    isAbsolute: false,
    millimetresPerUnit: null,
    sampleCount: 0,
    spreadMm: 0.0,
    source: 'scale-free',
    note:
        'Perceptual proportions only. A camera frame carries no scale '
        'reference, so no millimetre measurement is claimed.',
  );

  Map<String, dynamic> toJson() => {
    'is_absolute': isAbsolute,
    if (millimetresPerUnit != null)
      'millimetres_per_unit':
          double.parse(millimetresPerUnit!.toStringAsFixed(4)),
    'sample_count': sampleCount,
    'spread_mm': double.parse(spreadMm.toStringAsFixed(2)),
    'source': source,
    'note': note,
  };

  factory FaceScale.fromJson(Map<String, dynamic> json) => FaceScale(
    isAbsolute: json['is_absolute'] as bool? ?? false,
    millimetresPerUnit: (json['millimetres_per_unit'] as num?)?.toDouble(),
    sampleCount: (json['sample_count'] as num?)?.toInt() ?? 0,
    spreadMm: (json['spread_mm'] as num?)?.toDouble() ?? 0.0,
    source: json['source'] as String? ?? 'scale-free',
    note: json['note'] as String? ?? '',
  );
}

/// What the reconstruction run produced, and how.
@immutable
class ReconstructionMeta {
  /// Version of the fusion maths. Bumped when a change would move numbers.
  final int algorithmVersion;

  /// Version of the landmark topology the vertices are indexed by.
  final int topologyVersion;

  /// Frames that contributed, and frames the quality gate let through but the
  /// alignment discarded.
  final int framesUsed;
  final int framesDiscarded;

  /// Distinct pose bins the used frames cover, and the yaw range they span.
  final int binsCovered;
  final double yawSpanDeg;

  /// RMS landmark residual after alignment, in scale-free units.
  final double residualRms;

  /// RMS vertex difference between two independent reconstructions built from
  /// disjoint halves of the frames — the run's own consistency check. Null when
  /// there were too few frames to split.
  final double? splitHalfRms;

  final int iterations;

  /// Vertex support counts, so the UI never has to recompute them.
  final int observedVertices;
  final int weakVertices;
  final int unobservedVertices;

  /// Vertices the completion pass added, and which no measurement reads.
  final int modelledVertices;

  /// Vertices whose depth the triangulation actually resolved, as opposed to
  /// vertices that only agreed in projection. Zero on a version-1 scan.
  final int triangulatedVertices;

  /// Mean reprojection residual of the triangulated surface, in frame units
  /// (fractions of an interocular distance). Null when the scan was not
  /// triangulated. This is the number that says whether the surface explains the
  /// photographs: sub-pixel-shaped projections that agree across poses are a
  /// measurement; a large residual is a surface that only looks plausible.
  final double? reprojectionResidual;

  /// How far the solve had to turn the frames away from the pose their rigid
  /// alignment implied, averaged over the views, in degrees. Small means the
  /// alignment already described the turn; large means the projections disagreed
  /// with it and the refinement corrected it, which is worth knowing before
  /// trusting any depth number.
  final double? meanPoseRefinementDeg;

  /// Engine identity, stated so a stored scan can be told apart from one
  /// measured differently.
  final String engineId;
  final String meshModel;

  final DateTime createdAt;

  /// Per-frame provenance.
  final List<FrameAlignmentRecord> frames;

  const ReconstructionMeta({
    required this.algorithmVersion,
    required this.topologyVersion,
    required this.framesUsed,
    required this.framesDiscarded,
    required this.binsCovered,
    required this.yawSpanDeg,
    required this.residualRms,
    required this.splitHalfRms,
    required this.iterations,
    required this.observedVertices,
    required this.weakVertices,
    required this.unobservedVertices,
    required this.engineId,
    required this.meshModel,
    required this.createdAt,
    required this.frames,
    this.modelledVertices = 0,
    this.triangulatedVertices = 0,
    this.reprojectionResidual,
    this.meanPoseRefinementDeg,
  });

  /// Share of vertices with a genuine multi-view measurement.
  ///
  /// Modelled surface is excluded from both parts of the fraction: a cranium the
  /// app added is not evidence, so counting it in the denominator would make a
  /// scan look better covered the more it invented.
  double get observedFraction {
    final total = observedVertices + weakVertices + unobservedVertices;
    return total == 0 ? 0.0 : observedVertices / total;
  }

  /// Whether the geometry was triangulated across poses rather than averaged.
  bool get isTriangulated =>
      algorithmVersion >= 2 && (reprojectionResidual != null);

  Map<String, dynamic> toJson() => {
    'algorithm_version': algorithmVersion,
    'topology_version': topologyVersion,
    'frames_used': framesUsed,
    'frames_discarded': framesDiscarded,
    'bins_covered': binsCovered,
    'yaw_span_deg': double.parse(yawSpanDeg.toStringAsFixed(1)),
    'residual_rms': double.parse(residualRms.toStringAsFixed(5)),
    if (splitHalfRms != null)
      'split_half_rms': double.parse(splitHalfRms!.toStringAsFixed(5)),
    'iterations': iterations,
    'observed_vertices': observedVertices,
    'weak_vertices': weakVertices,
    'unobserved_vertices': unobservedVertices,
    'modelled_vertices': modelledVertices,
    'triangulated_vertices': triangulatedVertices,
    if (reprojectionResidual != null)
      'reprojection_residual':
          double.parse(reprojectionResidual!.toStringAsFixed(5)),
    if (meanPoseRefinementDeg != null)
      'mean_pose_refinement_deg':
          double.parse(meanPoseRefinementDeg!.toStringAsFixed(2)),
    'engine': engineId,
    'mesh_model': meshModel,
    'created_at': createdAt.toIso8601String(),
    'frames': [for (final frame in frames) frame.toJson()],
  };

  factory ReconstructionMeta.fromJson(Map<String, dynamic> json) =>
      ReconstructionMeta(
        algorithmVersion: (json['algorithm_version'] as num?)?.toInt() ?? 0,
        topologyVersion: (json['topology_version'] as num?)?.toInt() ?? 0,
        framesUsed: (json['frames_used'] as num?)?.toInt() ?? 0,
        framesDiscarded: (json['frames_discarded'] as num?)?.toInt() ?? 0,
        binsCovered: (json['bins_covered'] as num?)?.toInt() ?? 0,
        yawSpanDeg: (json['yaw_span_deg'] as num?)?.toDouble() ?? 0.0,
        residualRms: (json['residual_rms'] as num?)?.toDouble() ?? 0.0,
        splitHalfRms: (json['split_half_rms'] as num?)?.toDouble(),
        iterations: (json['iterations'] as num?)?.toInt() ?? 0,
        observedVertices: (json['observed_vertices'] as num?)?.toInt() ?? 0,
        weakVertices: (json['weak_vertices'] as num?)?.toInt() ?? 0,
        unobservedVertices: (json['unobserved_vertices'] as num?)?.toInt() ?? 0,
        modelledVertices: (json['modelled_vertices'] as num?)?.toInt() ?? 0,
        triangulatedVertices:
            (json['triangulated_vertices'] as num?)?.toInt() ?? 0,
        reprojectionResidual:
            (json['reprojection_residual'] as num?)?.toDouble(),
        meanPoseRefinementDeg:
            (json['mean_pose_refinement_deg'] as num?)?.toDouble(),
        engineId: json['engine'] as String? ?? '',
        meshModel: json['mesh_model'] as String? ?? '',
        createdAt:
            DateTime.tryParse(json['created_at'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        frames: [
          for (final frame in (json['frames'] as List<dynamic>?) ?? const [])
            FrameAlignmentRecord.fromJson(frame as Map<String, dynamic>),
        ],
      );
}

/// The face's own coordinate system, derived from the reconstructed geometry.
///
/// Axis meanings:
///
/// * **w** — up: from the chin towards the forehead, i.e. the face's own vertical.
/// * **u** — lateral: the direction perpendicular to the plane that best mirrors
///   one side of the face onto the other, taken as the mean of the paired
///   landmarks' own left-to-right directions. Using the pairs rather than the
///   midline points matters: the midline landmarks sit almost on a line, so a
///   plane fitted through them alone is close to undetermined, while a dozen
///   paired points spread across the face pin the axis down.
/// * **f** — forward: w × u, oriented so it points out of the face (the nose side).
///
/// Measurements read in this frame are independent of how the user held their
/// head: scale is removed by the reconstruction's normalisation, and roll, pitch
/// and translation are removed here. A scan taken with the head tilted therefore
/// measures the same face as one taken upright — which is the whole point of
/// having a frame at all, and something no single photograph can offer.
@immutable
class FaceFrame {
  final double ux, uy, uz;
  final double wx, wy, wz;
  final double fx, fy, fz;

  const FaceFrame({
    required this.ux,
    required this.uy,
    required this.uz,
    required this.wx,
    required this.wy,
    required this.wz,
    required this.fx,
    required this.fy,
    required this.fz,
  });

  /// Builds the frame, or returns null when the landmarks it needs were not
  /// reconstructed.
  ///
  /// Null means the measurements that depend on this frame cannot be taken from
  /// this scan. That is the honest outcome: a frame fitted to guesses would make
  /// every number downstream of it arbitrary while looking exactly like a
  /// measured one.
  static FaceFrame? from(FaceReconstruction mesh) {
    const trichion = FaceLandmarkTopology.trichion;
    const gnathion = FaceLandmarkTopology.gnathion;
    const pronasale = FaceLandmarkTopology.pronasale;
    const subnasale = FaceLandmarkTopology.subnasale;
    for (final index in [trichion, gnathion, pronasale, subnasale]) {
      if (mesh.supportOf(index) == GeometrySupport.unobserved) return null;
    }

    // Up axis: chin to forehead.
    var wx = mesh.x(trichion) - mesh.x(gnathion);
    var wy = mesh.y(trichion) - mesh.y(gnathion);
    var wz = mesh.z(trichion) - mesh.z(gnathion);
    final wNorm = math.sqrt((wx * wx) + (wy * wy) + (wz * wz));
    if (wNorm < 1e-9) return null;
    wx /= wNorm;
    wy /= wNorm;
    wz /= wNorm;

    // Lateral axis: the mean direction of the paired landmarks.
    var ux = 0.0, uy = 0.0, uz = 0.0;
    var pairs = 0;
    for (final pair in FaceLandmarkTopology.symmetryPairs) {
      final a = pair[0];
      final b = pair[1];
      if (mesh.supportOf(a) == GeometrySupport.unobserved) continue;
      if (mesh.supportOf(b) == GeometrySupport.unobserved) continue;
      var dx = mesh.x(a) - mesh.x(b);
      var dy = mesh.y(a) - mesh.y(b);
      var dz = mesh.z(a) - mesh.z(b);
      final norm = math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
      if (norm < 1e-9) continue;
      dx /= norm;
      dy /= norm;
      dz /= norm;
      // Every pair is oriented the same way by the topology's own ordering, so
      // the directions add rather than cancelling.
      ux += dx;
      uy += dy;
      uz += dz;
      pairs++;
    }
    if (pairs < 4) return null;

    // Make it orthogonal to up.
    final dotWU = (ux * wx) + (uy * wy) + (uz * wz);
    ux -= dotWU * wx;
    uy -= dotWU * wy;
    uz -= dotWU * wz;
    final uNorm = math.sqrt((ux * ux) + (uy * uy) + (uz * uz));
    if (uNorm < 1e-6) return null;
    ux /= uNorm;
    uy /= uNorm;
    uz /= uNorm;

    // Forward = up × lateral.
    var fx = (wy * uz) - (wz * uy);
    var fy = (wz * ux) - (wx * uz);
    var fz = (wx * uy) - (wy * ux);
    final fNorm = math.sqrt((fx * fx) + (fy * fy) + (fz * fz));
    if (fNorm < 1e-6) return null;
    fx /= fNorm;
    fy /= fNorm;
    fz /= fNorm;

    // Orient it towards the nose, which is the only way to tell which side of
    // the face is the front.
    final noseX = mesh.x(pronasale) - mesh.x(subnasale);
    final noseY = mesh.y(pronasale) - mesh.y(subnasale);
    final noseZ = mesh.z(pronasale) - mesh.z(subnasale);
    if (((fx * noseX) + (fy * noseY) + (fz * noseZ)) < 0) {
      fx = -fx;
      fy = -fy;
      fz = -fz;
      ux = -ux;
      uy = -uy;
      uz = -uz;
    }

    return FaceFrame(
      ux: ux, uy: uy, uz: uz,
      wx: wx, wy: wy, wz: wz,
      fx: fx, fy: fy, fz: fz,
    );
  }

  /// Coordinate of a vertex along the lateral axis.
  double lateral(FaceReconstruction mesh, int index) =>
      (mesh.x(index) * ux) + (mesh.y(index) * uy) + (mesh.z(index) * uz);

  /// Coordinate along the face's vertical axis.
  double vertical(FaceReconstruction mesh, int index) =>
      (mesh.x(index) * wx) + (mesh.y(index) * wy) + (mesh.z(index) * wz);

  /// Coordinate along the forward axis.
  double forward(FaceReconstruction mesh, int index) =>
      (mesh.x(index) * fx) + (mesh.y(index) * fy) + (mesh.z(index) * fz);

  /// Signed distance of one vertex from the plane through three landmarks.
  ///
  /// Used for projections such as the chin and nasal profiles, where the
  /// reference plane is the face's own eye-and-nose-base plane rather than any
  /// external coordinate system.
  static double? distanceFromPlane(
    FaceReconstruction mesh, {
    required int planeA,
    required int planeB,
    required int planeC,
    required int point,
  }) {
    for (final index in [planeA, planeB, planeC, point]) {
      if (mesh.supportOf(index) == GeometrySupport.unobserved) return null;
    }
    final abx = mesh.x(planeB) - mesh.x(planeA);
    final aby = mesh.y(planeB) - mesh.y(planeA);
    final abz = mesh.z(planeB) - mesh.z(planeA);
    final acx = mesh.x(planeC) - mesh.x(planeA);
    final acy = mesh.y(planeC) - mesh.y(planeA);
    final acz = mesh.z(planeC) - mesh.z(planeA);
    var nx = (aby * acz) - (abz * acy);
    var ny = (abz * acx) - (abx * acz);
    var nz = (abx * acy) - (aby * acx);
    final norm = math.sqrt((nx * nx) + (ny * ny) + (nz * nz));
    if (norm < 1e-9) return null;
    nx /= norm;
    ny /= norm;
    nz /= norm;
    final px = mesh.x(point) - mesh.x(planeA);
    final py = mesh.y(point) - mesh.y(planeA);
    final pz = mesh.z(point) - mesh.z(planeA);
    return (px * nx) + (py * ny) + (pz * nz);
  }
}

/// A reconstructed face: fused geometry in a common head frame.
///
/// Every vertex position is a function of the captured frames and their solved
/// alignments. Nothing here comes from a template, and [meta] records how many
/// views stood behind each vertex so a reader can check that claim rather than
/// trust it.
@immutable
class FaceReconstruction {
  /// Flat vertex positions: x0, y0, z0, x1, y1, z1, ... in scale-free units.
  final Float64List positions;

  /// Flat triangle index list: a, b, c, a, b, c, ...
  final List<int> triangleIndices;

  /// Vertex count (478 for this topology).
  final int vertexCount;

  final Uint8List observationCounts;
  final Float64List residuals;
  final List<GeometrySupport> support;

  final ReconstructionMeta meta;
  final FaceScale scale;

  /// Texture coordinates for the surface: two numbers per vertex, in the 0..1
  /// frame of the image described by [textureSource]. Null when no photograph of
  /// this face could be mapped onto it, in which case the surface is shown as
  /// geometry with no colour rather than with an invented one.
  ///
  /// These are not geometry. They say where on a photograph each vertex sits, so
  /// the photograph's own pixels can be projected onto the mesh; nothing about
  /// the shape is taken from them.
  final Float64List? textureCoordinates;

  /// What the texture is a photograph of, when there is one.
  final String? textureSource;

  /// Per-vertex colours sampled from the capture's own photographs: three
  /// bytes per vertex, red, green, blue, in vertex order. Null when no colour
  /// was baked onto the surface.
  ///
  /// These are not geometry either, and they are not a texture: each vertex
  /// carries the colour the frames that actually saw it reported, blended by
  /// the same facing weights the geometry itself was fused with. A vertex that
  /// only one photograph saw is coloured from that photograph alone, exactly
  /// as its position is measured from that frame alone.
  final Uint8List? vertexColors;

  /// Where [vertexColors] were sampled from, when there are any.
  final String? colorSource;

  const FaceReconstruction({
    required this.positions,
    required this.triangleIndices,
    required this.vertexCount,
    required this.observationCounts,
    required this.residuals,
    required this.support,
    required this.meta,
    required this.scale,
    this.textureCoordinates,
    this.textureSource,
    this.vertexColors,
    this.colorSource,
  });

  /// Whether this surface carries a photograph to render it with.
  bool get hasTextureCoordinates =>
      textureCoordinates != null &&
      textureCoordinates!.length >= vertexCount * 2;

  /// Whether this surface carries colours sampled from the capture itself.
  bool get hasVertexColors =>
      vertexColors != null && vertexColors!.length >= vertexCount * 3;

  /// Red, green, blue of one vertex, or null when the surface has no baked
  /// colours or the index is outside them.
  (int, int, int)? colorOf(int index) {
    final colors = vertexColors;
    if (colors == null) return null;
    final base = index * 3;
    if (base + 2 >= colors.length) return null;
    return (colors[base], colors[base + 1], colors[base + 2]);
  }

  /// The same surface, with a photograph's own coordinates attached.
  ///
  /// Refuses a coordinate list that does not match the vertex count: a mismatch
  /// would put one part of a face's photograph onto another part of the
  /// geometry, which is worse than showing no picture at all.
  FaceReconstruction withTexture({
    required Float64List coordinates,
    required String source,
  }) {
    if (coordinates.length < vertexCount * 2) {
      throw ArgumentError(
        'Texture coordinates must cover every vertex: got '
        '${coordinates.length ~/ 2} for $vertexCount vertices.',
      );
    }
    return FaceReconstruction(
      positions: positions,
      triangleIndices: triangleIndices,
      vertexCount: vertexCount,
      observationCounts: observationCounts,
      residuals: residuals,
      support: support,
      meta: meta,
      scale: scale,
      textureCoordinates: coordinates,
      textureSource: source,
      vertexColors: vertexColors,
      colorSource: colorSource,
    );
  }

  /// The same surface, with colours sampled from the capture's own frames.
  ///
  /// Refuses a colour list that does not cover every vertex, for the same
  /// reason [withTexture] refuses a short coordinate list: a partial colouring
  /// would paint one part of the face with another part's pixels.
  FaceReconstruction withVertexColors({
    required Uint8List colors,
    required String source,
  }) {
    if (colors.length < vertexCount * 3) {
      throw ArgumentError(
        'Vertex colours must cover every vertex: got ${colors.length ~/ 3} '
        'for $vertexCount vertices.',
      );
    }
    return FaceReconstruction(
      positions: positions,
      triangleIndices: triangleIndices,
      vertexCount: vertexCount,
      observationCounts: observationCounts,
      residuals: residuals,
      support: support,
      meta: meta,
      scale: scale,
      textureCoordinates: textureCoordinates,
      textureSource: textureSource,
      vertexColors: colors,
      colorSource: source,
    );
  }

  double x(int index) => positions[index * 3];

  double y(int index) => positions[(index * 3) + 1];

  double z(int index) => positions[(index * 3) + 2];

  int get triangleCount => triangleIndices.length ~/ 3;

  /// Support of the vertex at [index], defaulting to unobserved when the index
  /// is outside the reconstructed set.
  GeometrySupport supportOf(int index) =>
      index >= 0 && index < support.length
      ? support[index]
      : GeometrySupport.unobserved;

  /// Whether a triangle may be drawn: all three corners must have been seen.
  ///
  /// A triangle touching an unobserved vertex would be drawing surface the
  /// capture never reached, which is the difference between a reconstruction and
  /// an invention.
  bool triangleIsSupported(int triangle) {
    final base = triangle * 3;
    if (base + 2 >= triangleIndices.length) return false;
    for (int i = 0; i < 3; i++) {
      if (supportOf(triangleIndices[base + i]) == GeometrySupport.unobserved) {
        return false;
      }
    }
    return true;
  }

  /// One-ring neighbourhood of every vertex, from the triangle list: for each
  /// vertex, the distinct other vertices that share a triangle with it.
  ///
  /// This is the mesh's own graph — the natural neighbourhood for anything that
  /// wants to diffuse across the surface, because it follows the face's actual
  /// triangulation rather than an index-order guess. Vertices outside the
  /// triangulated sheet (the iris points) have empty neighbourhoods and are
  /// left alone by any diffusion built on this.
  List<List<int>> adjacencyOfVertices() {
    final sets = List<Set<int>>.generate(vertexCount, (_) => <int>{});
    final triangles = triangleIndices;
    for (int t = 0; t + 2 < triangles.length; t += 3) {
      final a = triangles[t];
      final b = triangles[t + 1];
      final c = triangles[t + 2];
      if (a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
      if (a != b) {
        sets[a].add(b);
        sets[b].add(a);
      }
      if (b != c) {
        sets[b].add(c);
        sets[c].add(b);
      }
      if (a != c) {
        sets[a].add(c);
        sets[c].add(a);
      }
    }
    return [
      for (final set in sets) set.toList()..sort(),
    ];
  }

  /// Distance between two vertices, in scale-free units.
  double distance(int a, int b) {
    final dx = x(a) - x(b);
    final dy = y(a) - y(b);
    final dz = z(a) - z(b);
    return math.sqrt((dx * dx) + (dy * dy) + (dz * dz));
  }

  /// Triangular area of a triangle by vertex indices, in scale-free units.
  double triangleArea(int a, int b, int c) {
    final abx = x(b) - x(a);
    final aby = y(b) - y(a);
    final abz = z(b) - z(a);
    final acx = x(c) - x(a);
    final acy = y(c) - y(a);
    final acz = z(c) - z(a);
    final cx = (aby * acz) - (abz * acy);
    final cy = (abz * acx) - (abx * acz);
    final cz = (abx * acy) - (aby * acx);
    return 0.5 * math.sqrt((cx * cx) + (cy * cy) + (cz * cz));
  }

  /// Texture coordinate of one vertex, in the 0..1 frame of the texture image,
  /// or null when the surface has none.
  double? textureU(int index) {
    final uv = textureCoordinates;
    if (uv == null || index < 0 || (index * 2) + 1 >= uv.length) return null;
    return uv[index * 2];
  }

  double? textureV(int index) {
    final uv = textureCoordinates;
    if (uv == null || index < 0 || (index * 2) + 1 >= uv.length) return null;
    return uv[(index * 2) + 1];
  }

  /// Converts a scale-free length to millimetres when — and only when — an
  /// absolute scale exists. Returns null otherwise, so a caller cannot
  /// accidentally print a millimetre figure the data does not support.
  double? millimetresFor(double scaleFreeLength) {
    final perUnit = scale.millimetresPerUnit;
    if (!scale.isAbsolute || perUnit == null) return null;
    return scaleFreeLength * perUnit;
  }

  /// Compact JSON payload for storage next to the scan.
  Map<String, dynamic> toJson() => {
    'positions': [
      for (int i = 0; i < positions.length; i++)
        double.parse(positions[i].toStringAsFixed(5)),
    ],
    'triangles': triangleIndices,
    'vertex_count': vertexCount,
    'observation_counts': observationCounts.toList(),
    'residuals': [
      for (int i = 0; i < residuals.length; i++)
        double.parse(residuals[i].toStringAsFixed(5)),
    ],
    'support': [for (final value in support) value.storageCode],
    'meta': meta.toJson(),
    'scale': scale.toJson(),
    // Only when a photograph was mapped onto the surface. A scan that produced
    // none stores no coordinates rather than zeroes, which would project the
    // whole face onto one corner of the picture.
    if (textureCoordinates != null)
      'texture_coordinates': [
        for (int i = 0; i < textureCoordinates!.length; i++)
          double.parse(textureCoordinates![i].toStringAsFixed(5)),
      ],
    if (textureSource != null) 'texture_source': textureSource,
    // Whole bytes: a colour channel's quantisation is already finer than the
    // sampling noise that produced it.
    if (vertexColors != null) 'vertex_colors': vertexColors!.toList(),
    if (colorSource != null) 'color_source': colorSource,
  };

  factory FaceReconstruction.fromJson(Map<String, dynamic> json) {
    final vertexCount = (json['vertex_count'] as num?)?.toInt() ?? 0;
    final rawPositions = (json['positions'] as List<dynamic>?) ?? const [];
    final positions = Float64List(vertexCount * 3);
    for (int i = 0; i < math.min(rawPositions.length, positions.length); i++) {
      positions[i] = (rawPositions[i] as num).toDouble();
    }

    final rawCounts = (json['observation_counts'] as List<dynamic>?) ?? const [];
    final observationCounts = Uint8List(vertexCount);
    for (int i = 0; i < math.min(rawCounts.length, vertexCount); i++) {
      observationCounts[i] = (rawCounts[i] as num).toInt().clamp(0, 255);
    }

    final rawResiduals = (json['residuals'] as List<dynamic>?) ?? const [];
    final residuals = Float64List(vertexCount);
    for (int i = 0; i < math.min(rawResiduals.length, vertexCount); i++) {
      residuals[i] = (rawResiduals[i] as num).toDouble();
    }

    final rawSupport = (json['support'] as List<dynamic>?) ?? const [];
    final support = <GeometrySupport>[
      for (int i = 0; i < vertexCount; i++)
        i < rawSupport.length
            ? GeometrySupport.fromStorage((rawSupport[i] as num).toInt())
            : GeometrySupport.unobserved,
    ];

    final rawTexture = json['texture_coordinates'] as List<dynamic>?;
    Float64List? textureCoordinates;
    if (rawTexture != null && rawTexture.length >= vertexCount * 2) {
      textureCoordinates = Float64List(vertexCount * 2);
      for (int i = 0; i < textureCoordinates.length; i++) {
        textureCoordinates[i] = (rawTexture[i] as num).toDouble();
      }
    }

    Uint8List? vertexColors;
    final rawColors = json['vertex_colors'] as List<dynamic>?;
    if (rawColors != null && rawColors.length >= vertexCount * 3) {
      vertexColors = Uint8List(vertexCount * 3);
      for (int i = 0; i < vertexColors.length; i++) {
        vertexColors[i] = (rawColors[i] as num).toInt().clamp(0, 255);
      }
    }

    return FaceReconstruction(
      positions: positions,
      triangleIndices: [
        for (final index in (json['triangles'] as List<dynamic>?) ?? const [])
          (index as num).toInt(),
      ],
      vertexCount: vertexCount,
      observationCounts: observationCounts,
      residuals: residuals,
      support: support,
      meta: ReconstructionMeta.fromJson(
        (json['meta'] as Map<String, dynamic>?) ?? const {},
      ),
      scale: FaceScale.fromJson(
        (json['scale'] as Map<String, dynamic>?) ?? const {},
      ),
      textureCoordinates: textureCoordinates,
      textureSource: json['texture_source'] as String?,
      vertexColors: vertexColors,
      colorSource: json['color_source'] as String?,
    );
  }

  /// A copy with a different scale, used when an absolute measurement arrives
  /// after the geometry was fused. The geometry itself is untouched.
  FaceReconstruction withScale(FaceScale newScale) => FaceReconstruction(
    positions: positions,
    triangleIndices: triangleIndices,
    vertexCount: vertexCount,
    observationCounts: observationCounts,
    residuals: residuals,
    support: support,
    meta: meta,
    scale: newScale,
    textureCoordinates: textureCoordinates,
    textureSource: textureSource,
    vertexColors: vertexColors,
    colorSource: colorSource,
  );
}
