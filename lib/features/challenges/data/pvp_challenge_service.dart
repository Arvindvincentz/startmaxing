import 'package:flutter/foundation.dart';

enum ChallengeStatus {
  active,
  pendingInvite,
  completed,
}

/// How a challenge measures progress.
enum ChallengeMetric {
  /// Both sides log the same daily habit: mewing, steps, hydration or calories.
  consistency,

  /// Progress tracks the change in face-scan rating across the challenge window.
  faceRating,
}

/// A 1v1 challenge between the user and a friend.
///
/// Challenges are purely social: there is no entry fee, stake or pot. Both
/// sides simply log the same goal and whoever stays most consistent wins.
class PvPChallenge {
  final String id;
  final String title;
  final String category;
  final String description;
  final String opponentName;
  final String? opponentAvatar;
  final int totalDays;
  final int daysRemaining;
  final double myProgress;
  final double opponentProgress;
  final ChallengeStatus status;

  /// How this challenge is scored. See [ChallengeMetric].
  final ChallengeMetric metric;
  final String inviteCode;
  final DateTime createdAt;

  const PvPChallenge({
    required this.id,
    required this.title,
    required this.category,
    required this.description,
    required this.opponentName,
    this.opponentAvatar,
    required this.totalDays,
    required this.daysRemaining,
    required this.myProgress,
    required this.opponentProgress,
    required this.status,
    this.metric = ChallengeMetric.consistency,
    required this.inviteCode,
    required this.createdAt,
  });

  PvPChallenge copyWith({
    String? opponentName,
    String? opponentAvatar,
    ChallengeStatus? status,
    double? myProgress,
    double? opponentProgress,
    int? daysRemaining,
  }) {
    return PvPChallenge(
      id: id,
      title: title,
      category: category,
      description: description,
      opponentName: opponentName ?? this.opponentName,
      opponentAvatar: opponentAvatar ?? this.opponentAvatar,
      totalDays: totalDays,
      daysRemaining: daysRemaining ?? this.daysRemaining,
      myProgress: myProgress ?? this.myProgress,
      opponentProgress: opponentProgress ?? this.opponentProgress,
      status: status ?? this.status,
      metric: metric,
      inviteCode: inviteCode,
      createdAt: createdAt,
    );
  }

  String get shareLink => 'https://startmaxing.app/challenge?id=$inviteCode';
}

/// Singleton managing 1v1 friend challenges.
///
/// State is in-memory only: challenges do not survive an app restart.
class PvPChallengeService extends ChangeNotifier {
  static final PvPChallengeService instance = PvPChallengeService._internal();

  PvPChallengeService._internal();

  final List<PvPChallenge> _challenges = [];
  List<PvPChallenge> get challenges => List.unmodifiable(_challenges);

  List<PvPChallenge> get activeChallenges =>
      _challenges.where((c) => c.status == ChallengeStatus.active).toList();

  List<PvPChallenge> get pendingInvites =>
      _challenges.where((c) => c.status == ChallengeStatus.pendingInvite).toList();

  PvPChallenge createChallenge({
    required String title,
    required String category,
    required String description,
    required int durationDays,
    ChallengeMetric metric = ChallengeMetric.consistency,
  }) {
    final now = DateTime.now();
    final code = 'duel_${now.millisecondsSinceEpoch.toRadixString(36)}';
    final newChallenge = PvPChallenge(
      id: 'duel_${now.millisecondsSinceEpoch}',
      title: title,
      category: category,
      description: description,
      opponentName: 'Waiting for friend...',
      totalDays: durationDays,
      daysRemaining: durationDays,
      myProgress: 0.0,
      opponentProgress: 0.0,
      status: ChallengeStatus.pendingInvite,
      metric: metric,
      inviteCode: code,
      createdAt: now,
    );

    _challenges.insert(0, newChallenge);
    notifyListeners();
    return newChallenge;
  }

  void cancelChallenge(String id) {
    final index = _challenges.indexWhere((c) => c.id == id);
    if (index != -1) {
      _challenges.removeAt(index);
      notifyListeners();
    }
  }

  void simulateFriendJoined(String id, String friendName) {
    final index = _challenges.indexWhere((c) => c.id == id);
    if (index != -1) {
      _challenges[index] = _challenges[index].copyWith(
        opponentName: friendName,
        status: ChallengeStatus.active,
      );
      notifyListeners();
    }
  }
}
