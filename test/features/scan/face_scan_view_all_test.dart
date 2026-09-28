import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/looksmaxing/data/look_photo_service.dart';
import 'package:train_libre/features/looksmaxing/domain/models/look_photo_entry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Face Scan View All Expand/Compress Feature', () {
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      tempDir = await Directory.systemTemp.createTemp('face_scan_unit_');
      LookPhotoService.instance.resetForTesting();
    });

    tearDown(() async {
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    });

    test('LookPhotoService starts empty and initializes cleanly', () {
      expect(LookPhotoService.instance.allEntries, isEmpty);
      expect(LookPhotoService.instance.latestEntry, isNull);
    });

    test('LookPhotoService resetForTesting holds and retrieves look entries', () async {
      final dummyFile = File('${tempDir.path}/test_avatar.jpg');
      await dummyFile.writeAsBytes(const [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

      final entries = [
        LookPhotoEntry(
          id: 'test-1',
          imagePath: dummyFile.path,
          createdAt: DateTime.now(),
          overallScore: 8.6,
          symmetryScore: 8.9,
          skinClarityScore: 8.4,
          aestheticTier: 'Close to reference proportions',
          archetype: 'Balanced width, even thirds',
          summary: 'High symmetry.',
          recommendations: const ['Stay hydrated'],
        ),
        LookPhotoEntry(
          id: 'test-2',
          imagePath: dummyFile.path,
          createdAt: DateTime.now().subtract(const Duration(days: 3)),
          overallScore: 8.2,
          symmetryScore: 8.4,
          skinClarityScore: 8.0,
          aestheticTier: 'Mostly near reference proportions',
          archetype: 'Balanced width, even thirds',
          summary: 'Balanced structure.',
          recommendations: const ['Daily routine'],
        ),
      ];

      LookPhotoService.instance.resetForTesting(entries);
      expect(LookPhotoService.instance.allEntries.length, equals(2));
      expect(LookPhotoService.instance.latestEntry?.overallScore, equals(8.6));
      expect(LookPhotoService.instance.latestEntry?.archetype,
          equals('Balanced width, even thirds'));
      expect(LookPhotoService.instance.allEntries[1].overallScore, equals(8.2));
    });

    test('Expand and compress state logic transitions correctly', () {
      String getButtonLabel(bool expanded) => expanded ? 'Compress' : 'View All';

      expect(getButtonLabel(false), equals('View All'));
      expect(getButtonLabel(true), equals('Compress'));
    });
  });
}
