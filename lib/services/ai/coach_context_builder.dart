// lib/services/ai/coach_context_builder.dart

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../data/database_helper.dart';
import '../../features/looksmaxing/data/look_photo_service.dart';
import '../../features/looksmaxing/domain/models/look_photo_entry.dart';

/// Immutable snapshot of the user's physiological, biometric, nutritional, and training metrics.
@immutable
class CoachContext {
  final String? name;
  final int? age;
  final String? gender;
  final double? heightCm;
  final double? weightKg;
  final double? bodyFatPercentage;

  // Recent Face Scan / Looksmaxing Biometrics
  /// Proportion-agreement index from the last scan, not an attractiveness
  /// rating. The jawline, grooming and cheekbone ratings that used to sit here
  /// are gone: none of them had a measurement behind it.
  final double? overallScore;
  final double? symmetryScore;
  final double? skinClarityScore;
  final double? eyeHarmonyScore;
  final String? aestheticTier;
  final String? archetype;
  final List<String> strengths;
  final List<String> recommendations;
  final DateTime? lastScanDate;

  // Daily Nutritional & Activity Targets
  final int? calorieGoal;
  final int? proteinGoalGrams;
  final int? carbsGoalGrams;
  final int? fatGoalGrams;
  final int? targetSteps;

  // Training Context
  final int? weeklyWorkoutCount;

  const CoachContext({
    this.name,
    this.age,
    this.gender,
    this.heightCm,
    this.weightKg,
    this.bodyFatPercentage,
    this.overallScore,
    this.symmetryScore,
    this.skinClarityScore,
    this.eyeHarmonyScore,
    this.aestheticTier,
    this.archetype,
    this.strengths = const [],
    this.recommendations = const [],
    this.lastScanDate,
    this.calorieGoal,
    this.proteinGoalGrams,
    this.carbsGoalGrams,
    this.fatGoalGrams,
    this.targetSteps,
    this.weeklyWorkoutCount,
  });

  /// Formats the context into a dense, system-prompt friendly prompt segment.
  String toPromptSummary() {
    final buffer = StringBuffer();
    buffer.writeln('### User Profile Context');
    if (name != null) buffer.writeln('- Name: $name');
    if (gender != null) buffer.writeln('- Biological Sex: $gender');
    if (age != null) buffer.writeln('- Age: $age');
    if (heightCm != null) buffer.writeln('- Height: ${heightCm!.toStringAsFixed(1)} cm');
    if (weightKg != null) buffer.writeln('- Current Weight: ${weightKg!.toStringAsFixed(1)} kg');
    if (bodyFatPercentage != null) {
      buffer.writeln('- Body Fat: ${bodyFatPercentage!.toStringAsFixed(1)}%');
    }

    buffer.writeln('\n### Biometric & Facial Harmony Status');
    if (overallScore != null) {
      // Named for what each number is. The old labels ("Biometric Overall
      // Score", "Skin Clarity", "Cheekbones") described validated-looking
      // aesthetic dimensions; these are a proportion index and a luminance
      // variance, and the model reading this prompt should not treat them as
      // more than that.
      buffer.writeln(
          '- Proportion Agreement Index: ${overallScore!.toStringAsFixed(1)} / 10.0');
      buffer.writeln('- Tier: ${aestheticTier ?? "Tier Not Assigned"}');
      buffer.writeln('- Shape Descriptor: ${archetype ?? "Not assigned"}');
      buffer.writeln(
          '- Midline Symmetry Rating: ${symmetryScore?.toStringAsFixed(1) ?? "N/A"}');
      buffer.writeln(
          '- Dermal Uniformity (photo luminance): ${skinClarityScore?.toStringAsFixed(1) ?? "N/A"}');
      buffer.writeln(
          '- Eye-Line Levelness: ${eyeHarmonyScore?.toStringAsFixed(1) ?? "N/A"}');
      buffer.writeln(
          '- Note: no jaw, cheekbone or grooming measurement exists for this user.');
      if (strengths.isNotEmpty) {
        buffer.writeln('- Key Observed Strengths: ${strengths.join(", ")}');
      }
      if (recommendations.isNotEmpty) {
        buffer.writeln('- Prior Protocols: ${recommendations.join("; ")}');
      }
      if (lastScanDate != null) {
        buffer.writeln(
            '- Last Scan Date: ${lastScanDate!.toIso8601String().split("T").first}');
      }
    } else {
      buffer.writeln('- No baseline biometric face scan logged yet.');
    }

    buffer.writeln('\n### Daily Nutritional & Activity Targets');
    if (calorieGoal != null) buffer.writeln('- Calorie Target: $calorieGoal kcal');
    if (proteinGoalGrams != null) buffer.writeln('- Protein Target: ${proteinGoalGrams}g');
    if (carbsGoalGrams != null) buffer.writeln('- Carbs Target: ${carbsGoalGrams}g');
    if (fatGoalGrams != null) buffer.writeln('- Fat Target: ${fatGoalGrams}g');
    if (targetSteps != null) buffer.writeln('- Daily Steps Target: $targetSteps steps');

    if (weeklyWorkoutCount != null) {
      buffer.writeln('\n### Training Context');
      buffer.writeln('- Logged Workouts This Week: $weeklyWorkoutCount');
    }

    return buffer.toString().trim();
  }
}

