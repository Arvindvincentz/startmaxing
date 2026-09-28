import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../services/haptic_feedback_service.dart';

class DailyChallenge {
  final String id;
  final String title;
  final String subtitle;
  final String category;
  final int rewardXp;
  bool isCompleted;

  DailyChallenge({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.category,
    required this.rewardXp,
    this.isCompleted = false,
  });
}

/// Daily missions and the consistency streak.
///
/// Completion is stored per calendar day, so it survives a restart and the
/// streak is derived from the days the user actually completed a mission. Both
/// used to be false: completion lived only in memory, and `streakDays` returned
/// a hardcoded 0 that was rendered as a real streak everywhere.
class ChallengeService extends ChangeNotifier {
  static final ChallengeService _instance = ChallengeService._internal();
  static ChallengeService get instance => _instance;

  ChallengeService._internal() {
    _initDefaultChallenges();
    unawaited(_load());
  }

  static const String _prefsKey = 'sm_daily_missions_v1';
  static const int _maxRetainedDays = 366;

  /// day key (`yyyy-MM-dd`) -> ids of the missions completed that day.
  final Map<String, Set<String>> _completionsByDay = {};

  bool _loaded = false;
  String? _loadedDayKey;

  /// True once the user toggles a mission before the lazy load finishes, so the
  /// load cannot clobber the just-recorded completion with the stored set.
  bool _dirtyToday = false;

  /// Completes once persisted completion state has been read. Exposed so a
  /// caller (or a test) can await a known state instead of racing the lazy load.
  Future<void> get ready async {
    if (_loaded) return;
    await _load();
  }

  final List<DailyChallenge> _challenges = [];
  List<DailyChallenge> get challenges => List.unmodifiable(_challenges);

  int get completedCount => _challenges.where((c) => c.isCompleted).length;
  int get totalCount => _challenges.length;
  double get progressRatio =>
      totalCount == 0 ? 0.0 : completedCount / totalCount;
  String get progressText => '$completedCount/$totalCount';

  /// Consecutive days ending today (or yesterday, while today is still open)
  /// on which at least one mission was completed.
  int get streakDays {
    var day = _today();
    if ((_completionsByDay[_dayKey(day)] ?? const {}).isEmpty) {
      // The streak is not broken until the current day ends without activity.
      day = day.subtract(const Duration(days: 1));
    }
    var streak = 0;
    while ((_completionsByDay[_dayKey(day)] ?? const {}).isNotEmpty) {
      streak++;
      day = day.subtract(const Duration(days: 1));
    }
    return streak;
  }

  Future<void> _load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          for (final entry in decoded.entries) {
            final ids = entry.value;
            if (ids is List) {
              final stored = ids.map((e) => e.toString()).toSet();
              // A toggle made while the load was in flight must survive: union
              // the persisted set for today with what is already in memory.
              if (_dirtyToday && entry.key == _dayKey(_today())) {
                stored.addAll(_completionsByDay[entry.key] ?? const {});
              }
              _completionsByDay[entry.key] = stored;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('ChallengeService: failed to load completion history: $e');
    } finally {
      _loaded = true;
      _pruneOldDays();
      _applyTodayToChallenges();
      notifyListeners();
    }
  }

  /// Resets the `isCompleted` flags to today's stored set. Called after load and
  /// whenever the calendar day changes while the app is open.
  void _applyTodayToChallenges() {
    final todayKey = _dayKey(_today());
    _loadedDayKey = todayKey;
    final doneToday = _completionsByDay[todayKey] ?? const <String>{};
    for (final challenge in _challenges) {
      challenge.isCompleted = doneToday.contains(challenge.id);
    }
  }

  void _syncIfDayChanged() {
    final todayKey = _dayKey(_today());
    if (_loadedDayKey != todayKey) {
      _pruneOldDays();
      _applyTodayToChallenges();
    }
  }

  void _initDefaultChallenges() {
    _challenges.clear();
    _challenges.addAll([
      DailyChallenge(
        id: 'facial_routine',
        title: 'Morning Mewing & Facial Routine',
        subtitle: 'Hold jawline engagement for 5 minutes',
        category: 'Looksmaxing',
        rewardXp: 30,
        isCompleted: false,
      ),
      DailyChallenge(
        id: 'water_intake',
        title: 'Hydration Target (2.5L+)',
        subtitle: 'Log at least 2,500 ml of fluids today',
        category: 'Nutrition',
        rewardXp: 20,
        isCompleted: false,
      ),
      DailyChallenge(
        id: 'daily_weighin',
        title: 'Daily Weigh-in',
        subtitle: 'Log your morning weight in the Diary',
        category: 'Progress',
        rewardXp: 25,
        isCompleted: false,
      ),
    ]);
  }

  void toggleChallenge(String id) {
    _syncIfDayChanged();
    final index = _challenges.indexWhere((c) => c.id == id);
    if (index == -1) return;
    HapticFeedbackService.instance.lightImpact();
    _dirtyToday = true;
    final nowDone = !_challenges[index].isCompleted;
    _challenges[index].isCompleted = nowDone;
    final todayKey = _dayKey(_today());
    final set = _completionsByDay.putIfAbsent(todayKey, () => <String>{});
    if (nowDone) {
      set.add(id);
    } else {
      set.remove(id);
    }
    if (set.isEmpty) {
      _completionsByDay.remove(todayKey);
    }
    notifyListeners();
    unawaited(_persist());
  }

  void resetChallenges() {
    _syncIfDayChanged();
    _completionsByDay.remove(_dayKey(_today()));
    _initDefaultChallenges();
    _applyTodayToChallenges();
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = <String, List<String>>{
        for (final entry in _completionsByDay.entries)
          entry.key: entry.value.toList(),
      };
      await prefs.setString(_prefsKey, jsonEncode(encoded));
    } catch (e) {
      debugPrint('ChallengeService: failed to persist completion history: $e');
    }
  }

  void _pruneOldDays() {
    if (_completionsByDay.length <= _maxRetainedDays) return;
    final cutoff = _today().subtract(const Duration(days: _maxRetainedDays));
    _completionsByDay.removeWhere(
      (key, _) => DateTime.tryParse(key)?.isBefore(cutoff) ?? false,
    );
  }

  DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  String _dayKey(DateTime day) {
    final y = day.year.toString().padLeft(4, '0');
    final m = day.month.toString().padLeft(2, '0');
    final d = day.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Overrides the stored history for tests. Not for production use.
  @visibleForTesting
  void resetForTesting([Map<String, Set<String>>? completionsByDay]) {
    _completionsByDay.clear();
    if (completionsByDay != null) {
      for (final entry in completionsByDay.entries) {
        _completionsByDay[entry.key] = Set.from(entry.value);
      }
    }
    _loaded = true;
    _initDefaultChallenges();
    _applyTodayToChallenges();
    notifyListeners();
  }
}
