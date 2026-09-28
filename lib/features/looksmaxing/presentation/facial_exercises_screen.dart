// lib/features/looksmaxing/presentation/facial_exercises_screen.dart

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../../services/haptic_feedback_service.dart';
import '../../../../util/design_constants.dart';
import '../../../../widgets/common/global_app_bar.dart';
import '../data/facial_exercise_service.dart';

class FacialExercisesScreen extends StatefulWidget {
  const FacialExercisesScreen({super.key});

  @override
  State<FacialExercisesScreen> createState() => _FacialExercisesScreenState();
}

class _FacialExercisesScreenState extends State<FacialExercisesScreen> {
  static const Color _darkCard = Color(0xFF1C1C1E);

  @override
  void initState() {
    super.initState();
    FacialExerciseService.instance.init();
  }

  void _openExerciseRunner(FacialExercise exercise) {
    HapticFeedbackService.instance.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ExerciseExecutionSheet(exercise: exercise),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final onSurfaceVariant = theme.colorScheme.onSurfaceVariant;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: const GlobalAppBar(
        title: "DAILY FACIAL ROUTINES",
      ),
      body: ListenableBuilder(
        listenable: FacialExerciseService.instance,
        builder: (context, _) {
          final service = FacialExerciseService.instance;
          final exercises = service.exercises;
          final completedCount = service.completedToday.length;
          final totalCount = exercises.length;
          final streak = service.streak;

          return ListView(
            padding: const EdgeInsets.all(DesignConstants.screenPaddingHorizontal),
            children: [
              // Hero Status Card
              Container(
                padding: const EdgeInsets.all(DesignConstants.spacingM),
                decoration: BoxDecoration(
                  color: _darkCard,
                  borderRadius: BorderRadius.circular(DesignConstants.borderRadiusL),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: DesignConstants.streakAccentColor.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: DesignConstants.streakAccentColor.withValues(alpha: 0.4)),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(LucideIcons.flame, color: DesignConstants.streakAccentColor, size: 14),
                                  const SizedBox(width: 4),
                                  Text(
                                    "$streak-DAY STREAK",
                                    style: const TextStyle(
                                      color: DesignConstants.streakAccentColor,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: primary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: primary.withValues(alpha: 0.4)),
                          ),
                          child: Text(
                            "$completedCount / $totalCount COMPLETED",
                            style: TextStyle(
                              color: primary,
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      "Mewing & Jawline Posture Conditioning",
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      "Consistent daily oral posture and cervical neck strengthening elevate the hyoid bone, tone the submental triangle, and delineate the mandibular angle.",
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Progress bar
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: totalCount > 0 ? (completedCount / totalCount) : 0,
                        minHeight: 6,
                        backgroundColor: const Color(0xFF2C2C2E),
                        valueColor: AlwaysStoppedAnimation<Color>(primary),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: DesignConstants.spacingL),

              // Section title
              Row(
                children: [
                  Icon(LucideIcons.list_todo, size: 15, color: onSurfaceVariant),
                  const SizedBox(width: 8),
                  Text(
                    "TODAY'S PROTOCOLS",
                    style: TextStyle(
                      color: onSurfaceVariant,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: DesignConstants.spacingS),

              // Exercises List
              ...exercises.map((exercise) {
                final isDone = service.isCompleted(exercise.id);

                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: _darkCard,
                    borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
                    border: Border.all(
                      color: isDone
                          ? primary.withValues(alpha: 0.4)
                          : Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    onTap: () => _openExerciseRunner(exercise),
                    leading: GestureDetector(
                      onTap: () {
                        HapticFeedbackService.mediumImpact();
                        service.toggleCompletion(exercise.id);
                      },
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: isDone ? primary : Colors.transparent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isDone ? primary : Colors.white38,
                            width: 1.5,
                          ),
                        ),
                        child: isDone
                            ? const Icon(LucideIcons.check, color: Colors.white, size: 16)
                            : null,
                      ),
                    ),
                    title: Text(
                      exercise.title,
                      style: TextStyle(
                        color: isDone ? Colors.white60 : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                        decoration: isDone ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4.0),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: primary.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              exercise.muscleTag,
                              style: TextStyle(
                                color: primary,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            "${exercise.sets} sets × ${exercise.reps > 1 ? '${exercise.reps} reps' : '${exercise.holdSeconds}s'}",
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    trailing: const Icon(LucideIcons.chevron_right, color: Colors.white38, size: 18),
                  ),
                );
              }),
            ],
          );
        },
      ),
    );
  }
}

class _ExerciseExecutionSheet extends StatefulWidget {
  final FacialExercise exercise;

  const _ExerciseExecutionSheet({required this.exercise});

  @override
  State<_ExerciseExecutionSheet> createState() => _ExerciseExecutionSheetState();
}

class _ExerciseExecutionSheetState extends State<_ExerciseExecutionSheet> {
  int _secondsRemaining = 0;
  bool _isRunning = false;
  Timer? _timer;
  int _currentSet = 1;

  @override
  void initState() {
    super.initState();
    _secondsRemaining = widget.exercise.holdSeconds;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startTimer() {
    HapticFeedbackService.mediumImpact();
    setState(() => _isRunning = true);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_secondsRemaining > 1) {
        setState(() => _secondsRemaining--);
      } else {
        t.cancel();
        HapticFeedbackService.instance.vibrate();
        setState(() {
          _isRunning = false;
          if (_currentSet < widget.exercise.sets) {
            _currentSet++;
            _secondsRemaining = widget.exercise.holdSeconds;
          } else {
            _secondsRemaining = 0;
          }
        });
      }
    });
  }

