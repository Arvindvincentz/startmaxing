// lib/features/looksmaxing/domain/models/face_scan_result.dart

import 'package:flutter/foundation.dart';

import 'face_depth_relief.dart';
import 'face_landmark_topology.dart';
import 'face_reconstruction.dart';

/// The reconstruction's own summary: what the capture covered, how well each
/// vertex was supported, how the scale was established, and what it could not
/// measure. Small enough to keep inside a stored entry.
///
/// One definition serves the review payload and the stored entry metadata, so a
/// scan described the moment it was taken and the same scan read back later
/// describe themselves identically.
Map<String, dynamic> reconstructionSummary(
  FaceReconstruction mesh, {
  List<String> limits = const [],
}) {
  final splitHalf = mesh.meta.splitHalfRms;
  return {
    'frames_used': mesh.meta.framesUsed,
    'frames_discarded': mesh.meta.framesDiscarded,
    'bins_covered': mesh.meta.binsCovered,
    'yaw_span_deg': double.parse(mesh.meta.yawSpanDeg.toStringAsFixed(2)),
    'residual_rms': double.parse(mesh.meta.residualRms.toStringAsFixed(5)),
    if (splitHalf != null)
      'split_half_rms': double.parse(splitHalf.toStringAsFixed(5)),
    'observed_vertices': mesh.meta.observedVertices,
    'weak_vertices': mesh.meta.weakVertices,
    'unobserved_vertices': mesh.meta.unobservedVertices,
    'vertex_count': mesh.vertexCount,
    'scale_source': mesh.scale.source,
    'scale_note': mesh.scale.note,
    'limits': limits,
  };
}

/// What one guided scan produced.
///
/// This is the object the rest of the app passes around instead of a set of
/// photographs: either a [reconstruction] built from many views, or a named
/// reason why no geometry was built. There is no third state — in particular
/// there is no result that carries a score but no geometry, which is the shape
/// the old three-photo flow took and the reason its numbers could not be checked
/// against anything.
///
/// [limits] is the honest summary of what the capture did *not* support, in the
/// words the review screen shows. It is derived from the reconstruction's own
/// metadata (pose coverage, support counts, alignment residual, split-half
/// agreement, and whether absolute scale was measured), so it cannot drift out
/// of step with the geometry it describes.
@immutable
class FaceScanResult {
  /// The fused geometry, or null when the capture could not support one.
  final FaceReconstruction? reconstruction;

  /// Display-only photoreal relief built from the frontal photograph, when the
  /// on-device depth model produced one. Never measured — see [FaceDepthRelief]
  /// for why this is a separate surface rather than a reconstruction.
  final FaceDepthRelief? relief;

  /// What the on-device depth pass did, in one plain line — including why it
  /// produced nothing. The pass is deliberately quiet in its logs (this
  /// device's log buffer floods within seconds), so the screen itself carries
  /// the outcome: a relief the user cannot see and cannot diagnose is worse
  /// than a sentence saying what happened.
  final String? reliefStatus;

  /// Why there is no geometry. Null when [reconstruction] is present.
  final String? unavailableReason;

  /// What this capture could not measure, in plain words.
  final List<String> limits;

  /// Frames the capture kept, and frames that survived alignment.
  final int framesKept;

  /// Distinct pose bins the kept frames covered.
  final int binsCovered;

  /// Yaw range the kept frames span, in degrees.
  final double yawSpanDeg;

  const FaceScanResult({
    this.reconstruction,
    this.relief,
    this.reliefStatus,
    this.unavailableReason,
    this.limits = const [],
    this.framesKept = 0,
    this.binsCovered = 0,
    this.yawSpanDeg = 0.0,
  });

  /// A scan that produced no geometry, with the reason stated.
  factory FaceScanResult.unavailable({
    required String reason,
    int framesKept = 0,
    int binsCovered = 0,
    double yawSpanDeg = 0.0,
    FaceDepthRelief? relief,
    String? reliefStatus,
  }) => FaceScanResult(
    unavailableReason: reason,
    relief: relief,
    reliefStatus: reliefStatus,
    framesKept: framesKept,
    binsCovered: binsCovered,
    yawSpanDeg: yawSpanDeg,
  );

