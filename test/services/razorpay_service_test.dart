import 'package:flutter_test/flutter_test.dart';
import 'package:train_libre/services/razorpay_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('RazorpayService Lifecycle and Listeners', () {
    test('clearListeners nulls out callbacks and resets initialization', () {
      final service = RazorpayService.instance;
      service.onSuccess = (response) {};
      service.onFailure = (response) {};
      service.onExternalWallet = (response) {};

      expect(service.onSuccess, isNotNull);
      expect(service.onFailure, isNotNull);
      expect(service.onExternalWallet, isNotNull);

      service.clearListeners();

      expect(service.onSuccess, isNull);
      expect(service.onFailure, isNull);
      expect(service.onExternalWallet, isNull);
    });

    test('dispose calls clearListeners', () {
      final service = RazorpayService.instance;
      service.onSuccess = (response) {};

      service.dispose();

      expect(service.onSuccess, isNull);
    });
  });
}
