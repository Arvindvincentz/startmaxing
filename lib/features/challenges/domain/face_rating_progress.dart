// lib/features/challenges/domain/face_rating_progress.dart

import '../../looksmaxing/domain/models/look_photo_entry.dart';

/// Improvement, in points on the 0-10 face-score scale, that a face-rating
/// challenge aims for. Reaching it fills the challenge progress bar.
const double kFaceRatingTargetGain = 1.0;

/// The face scans that fall inside a challenge window, oldest first.
///
/// [LookPhotoService.allEntries] is newest-first, so the order is normalised
/// here rather than relying on the caller.
List<LookPhotoEntry> faceScansInWindow({
  required DateTime startedAt,
  required List<LookPhotoEntry> entries,
}) {
  return entries
      .where((e) => !e.createdAt.isBefore(startedAt))
      .toList()
    ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
}

/// The signed score improvement seen inside the window, or `null` when fewer
/// than two scans fall inside it — a single scan cannot show a change.
double? faceRatingGain({
  required DateTime startedAt,
  required List<LookPhotoEntry> entries,
}) {
  final inWindow = faceScansInWindow(startedAt: startedAt, entries: entries);
  if (inWindow.length < 2) return null;

  final baseline = inWindow.first.overallScore;
  var best = baseline;
  for (final scan in inWindow) {
    if (scan.overallScore > best) best = scan.overallScore;
  }
  return best - baseline;
}

/// Progress (0.0-1.0) of a face-rating challenge, measured as the best score
/// reached inside the window relative to the first scan in it.
///
/// Returns 0.0 while the window holds fewer than two scans, so a brand-new
/// challenge reads as "not started" rather than as a fake positive.
double computeFaceRatingProgress({
  required DateTime startedAt,
  required List<LookPhotoEntry> entries,
}) {
  final gain = faceRatingGain(startedAt: startedAt, entries: entries);
  if (gain == null) return 0.0;
  return (gain / kFaceRatingTargetGain).clamp(0.0, 1.0).toDouble();
}
