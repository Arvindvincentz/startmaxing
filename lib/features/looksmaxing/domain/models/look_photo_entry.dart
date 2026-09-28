// lib/features/looksmaxing/domain/models/look_photo_entry.dart

/// One saved face scan.
///
/// Field names are unchanged wherever the quantity survived, because entries are
/// persisted as JSON and old rows have to keep parsing. What changed is what the
/// numbers mean:
///
/// * [overallScore] is the proportion-agreement index — how close the measured
///   proportions sat to documented reference values — not an attractiveness
///   rating. See `FacialLandmarkAnalyzer.proportionMatchScore`.
/// * [skinClarityScore] is dermal uniformity from photo luminance variance.
/// * `jawlineScore`, `groomingScore` and `cheekboneScore` are gone. None of the
///   three had a measurement behind it: the jawline number came from a face-box
///   ÷ eye-spacing ratio, and grooming and cheekbone were arithmetic blends of
///   two other scores. Old entries still carry them in their JSON and they are
///   simply ignored on read.
/// * [meshPath] and [meshMeta] are new, and only a guided multi-view scan has
///   them: the fused geometry itself is written beside the photo as a sidecar
///   and the entry keeps the path plus the reconstruction's own summary, so a
///   stored scan can still show its mesh and say how well supported it was.
class LookPhotoEntry {
  final String id;
  final String imagePath;
  final DateTime createdAt;
  final double overallScore;

  /// Per-dimension readings, nullable because an external model may not answer
  /// for a dimension and a scan that produced no reading must not store a
  /// substituted one.
  final double? symmetryScore;
  final double? skinClarityScore;
  final String summary;
  final List<String> recommendations;

  final double? eyeHarmonyScore;
  final String? aestheticTier;
  final String? archetype;
  final List<String>? strengths;

  /// Which engine produced this entry, so scans made by the old pixel heuristics
  /// can be told apart from landmark measurements instead of sitting beside them
  /// as equals. Null for entries saved before this field existed.
  final String? engine;
  final String? engineDetail;

  /// The full measurement map, including each value's source and inputs, so the
  /// review screen's "Measured from" panel still works for a stored scan.
  final Map<String, dynamic>? measurements;

  /// File the reconstruction was written to, or null when the scan was a
  /// single-frame one and there is no geometry to store.
  final String? meshPath;

  /// What the reconstruction covered: frames and poses, per-vertex support
  /// counts, alignment residual, split-half agreement, how the scale was
  /// established, and what the capture could not measure. Kept in the entry
  /// itself so a stored scan reads as honestly as a fresh one.
  final Map<String, dynamic>? meshMeta;

  const LookPhotoEntry({
    required this.id,
    required this.imagePath,
    required this.createdAt,
    required this.overallScore,
    required this.summary,
    required this.recommendations,
    this.symmetryScore,
    this.skinClarityScore,
    this.eyeHarmonyScore,
    this.aestheticTier,
    this.archetype,
    this.strengths,
    this.engine,
    this.engineDetail,
    this.measurements,
    this.meshPath,
    this.meshMeta,
  });

  /// Whether a stored scan has geometry beside it that can be shown.
  bool get hasMesh => meshPath != null;

  /// True when this entry was produced by the landmark analyser rather than the
  /// old min-luminance heuristics.
  bool get isLandmarkMeasured =>
      engine != null && engine!.contains('Landmark');

  Map<String, dynamic> toJson() => {
        'id': id,
        'imagePath': imagePath,
        'createdAt': createdAt.toIso8601String(),
        'overallScore': overallScore,
        if (symmetryScore != null) 'symmetryScore': symmetryScore,
        if (skinClarityScore != null) 'skinClarityScore': skinClarityScore,
        'summary': summary,
        'recommendations': recommendations,
        if (eyeHarmonyScore != null) 'eyeHarmonyScore': eyeHarmonyScore,
        if (aestheticTier != null) 'aestheticTier': aestheticTier,
        if (archetype != null) 'archetype': archetype,
        if (strengths != null) 'strengths': strengths,
        if (engine != null) 'engine': engine,
        if (engineDetail != null) 'engineDetail': engineDetail,
        if (measurements != null) 'measurements': measurements,
        if (meshPath != null) 'meshPath': meshPath,
        if (meshMeta != null) 'meshMeta': meshMeta,
      };

  factory LookPhotoEntry.fromJson(Map<String, dynamic> json) {
    return LookPhotoEntry(
      id: json['id'] as String,
      imagePath: json['imagePath'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      overallScore: (json['overallScore'] as num).toDouble(),
      symmetryScore: (json['symmetryScore'] as num?)?.toDouble(),
      skinClarityScore: (json['skinClarityScore'] as num?)?.toDouble(),
      summary: json['summary'] as String? ?? '',
      recommendations: (json['recommendations'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      eyeHarmonyScore: (json['eyeHarmonyScore'] as num?)?.toDouble(),
      aestheticTier: json['aestheticTier'] as String?,
      archetype: json['archetype'] as String?,
      strengths: (json['strengths'] as List<dynamic>?)
          ?.map((e) => e.toString())
          .toList(),
      engine: json['engine'] as String?,
      engineDetail: json['engineDetail'] as String?,
      measurements: json['measurements'] as Map<String, dynamic>?,
      meshPath: json['meshPath'] as String?,
      meshMeta: json['meshMeta'] as Map<String, dynamic>?,
    );
  }
}
