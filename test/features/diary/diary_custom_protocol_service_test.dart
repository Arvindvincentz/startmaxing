import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/features/diary/data/sources/diary_custom_protocol_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('DiaryCustomProtocolService', () {
    test('initializes with default protocols and allows adding custom ones', () async {
      final service = DiaryCustomProtocolService.instance;
      await service.init();

      expect(service.protocols.isNotEmpty, isTrue);

      final initialCount = service.protocols.length;
      await service.addProtocol(
        title: 'Cold Gua Sha Drainage',
        tag: 'Lymphatic',
        frequency: 'Daily • Evening',
      );

      expect(service.protocols.length, initialCount + 1);
      final added = service.protocols.firstWhere(
        (p) => p.title == 'Cold Gua Sha Drainage',
      );
      expect(added.tag, 'Lymphatic');
      expect(added.frequency, 'Daily • Evening');
      expect(added.isCompleted, isFalse);

      // Toggle completion
      await service.toggleCompletion(added.id);
      final toggled = service.protocols.firstWhere(
        (p) => p.id == added.id,
      );
      expect(toggled.isCompleted, isTrue);

      // Delete protocol
      await service.deleteProtocol(added.id);
      expect(
        service.protocols.any((p) => p.id == added.id),
        isFalse,
      );
    });
  });
}
