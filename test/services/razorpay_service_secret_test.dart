// test/services/razorpay_service_secret_test.dart

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:train_libre/services/razorpay_service.dart';

/// The Razorpay account secret must never live on the device. It used to be
/// persisted in shared preferences and used for on-device order creation,
/// subscription reads and a cancel fallback; those paths were removed because a
/// key secret authorizes the whole account.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('no key is built in', () {
    // `init()` opens the native plugin, which does not exist under `flutter
    // test`; the built-in key is a static default and can be checked directly.
    expect(RazorpayService.instance.currentKey, isEmpty);
  });

  test('cancellation has no on-device fallback without a backend', () async {
    final cancelled = await RazorpayService.instance.cancelSubscription('sub_test');
    expect(cancelled, isFalse);
  });
}
