import 'package:flutter_test/flutter_test.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/services/subscription_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SubscriptionService Entitlement & Lifecycle Tests', () {
    test('H1 & H2: callback metadata is recorded, but no entitlement is granted without server confirmation', () async {
      SharedPreferences.setMockInitialValues({});
      final service = SubscriptionService.instance;
      service.debugVerificationRetryDelay = Duration.zero;
      service.debugConfirmOverride = null;
      service.debugBackendConfiguredOverride = null;
      await service.init(force: true);
      final response = PaymentSuccessResponse(
        'pay_test_123',
        'sub_rzp_active_456',
        'sig_test_789',
        null,
      );

      await service.handlePaymentSuccess(response);

      // The SDK callback alone is not an entitlement, in any build. Without a
      // server confirmation the service must stay inactive: it may not mint a
      // 30-day period locally, even when no backend is configured.
      expect(service.isProActive, isFalse);
      expect(service.status, isNot(SubscriptionStatus.active));
      expect(service.lastError, isNotNull);

      // The callback metadata is still recorded so a later server sync can
      // reconcile the payment.
      expect(service.lastPaymentId, 'pay_test_123');
      expect(service.subscriptionId, 'sub_rzp_active_456');
    });

    test('Expired trialing state is correctly identified as inactive', () async {
      final pastDate = DateTime.now().subtract(const Duration(days: 5));
      SharedPreferences.setMockInitialValues({
        'sm_sub_status': 'trialing',
        'sm_sub_trial_start': pastDate.subtract(const Duration(days: 3)).millisecondsSinceEpoch,
        'sm_sub_trial_end': pastDate.millisecondsSinceEpoch,
        'sm_sub_period_end': pastDate.millisecondsSinceEpoch,
      });

      final service = SubscriptionService.instance;
      await service.init(force: true);

      expect(service.status, anyOf(SubscriptionStatus.trialing, SubscriptionStatus.expired));
      expect(service.isPeriodExpired, isTrue);
      expect(service.isProActive, isFalse);
      expect(service.isTrialing, isFalse);
    });
  });
}