  void _pauseTimer() {
    HapticFeedbackService.instance.lightImpact();
    _timer?.cancel();
    setState(() => _isRunning = false);
  }

  void _resetTimer() {
    HapticFeedbackService.instance.lightImpact();
    _timer?.cancel();
    setState(() {
      _isRunning = false;
      _secondsRemaining = widget.exercise.holdSeconds;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final isDone = FacialExerciseService.instance.isCompleted(widget.exercise.id);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1C1C1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(
        top: 16,
        left: DesignConstants.screenPaddingHorizontal,
        right: DesignConstants.screenPaddingHorizontal,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Drag handle
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),

          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: primary.withValues(alpha: 0.3)),
                ),
                child: Text(
                  widget.exercise.muscleTag,
                  style: TextStyle(
                    color: primary,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(LucideIcons.x, size: 20, color: Colors.white70),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 8),

          Text(
            widget.exercise.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            widget.exercise.subtitle,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 16),

          // Instructions card
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF2C2C2E),
              borderRadius: BorderRadius.circular(DesignConstants.borderRadiusM),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(LucideIcons.info, size: 14, color: primary),
                    const SizedBox(width: 6),
                    Text(
                      "TECHNIQUE & POSTURE CUE",
                      style: TextStyle(
                        color: primary,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  widget.exercise.instructions,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.9),
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Countdown Timer Gauge
          Center(
            child: Column(
              children: [
                Text(
                  "SET $_currentSet OF ${widget.exercise.sets}",
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 110,
                  height: 110,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: primary, width: 2.5),
                    boxShadow: [
                      BoxShadow(
                        color: primary.withValues(alpha: 0.15),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      "${_secondsRemaining}s",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: Icon(_isRunning ? LucideIcons.pause : LucideIcons.play),
                      color: primary,
                      iconSize: 28,
                      onPressed: _isRunning ? _pauseTimer : _startTimer,
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      icon: const Icon(LucideIcons.rotate_ccw),
                      color: Colors.white54,
                      iconSize: 22,
                      onPressed: _resetTimer,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Complete Button
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: isDone ? const Color(0xFF2C2C2E) : primary,
              foregroundColor: Colors.white,
              side: isDone
                  ? BorderSide(color: Colors.white.withValues(alpha: 0.12))
                  : null,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: Icon(isDone ? LucideIcons.check_check : LucideIcons.check, size: 18),
            label: Text(
              isDone ? "Completed (Tap to Undo)" : "Mark as Complete",
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
            onPressed: () {
              HapticFeedbackService.mediumImpact();
              FacialExerciseService.instance.toggleCompletion(widget.exercise.id);
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
    );
  }
}
