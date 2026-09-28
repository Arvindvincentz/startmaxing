// lib/features/looksmaxing/domain/models/looksmax_tier.dart

import 'dart:math' as math;
import 'package:flutter/material.dart';

enum LooksmaxTier {
  subTier,
  lowTier,
  midTier,
  highTier,
  chadLite,
  chad,
  gigaChad,
}

/// Bands of the proportion-agreement index.
///
/// The enum member names are historical (they were attractiveness ranks); the
/// user-facing strings below are not. They describe how closely the measured
/// proportions sat to the documented reference values, which is the only thing
/// the underlying index claims. Population ranks ("Chad", "Giga Chad") and
/// percentile-of-people claims were deliberately removed because no calibrated
/// population sample backs the index.
extension LooksmaxTierExtension on LooksmaxTier {
  String get displayName {
    switch (this) {
      case LooksmaxTier.subTier:
        return 'Far from reference proportions';
      case LooksmaxTier.lowTier:
        return 'Well away from reference proportions';
      case LooksmaxTier.midTier:
        return 'Mixed agreement with reference proportions';
      case LooksmaxTier.highTier:
        return 'Partly near reference proportions';
      case LooksmaxTier.chadLite:
        return 'Mostly near reference proportions';
      case LooksmaxTier.chad:
        return 'Near reference proportions';
      case LooksmaxTier.gigaChad:
        return 'Close to reference proportions';
    }
  }

  String get badgeLabel {
    switch (this) {
      case LooksmaxTier.subTier:
        return 'FAR FROM REFERENCE';
      case LooksmaxTier.lowTier:
        return 'WELL AWAY FROM REFERENCE';
      case LooksmaxTier.midTier:
        return 'MIXED AGREEMENT';
      case LooksmaxTier.highTier:
        return 'PARTLY NEAR REFERENCE';
      case LooksmaxTier.chadLite:
        return 'MOSTLY NEAR REFERENCE';
      case LooksmaxTier.chad:
        return 'NEAR REFERENCE';
      case LooksmaxTier.gigaChad:
        return 'CLOSE TO REFERENCE';
    }
  }

  double get minScore {
    switch (this) {
      case LooksmaxTier.subTier:
        return 0.0;
      case LooksmaxTier.lowTier:
        return 5.1;
      case LooksmaxTier.midTier:
        return 6.1;
      case LooksmaxTier.highTier:
        return 7.1;
      case LooksmaxTier.chadLite:
        return 8.1;
      case LooksmaxTier.chad:
        return 9.1;
      case LooksmaxTier.gigaChad:
        return 9.6;
    }
  }

  double get maxScore {
    switch (this) {
      case LooksmaxTier.subTier:
        return 5.0;
      case LooksmaxTier.lowTier:
        return 6.0;
      case LooksmaxTier.midTier:
        return 7.0;
      case LooksmaxTier.highTier:
        return 8.0;
      case LooksmaxTier.chadLite:
        return 9.0;
      case LooksmaxTier.chad:
        return 9.5;
      case LooksmaxTier.gigaChad:
        return 10.0;
    }
  }

  Color get accentColor {
    switch (this) {
      case LooksmaxTier.subTier:
        return const Color(0xFFCD7F32); // Bronze
      case LooksmaxTier.lowTier:
        return const Color(0xFFA8B5C2); // Silver Slate
      case LooksmaxTier.midTier:
        return const Color(0xFFFFB300); // Warm Gold
      case LooksmaxTier.highTier:
        return const Color(0xFF00E5FF); // Electric Cyan
      case LooksmaxTier.chadLite:
        return const Color(0xFF2979FF); // Royal Electric Blue
      case LooksmaxTier.chad:
        return const Color(0xFFFF3366); // Crimson Red
      case LooksmaxTier.gigaChad:
        return const Color(0xFFFFD700); // Radiant Sun Gold
    }
  }

  String get description {
    switch (this) {
      case LooksmaxTier.subTier:
        return 'Measured proportions sat far from the documented reference values.';
      case LooksmaxTier.lowTier:
        return 'Measured proportions sat well away from the documented reference values.';
      case LooksmaxTier.midTier:
        return 'Measured proportions were mixed against the documented reference values.';
      case LooksmaxTier.highTier:
        return 'Measured proportions sat partly near the documented reference values.';
      case LooksmaxTier.chadLite:
        return 'Measured proportions sat mostly near the documented reference values.';
      case LooksmaxTier.chad:
        return 'Measured proportions sat close to the documented reference values.';
      case LooksmaxTier.gigaChad:
        return 'Measured proportions sat closest to the documented reference values.';
    }
  }

  static LooksmaxTier fromScore(double score) {
    if (score >= 9.6) return LooksmaxTier.gigaChad;
    if (score >= 9.1) return LooksmaxTier.chad;
    if (score >= 8.1) return LooksmaxTier.chadLite;
    if (score >= 7.1) return LooksmaxTier.highTier;
    if (score >= 6.1) return LooksmaxTier.midTier;
    if (score >= 5.1) return LooksmaxTier.lowTier;
    return LooksmaxTier.subTier;
  }

  /// Modelled position on the 0–10 proportion-agreement scale under an assumed
  /// normal curve. There is no measured population sample behind this number,
  /// so callers must present it as modelled rather than as a real percentile of
  /// people.
  static double calculatePercentile(double score) {
    final z = (score - 5.5) / 1.5;
    final t = 1.0 / (1.0 + 0.2316419 * z.abs());
    final d = 0.3989423 * math.exp(-z * z / 2.0);
    double p = d * t * (0.3193815 + t * (-0.3565638 + t * (1.781478 + t * (-1.821256 + t * 1.330274))));
    double cdf = z >= 0 ? 1.0 - p : p;
    return (cdf * 100.0).clamp(0.1, 99.9);
  }
}
