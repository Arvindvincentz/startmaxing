// test/features/challenges/challenge_service_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/challenges/data/challenge_service.dart';

String _key(DateTime day) {
  final y = day.year.toString().padLeft(4, '0');
  final m = day.month.toString().padLeft(2, '0');
  final d = day.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ChallengeService service;

  setUp(() {
    // Must be set before the singleton is first touched, so its lazy load reads
    // the mocked store rather than throwing a missing-plugin error.
    SharedPreferences.setMockInitialValues({});
    service = ChallengeService.instance;
  });

  group('streak derivation', () {
    test('counts consecutive completed days ending today', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));
      final twoDaysAgo = today.subtract(const Duration(days: 2));

      service.resetForTesting({
        _key(today): {'water_intake'},
        _key(yesterday): {'facial_routine'},
        _key(twoDaysAgo): {'daily_weighin'},
      });

      expect(service.streakDays, 3);
    });

    test('a gap breaks the streak', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final threeDaysAgo = today.subtract(const Duration(days: 3));

      service.resetForTesting({
        _key(today): {'water_intake'},
        _key(threeDaysAgo): {'water_intake'},
      });

      expect(service.streakDays, 1);
    });

    test('an untouched day keeps yesterday\'s streak alive', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final yesterday = today.subtract(const Duration(days: 1));

      service.resetForTesting({
        _key(yesterday): {'water_intake'},
      });

      expect(service.streakDays, 1);
    });

    test('no history means no streak', () {
      service.resetForTesting({});
      expect(service.streakDays, 0);
    });
  });

  group('daily completion', () {
    test('completedCount reflects the stored set', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      service.resetForTesting({
        _key(today): {'water_intake', 'daily_weighin'},
      });

      expect(service.completedCount, 2);
      expect(service.progressText, '2/${service.totalCount}');
    });

    test('toggling persists for the next launch', () async {
      service.resetForTesting({});
      expect(service.completedCount, 0);

      service.toggleChallenge('water_intake');
      expect(service.completedCount, 1);

      // The write is fire-and-forget; give it a turn to land.
      await Future<void>.delayed(Duration.zero);

      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('sm_daily_missions_v1');
      expect(raw, isNotNull);
      expect(raw, contains('water_intake'));
    });
  });
}
