// test/services/subscription_entitlement_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/services/subscription_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = SubscriptionService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service.resetForTesting();
  });

  tearDown(() {
    service.resetForTesting();
  });

  PaymentSuccessResponse success({String? orderId}) => PaymentSuccessResponse(
        'pay_test_1',
        orderId,
        'sig',
        const {},
      );

  group('handlePaymentSuccess', () {
    test('grants Pro only when the server confirms the entitlement',
        () async {
      service.debugBackendConfiguredOverride = () => true;
      service.debugVerificationRetryDelay = Duration.zero;
      service.debugConfirmOverride = () async => SubscriptionStatus.active;

      await service.handlePaymentSuccess(success(orderId: 'sub_abc123'));

      expect(service.isProActive, isTrue);
      expect(service.status, SubscriptionStatus.active);
      expect(service.lastError, isNull);
    });

    test('does not grant Pro on an unconfirmed payment', () async {
      service.debugBackendConfiguredOverride = () => true;
      service.debugVerificationRetryDelay = Duration.zero;
      // The webhook has not landed yet.
      service.debugConfirmOverride = () async => null;

      await service.handlePaymentSuccess(success(orderId: 'sub_abc123'));

      expect(service.isProActive, isFalse);
      expect(service.status, isNot(SubscriptionStatus.active));
      expect(service.lastError, isNotNull);

      // The unconfirmed callback must not have been written as an active
      // subscription.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('sm_sub_status'), isNot('active'));
    });

    test('never grants Pro from the callback, even when no backend is configured',
        () async {
      // A release built without BACKEND_BASE_URL has the same unverified SDK
      // callback as a debug build; neither may mint an entitlement locally.
      service.debugBackendConfiguredOverride = () => false;

      await service.handlePaymentSuccess(success());

      expect(service.isProActive, isFalse);
      expect(service.status, isNot(SubscriptionStatus.active));
      expect(service.lastError, isNotNull);

      // And the unverified callback must not have been persisted as Pro.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('sm_sub_status'), isNot('active'));
    });
  });

  group('handlePaymentFailure', () {
    test('a failed retry does not revoke a live subscription', () async {
      service.debugBackendConfiguredOverride = () => true;
      service.debugVerificationRetryDelay = Duration.zero;
      service.debugConfirmOverride = () async => SubscriptionStatus.active;
      await service.handlePaymentSuccess(success(orderId: 'sub_live'));

      expect(service.isProActive, isTrue);

      service.handlePaymentFailure(
        PaymentFailureResponse(Razorpay.NETWORK_ERROR, 'authorization failed', null),
      );

      expect(service.isProActive, isTrue);
      expect(service.status, SubscriptionStatus.active);
    });

    test('a failure with no live subscription is persisted', () async {
      service.handlePaymentFailure(
        PaymentFailureResponse(Razorpay.NETWORK_ERROR, 'authorization failed', null),
      );

      expect(service.status, SubscriptionStatus.failedPayment);
      expect(service.lastError, isNotNull);

      await Future<void>.delayed(Duration.zero);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('sm_sub_status'), 'failedPayment');
    });

    test('a cancelled checkout leaves the state untouched', () {
      service.handlePaymentFailure(
        PaymentFailureResponse(Razorpay.PAYMENT_CANCELLED, 'cancelled', null),
      );

      expect(service.status, SubscriptionStatus.none);
      expect(service.lastError, isNull);
    });
  });
}
