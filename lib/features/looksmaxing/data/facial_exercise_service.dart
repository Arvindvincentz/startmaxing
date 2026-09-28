// lib/features/looksmaxing/data/facial_exercise_service.dart

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FacialExercise {
  final String id;
  final String title;
  final String subtitle;
  final String muscleTag;
  final int sets;
  final int reps;
  final int holdSeconds;
  final String instructions;
  final String benefits;

  const FacialExercise({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.muscleTag,
    required this.sets,
    required this.reps,
    required this.holdSeconds,
    required this.instructions,
    required this.benefits,
  });
}

class FacialExerciseService extends ChangeNotifier {
  static final FacialExerciseService instance = FacialExerciseService._();
  FacialExerciseService._();

  static const String _completedKey = 'trainlibre_completed_facial_exercises';
  static const String _streakKey = 'trainlibre_facial_exercise_streak';
  static const String _lastCompletionDateKey = 'trainlibre_facial_exercise_last_date';

  final List<FacialExercise> _exercises = const [
    FacialExercise(
      id: 'mewing_tongue_press',
      title: 'Tongue Roof Press (Hard Mewing)',
      subtitle: 'Maxillary lift & submental tightening',
      muscleTag: '[Tongue / Palate]',
      sets: 3,
      reps: 1,
      holdSeconds: 30,
      instructions:
          'Place the tip of your tongue just behind the front teeth without touching them. Vacuum-seal the entire body and posterior third of the tongue firmly against the roof of the mouth. Hold posture with lips sealed.',
      benefits:
          'Elevates the hyoid bone, tightens submental tissue under the chin, and trains correct resting oral posture.',
    ),
    FacialExercise(
      id: 'platysma_chin_up',
      title: 'Chin-Up & Platysma Stretch',
      subtitle: 'Mandibular angle & neck elongation',
      muscleTag: '[Platysma / Jawline]',
      sets: 3,
      reps: 15,
      holdSeconds: 5,
      instructions:
          'Look directly up at the ceiling. Jut your lower jaw forward and slightly upward until you feel tension across the front of your throat. Hold each repetition for 5 seconds before resetting.',
      benefits:
          'Strengthens the platysma sheath, sharpening the cervicomental angle between neck and jawline.',
    ),
    FacialExercise(
      id: 'mandibular_roll',
      title: 'Jawline Mandibular Roll',
      subtitle: 'Masseter blood flow & jawline angularity',
      muscleTag: '[Masseter / Jawline]',
      sets: 3,
      reps: 12,
      holdSeconds: 3,
      instructions:
          'Gently glide your lower jaw forward, then slowly trace a small, controlled circular movement. Engage the masseter without clenching or clicking the temporomandibular joint.',
      benefits:
          'Enhances lymphatic circulation around the jawline angle and tones the masseter boundary.',
    ),
    FacialExercise(
      id: 'proper_swallow_form',
      title: 'Tongue Sweep Swallow Form',
      subtitle: 'Buccinator atrophy & cheek hollows',
      muscleTag: '[Swallow / Buccinator]',
      sets: 2,
      reps: 10,
      holdSeconds: 2,
      instructions:
          'Take a small sip of water. Smile slightly to lock cheeks in place. Swallow strictly by sweeping the tongue backwards against the hard palate. Cheek muscles must remain 100% relaxed.',
      benefits:
          'Prevents hypertrophied cheek (buccinator) muscles from causing roundness, promoting hollow cheek definition.',
    ),
    FacialExercise(
      id: 'scm_neck_curls',
      title: 'SCM Neck Curl-Up',
      subtitle: 'Lateral neck thickness & jawline framing',
      muscleTag: '[Neck / SCM]',
      sets: 3,
      reps: 15,
      holdSeconds: 2,
      instructions:
          'Lie flat on your back on a bench or bed with your head suspended just off the edge. Slowly tuck your chin towards your sternum and curl your head upward. Pause at peak contraction, then lower slowly.',
      benefits:
          'Builds the sternocleidomastoid muscles which frame the jawline and give the lower face a strong, masculine foundation.',
    ),
  ];

  List<FacialExercise> get exercises => _exercises;

  Set<String> _completedToday = {};
  int _streak = 0;
  bool _initialized = false;

  Set<String> get completedToday => Set.unmodifiable(_completedToday);
  int get streak => _streak;
  bool isCompleted(String id) => _completedToday.contains(id);
  bool get allCompletedToday =>
      _exercises.isNotEmpty && _completedToday.length >= _exercises.length;

  Future<void> init() async {
    if (_initialized) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final todayStr = _formatDate(DateTime.now());
      final lastDate = prefs.getString(_lastCompletionDateKey);

      if (lastDate == todayStr) {
        final raw = prefs.getString(_completedKey);
        if (raw != null) {
          final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
          _completedToday = list.map((e) => e.toString()).toSet();
        }
      } else {
        _completedToday = {};
      }

      _streak = prefs.getInt(_streakKey) ?? 0;
    } catch (e) {
      debugPrint('[FacialExerciseService] init error: $e');
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  Future<void> toggleCompletion(String id) async {
    await init();
    if (_completedToday.contains(id)) {
      _completedToday.remove(id);
    } else {
      _completedToday.add(id);
    }

    final prefs = await SharedPreferences.getInstance();
    final todayStr = _formatDate(DateTime.now());
    await prefs.setString(_lastCompletionDateKey, todayStr);
    await prefs.setString(_completedKey, jsonEncode(_completedToday.toList()));

    // Update streak if all completed
    if (_completedToday.length == _exercises.length) {
      final lastStreakDate = prefs.getString('${_streakKey}_last_awarded');
      if (lastStreakDate != todayStr) {
        _streak += 1;
        await prefs.setInt(_streakKey, _streak);
        await prefs.setString('${_streakKey}_last_awarded', todayStr);
      }
    }

    notifyListeners();
  }

  String _formatDate(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}