/// Assembles user profile, facial aesthetics, daily nutritional goals, and training data into [CoachContext].
class CoachContextBuilder {
  const CoachContextBuilder._();

  /// Asynchronously builds a fresh [CoachContext] from current persistent stores.
  static Future<CoachContext> build() async {
    String? name;
    int? age;
    String? gender;
    double? heightCm;
    double? weightKg;
    double? bodyFat;
    int? calorieGoal;
    int? proteinGoal;
    int? carbsGoal;
    int? fatGoal;
    int? targetSteps;

    // 1. Extract profile and settings from database if available
    try {
      final db = DatabaseHelper.driftDb;
      if (db != null) {
        final profile = await (db.select(db.profiles)..limit(1)).getSingleOrNull();
        if (profile != null) {
          name = profile.username;
          gender = profile.gender;
          heightCm = profile.height?.toDouble();
          if (profile.birthday != null) {
            final now = DateTime.now();
            var calcAge = now.year - profile.birthday!.year;
            if (now.month < profile.birthday!.month ||
                (now.month == profile.birthday!.month && now.day < profile.birthday!.day)) {
              calcAge--;
            }
            if (calcAge > 0 && calcAge < 120) {
              age = calcAge;
            }
          }
        }

        final settings = await (db.select(db.appSettings)..limit(1)).getSingleOrNull();
        if (settings != null) {
          targetSteps = settings.targetSteps;
          calorieGoal = settings.targetCalories;
          proteinGoal = settings.targetProtein;
          carbsGoal = settings.targetCarbs;
          fatGoal = settings.targetFat;
        }

        final latestWeight = await (db.select(db.measurements)
              ..where((t) => t.type.equals('weight'))
              ..orderBy([(t) => OrderingTerm.desc(t.date)])
              ..limit(1))
            .getSingleOrNull();
        if (latestWeight != null) {
          weightKg = latestWeight.value;
        }

        final latestFat = await (db.select(db.measurements)
              ..where((t) => t.type.equals('body_fat'))
              ..orderBy([(t) => OrderingTerm.desc(t.date)])
              ..limit(1))
            .getSingleOrNull();
        if (latestFat != null) {
          bodyFat = latestFat.value;
        }
      }
    } catch (e) {
      debugPrint('[CoachContextBuilder] Error fetching database profile: $e');
    }

    // 2. Extract latest Look Photo biometric data
    LookPhotoEntry? latestLook;
    try {
      await LookPhotoService.instance.init();
      latestLook = LookPhotoService.instance.latestEntry;
    } catch (e) {
      debugPrint('[CoachContextBuilder] Error fetching latest look entry: $e');
    }

    int? weeklyWorkouts;
    try {
      final db = DatabaseHelper.driftDb;
      if (db != null) {
        final now = DateTime.now();
        final startOfWeek = now.subtract(Duration(days: now.weekday - 1));
        final weekStart =
            DateTime(startOfWeek.year, startOfWeek.month, startOfWeek.day);
        final countQuery = await (db.select(db.workoutLogs)
              ..where((t) => t.startTime.isBiggerOrEqualValue(weekStart)))
            .get();
        weeklyWorkouts = countQuery.length;
      }
    } catch (_) {}

    return CoachContext(
      name: name,
      age: age,
      gender: gender,
      heightCm: heightCm,
      weightKg: weightKg,
      bodyFatPercentage: bodyFat,
      overallScore: latestLook?.overallScore,
      symmetryScore: latestLook?.symmetryScore,
      skinClarityScore: latestLook?.skinClarityScore,
      eyeHarmonyScore: latestLook?.eyeHarmonyScore,
      aestheticTier: latestLook?.aestheticTier,
      archetype: latestLook?.archetype,
      strengths: latestLook?.strengths ?? const [],
      recommendations: latestLook?.recommendations ?? const [],
      lastScanDate: latestLook?.createdAt,
      calorieGoal: calorieGoal,
      proteinGoalGrams: proteinGoal,
      carbsGoalGrams: carbsGoal,
      fatGoalGrams: fatGoal,
      targetSteps: targetSteps,
      weeklyWorkoutCount: weeklyWorkouts,
    );
  }
}
