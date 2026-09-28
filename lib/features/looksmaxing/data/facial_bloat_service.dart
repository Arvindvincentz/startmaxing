// lib/features/looksmaxing/data/facial_bloat_service.dart

import 'package:flutter/material.dart';

enum FacialBloatLevel {
  chiseled,
  mild,
  high,
}

class FacialBloatResult {
  final double score; // 0 (bone chiseled) to 100 (heavily bloated)
  final FacialBloatLevel level;
  final double sodiumMg;
  final double waterMl;
  final double carbsG;
  final String statusTitle;
  final String statusExplanation;
  final List<String> debloatProtocols;

  const FacialBloatResult({
    required this.score,
    required this.level,
    required this.sodiumMg,
    required this.waterMl,
    required this.carbsG,
    required this.statusTitle,
    required this.statusExplanation,
    required this.debloatProtocols,
  });

  Color get accentColor {
    switch (level) {
      case FacialBloatLevel.chiseled:
        return const Color(0xFF00E5FF); // Electric Cyan
      case FacialBloatLevel.mild:
        return const Color(0xFFFFB300); // Amber
      case FacialBloatLevel.high:
        return const Color(0xFFFF5252); // Coral Red
    }
  }

  String get levelLabel {
    switch (level) {
      case FacialBloatLevel.chiseled:
        return 'OPTIMAL / CHISELED';
      case FacialBloatLevel.mild:
        return 'MILD PUFFINESS';
      case FacialBloatLevel.high:
        return 'HIGH WATER RETENTION';
    }
  }
}

class FacialBloatService {
  static final FacialBloatService instance = FacialBloatService._();
  FacialBloatService._();

  /// Calculates the Facial Bloat Index (0 to 100).
  ///
  /// Biological rationale:
  /// - High sodium draws subcutaneous extracellular water, directly masking jawline delineation.
  /// - Insufficient hydration triggers compensatory aldosterone release, retaining water.
  /// - High carbohydrate intake binds ~3-4g water per gram of glycogen stored.
  FacialBloatResult calculate({
    required double sodiumMg,
    required double waterMl,
    required double carbsG,
  }) {
    double bloat = 20.0; // Baseline healthy resting facial water retention

    // 1. Sodium impact (Optimal threshold: ~2000mg)
    if (sodiumMg > 2300) {
      bloat += ((sodiumMg - 2300) / 400.0) * 8.0;
    } else if (sodiumMg < 1500 && sodiumMg > 500) {
      bloat -= 5.0;
    }

    // 2. Hydration counter-effect (Optimal threshold: ~3000ml)
    if (waterMl < 1800) {
      bloat += 22.0; // Aldosterone puffiness penalty
    } else if (waterMl >= 3000) {
      bloat -= 12.0; // Natural diuretic flush
    } else if (waterMl >= 2200) {
      bloat -= 5.0;
    }

    // 3. Carbohydrate glycogen binding (Threshold: 200g)
    if (carbsG > 260) {
      bloat += ((carbsG - 260) / 50.0) * 6.0;
    } else if (carbsG < 100 && carbsG > 0) {
      bloat -= 8.0; // Low glycogen depletion lean look
    }

    bloat = bloat.clamp(5.0, 98.0);

    FacialBloatLevel level;
    String title;
    String explanation;
    List<String> protocols = [];

    if (bloat <= 32) {
      level = FacialBloatLevel.chiseled;
      title = "Peak Mandibular Sharpness";
      explanation =
          "Subcutaneous water levels are minimal. Masseter angles and cheekbone contours are fully visible.";
      protocols = [
        "Maintain balanced sodium to potassium ratio (1:2).",
        "Keep current fluid intake steady throughout the day.",
        "Practice nasal breathing to avoid dry-mouth lower face puffiness.",
      ];
    } else if (bloat <= 62) {
      level = FacialBloatLevel.mild;
      title = "Mild Buccal Puffiness";
      explanation =
          "Mild extracellular fluid retention noted around the lower cheeks and submental region.";
      protocols = [
        "Drink 500ml water immediately to stimulate sodium flushing.",
        "Add potassium-rich foods (spinach, avocado, coconut water).",
        "Perform a 2-minute cold water face splash or ice-roller routine.",
        "Perform the 3-minute lymphatic drainage jaw massage.",
      ];
    } else {
      level = FacialBloatLevel.high;
      title = "Elevated Facial Water Retention";
      explanation =
          "Significant sodium/carb holding is masking gonial angles and softening jawline delineation.";
      protocols = [
        "Hydration Flush: Drink 1.0L water over the next 90 minutes.",
        "Restrict added salt and processed snacks for the rest of today.",
        "Dandelion root tea or green tea for natural mild diuresis.",
        "15 minutes light steady-state cardio or sauna to sweat out excess sodium.",
        "Sleep with your head slightly elevated tonight to prevent pooling.",
      ];
    }

    return FacialBloatResult(
      score: bloat,
      level: level,
      sodiumMg: sodiumMg,
      waterMl: waterMl,
      carbsG: carbsG,
      statusTitle: title,
      statusExplanation: explanation,
      debloatProtocols: protocols,
    );
  }
}
