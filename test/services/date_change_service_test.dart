import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/services/system/date_change_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DateChangeService', () {
    test('initializes and triggers listeners on onDateChanged method call', () async {
      final service = DateChangeService.instance;
      int notifications = 0;

      void listener() {
        notifications++;
      }

      service.addListener(listener);

      // Simulate native system broadcast incoming via MethodChannel
      final message = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onDateChanged', {'action': 'android.intent.action.DATE_CHANGED'}),
      );

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            DateChangeService.channelName,
            message,
            (ByteData? reply) {},
          );

      expect(notifications, greaterThanOrEqualTo(1));

      service.removeListener(listener);
    });

    test('cleanly unregisters listeners without leaking', () {
      final service = DateChangeService.instance;
      int count = 0;
      void listener() => count++;

      service.addListener(listener);
      service.removeListener(listener);

      service.checkDateRollover();
      expect(count, 0);
    });
  });
}
