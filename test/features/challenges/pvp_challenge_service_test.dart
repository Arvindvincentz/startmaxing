import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/features/challenges/data/pvp_challenge_service.dart';

/// Regression tests for the conversion of diamond-wager duels into plain
/// friend challenges: no stake, no pot, no currency anywhere in the model.
void main() {
  final service = PvPChallengeService.instance;

  PvPChallenge createTestChallenge({int durationDays = 7}) {
    return service.createChallenge(
      title: 'Test Hydration Challenge',
      category: 'Hydration',
      description: 'Drink 3.5L of water daily without skipping.',
      durationDays: durationDays,
    );
  }

  group('PvPChallengeService friend challenges', () {
    test('createChallenge starts a pending invite with no stake', () {
      final challenge = createTestChallenge(durationDays: 14);

      expect(challenge.status, ChallengeStatus.pendingInvite);
      expect(challenge.totalDays, 14);
      expect(challenge.daysRemaining, 14);
      expect(challenge.myProgress, 0.0);
      expect(challenge.opponentProgress, 0.0);
      expect(service.pendingInvites.map((c) => c.id), contains(challenge.id));

      service.cancelChallenge(challenge.id);
      expect(
        service.pendingInvites.map((c) => c.id),
        isNot(contains(challenge.id)),
      );
    });

    test('shareLink carries the invite code and no stake parameter', () {
      final challenge = createTestChallenge();

      expect(challenge.shareLink, contains('id=${challenge.inviteCode}'));
      expect(challenge.shareLink, isNot(contains('stake')));

      service.cancelChallenge(challenge.id);
    });

    test('accepting an invite promotes the challenge to active', () {
      final challenge = createTestChallenge();

      service.simulateFriendJoined(challenge.id, 'Jordan Miller');

      final active =
          service.activeChallenges.firstWhere((c) => c.id == challenge.id);
      expect(active.opponentName, 'Jordan Miller');
      expect(active.status, ChallengeStatus.active);
      expect(
        service.pendingInvites.map((c) => c.id),
        isNot(contains(challenge.id)),
      );

      service.cancelChallenge(challenge.id);
      expect(
        service.activeChallenges.map((c) => c.id),
        isNot(contains(challenge.id)),
      );
    });

    test('goals default to consistency scoring, face sprints opt into rating', () {
      final goal = createTestChallenge();
      expect(goal.metric, ChallengeMetric.consistency);

      final face = service.createChallenge(
        title: '7-Day Face Rating Sprint',
        category: 'Face Scan',
        description: 'Improve your face-scan rating between scans.',
        durationDays: 7,
        metric: ChallengeMetric.faceRating,
      );
      expect(face.metric, ChallengeMetric.faceRating);

      // Accepting the invite must not drop the scoring metric.
      service.simulateFriendJoined(face.id, 'Jordan Miller');
      expect(
        service.activeChallenges.firstWhere((c) => c.id == face.id).metric,
        ChallengeMetric.faceRating,
      );

      service.cancelChallenge(goal.id);
      service.cancelChallenge(face.id);
    });

    test('cancelling removes the challenge without refund bookkeeping', () {
      final challenge = createTestChallenge();
      final before = service.challenges.length;

      service.cancelChallenge(challenge.id);

      expect(service.challenges.length, before - 1);
      expect(
        service.challenges.map((c) => c.id),
        isNot(contains(challenge.id)),
      );
    });
  });
}