  /// A scan that produced geometry, with its limitations worked out from that
  /// geometry's own metadata.
  factory FaceScanResult.fromReconstruction(
    FaceReconstruction reconstruction, {
    required int framesKept,
    required int binsCovered,
    required double yawSpanDeg,
    FaceDepthRelief? relief,
    String? reliefStatus,
  }) => FaceScanResult(
    reconstruction: reconstruction,
    relief: relief,
    reliefStatus: reliefStatus,
    limits: _limitsOf(reconstruction),
    framesKept: framesKept,
    binsCovered: binsCovered,
    yawSpanDeg: yawSpanDeg,
  );

  bool get hasGeometry => reconstruction != null;

  /// Whether this scan carries the display-only photoreal relief.
  bool get hasRelief => relief != null;

  FaceScale get scale => reconstruction?.scale ?? FaceScale.scaleFree;

  int get observedVertices => reconstruction?.meta.observedVertices ?? 0;

  int get weakVertices => reconstruction?.meta.weakVertices ?? 0;

  int get unobservedVertices => reconstruction?.meta.unobservedVertices ?? 0;

  int get framesUsed => reconstruction?.meta.framesUsed ?? 0;

  double get observedFraction => reconstruction?.meta.observedFraction ?? 0.0;

  double? get residualRms => reconstruction?.meta.residualRms;

  double? get splitHalfRms => reconstruction?.meta.splitHalfRms;

  /// Whether the capture had enough angular spread to measure anything along the
  /// view axis. Same rule the measurement engine applies, stated once here so
  /// the scan screen can say so before a scan is even finished.
  bool get hasAngularSpread => binsCovered >= 2 && yawSpanDeg >= 25.0;

  /// One line describing the geometry, for a log or a summary.
  String get geometrySummary {
    final mesh = reconstruction;
    if (mesh == null) {
      return 'no reconstruction: ${unavailableReason ?? 'reason not recorded'}';
    }
    return '${mesh.meta.framesUsed} frames over ${mesh.meta.binsCovered} poses '
        'spanning ${mesh.meta.yawSpanDeg.toStringAsFixed(0)}°, '
        '${mesh.meta.observedVertices} observed vertices, residual '
        '${mesh.meta.residualRms.toStringAsFixed(4)} interocular units';
  }

  /// The same scan, with a photograph's coordinates attached to its geometry.
  ///
  /// Used for texturing, after the geometry is fused. The measurements, the
  /// limits and the capture statistics are untouched: this adds where each
  /// vertex sits on a picture, not what shape the surface has.
  FaceScanResult withTexture({
    required Float64List coordinates,
    required String source,
  }) {
    final mesh = reconstruction;
    if (mesh == null) return this;
    return FaceScanResult(
      reconstruction: mesh.withTexture(coordinates: coordinates, source: source),
      relief: relief,
      reliefStatus: reliefStatus,
      unavailableReason: unavailableReason,
      limits: limits,
      framesKept: framesKept,
      binsCovered: binsCovered,
      yawSpanDeg: yawSpanDeg,
    );
  }

  /// The same scan, with the display-only photoreal relief attached.
  ///
  /// Used after the on-device depth pass. Nothing measured changes — nothing
  /// about the relief is a measurement — and a scan that already carries one
  /// replaces it. Works whether or not a reconstruction exists, so a capture
  /// whose frames never fused still gets its photoreal view.
  FaceScanResult withRelief(FaceDepthRelief newRelief) => FaceScanResult(
    reconstruction: reconstruction,
    relief: newRelief,
    reliefStatus: reliefStatus,
    unavailableReason: unavailableReason,
    limits: limits,
    framesKept: framesKept,
    binsCovered: binsCovered,
    yawSpanDeg: yawSpanDeg,
  );

  /// The same scan, with the depth pass's one-line outcome attached.
  FaceScanResult withReliefStatus(String status) => FaceScanResult(
    reconstruction: reconstruction,
    relief: relief,
    reliefStatus: status,
    unavailableReason: unavailableReason,
    limits: limits,
    framesKept: framesKept,
    binsCovered: binsCovered,
    yawSpanDeg: yawSpanDeg,
  );

