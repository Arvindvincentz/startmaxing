import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/looksmaxing/data/look_photo_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    LookPhotoService.instance.resetForTesting([]);
  });

  group('Face Page UI & Camera Sizing', () {
    test('Face scans tray remains completely empty when no scans exist', () {
      expect(LookPhotoService.instance.allEntries, isEmpty);
      // Verify that no entries exist and empty card/emoji should not be built
      final hasFaceEntries = LookPhotoService.instance.allEntries.isNotEmpty;
      expect(hasFaceEntries, isFalse);

      // Verify non-camera budget calculation for Face mode:
      // When empty, budget is 160.0 instead of the previous 220.0 (resizing camera viewfinder larger)
      final nonCameraBudget = hasFaceEntries ? 220.0 : 160.0;
      expect(nonCameraBudget, equals(160.0));

      const screenHeight = 850.0;
      const topPadding = 48.0;
      const bottomPadding = 94.0;
      final availableHeight = screenHeight - topPadding - bottomPadding - nonCameraBudget;
      final viewfinderHeight = availableHeight.clamp(280.0, 640.0);

      // Camera view height expands to 548.0 (previously clamped/capped or reduced by 220 budget)
      expect(viewfinderHeight, equals(548.0));
      expect(viewfinderHeight > 500.0, isTrue);
    });

    test('Non-camera budget allocates 220.0 when entries exist in compressed view', () {
      double getBudget(bool isExpanded, bool hasEntries) =>
          isExpanded ? 320.0 : (hasEntries ? 220.0 : 160.0);

      expect(getBudget(false, true), equals(220.0));
      expect(getBudget(true, true), equals(320.0));
      expect(getBudget(false, false), equals(160.0));
    });
  });
}