  /// The same scan, with colours sampled from the capture's own photographs.
  ///
  /// Used after texturing. As with [withTexture], nothing measured changes:
  /// this adds what colour each vertex is, not where it sits or what shape the
  /// surface has.
  FaceScanResult withReconstruction(FaceReconstruction mesh) {
    if (reconstruction == null) return this;
    return FaceScanResult(
      reconstruction: mesh,
      relief: relief,
      reliefStatus: reliefStatus,
      unavailableReason: unavailableReason,
      limits: limits,
      framesKept: framesKept,
      binsCovered: binsCovered,
      yawSpanDeg: yawSpanDeg,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    if (reconstruction != null) 'reconstruction': reconstruction!.toJson(),
    // Display-only, but stored with the same care: a saved scan should look
    // the same when it is reopened as it did the moment it was taken.
    if (relief != null) 'relief': relief!.toJson(),
    if (reliefStatus != null) 'relief_status': reliefStatus,
    if (unavailableReason != null) 'unavailable_reason': unavailableReason,
    'limits': limits,
    'frames_kept': framesKept,
    'bins_covered': binsCovered,
    'yaw_span_deg': double.parse(yawSpanDeg.toStringAsFixed(2)),
  };

  factory FaceScanResult.fromJson(Map<String, dynamic> json) {
    final rawReconstruction = json['reconstruction'];
    return FaceScanResult(
      reconstruction: rawReconstruction is Map<String, dynamic>
          ? FaceReconstruction.fromJson(rawReconstruction)
          : null,
      relief: json['relief'] is Map<String, dynamic>
          ? FaceDepthRelief.fromJson(json['relief'] as Map<String, dynamic>)
          : null,
      reliefStatus: json['relief_status'] as String?,
      unavailableReason: json['unavailable_reason'] as String?,
      limits: [
        for (final limit in (json['limits'] as List<dynamic>?) ?? const [])
          limit.toString(),
      ],
      framesKept: (json['frames_kept'] as num?)?.toInt() ?? 0,
      binsCovered: (json['bins_covered'] as num?)?.toInt() ?? 0,
      yawSpanDeg: (json['yaw_span_deg'] as num?)?.toDouble() ?? 0.0,
    );
  }

  /// Works out what this reconstruction cannot support, from the reconstruction
  /// itself rather than from a checklist someone has to remember to update.
  static List<String> _limitsOf(FaceReconstruction mesh) {
    final limits = <String>[];
    final meta = mesh.meta;

    if (mesh.meta.binsCovered < 2 || mesh.meta.yawSpanDeg < 25.0) {
      limits.add(
        'This capture did not turn far enough to measure anything along the '
        'view axis, so the chin and nasal projections and the jaw angle are '
        'left out rather than estimated.',
      );
    }

    const jawIndices = <int>[
      FaceLandmarkTopology.gonionA,
      FaceLandmarkTopology.gonionB,
      FaceLandmarkTopology.ramusA,
      FaceLandmarkTopology.ramusB,
      FaceLandmarkTopology.mandibularBodyA,
      FaceLandmarkTopology.mandibularBodyB,
    ];
    final jawSeen = jawIndices
        .where((index) => mesh.supportOf(index) != GeometrySupport.unobserved)
        .length;
    if (jawSeen < jawIndices.length) {
      limits.add(
        'The jaw was only partly in view ($jawSeen of ${jawIndices.length} '
        'jaw landmarks reconstructed), so the jaw measurements rest on fewer '
        'points than usual.',
      );
    }

    if (!mesh.scale.isAbsolute) {
      limits.add(
        'No depth sensor was used, so every length is a multiple of the '
        'interocular distance; no millimetre figure is claimed.',
      );
    }

    if (meta.framesDiscarded > 0) {
      limits.add(
        '${meta.framesDiscarded} of ${meta.framesDiscarded + meta.framesUsed} '
        'frames did not align with the rest and were excluded rather than '
        'averaged in.',
      );
    }

    if (meta.unobservedVertices > 0) {
      limits.add(
        '${meta.unobservedVertices} surface points were never seen by the '
        'capture; they are left out of the mesh instead of being filled in.',
      );
    }

    if (meta.weakVertices > 0) {
      limits.add(
        '${meta.weakVertices} points were seen by a single frame only, and are '
        'drawn dimmer and measured with lower confidence.',
      );
    }

    final splitHalf = meta.splitHalfRms;
    if (splitHalf == null) {
      limits.add(
        'There were too few frames to build the reconstruction twice from '
        'disjoint halves, so it carries no independent cross-check.',
      );
    } else if (splitHalf > 0.01) {
      limits.add(
        'The two independent halves of the capture disagree by '
        '${splitHalf.toStringAsFixed(3)} interocular units, so this mesh is '
        'less certain than a clean sweep would be.',
      );
    }

    return limits;
  }
}
