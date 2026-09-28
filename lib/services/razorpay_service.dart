import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/backend_config.dart';

/// Raised when a subscription action could not be completed.
///
/// [message] is written for the user, and the paywall shows it verbatim. It
/// lives here rather than beside [SubscriptionService] so neither service has
/// to import the other.
class SubscriptionUnavailableException implements Exception {
  final String message;
  const SubscriptionUnavailableException(this.message);

  @override
  String toString() => message;
}

/// Service managing Razorpay checkout lifecycle and payment events.
class RazorpayService {
  static final RazorpayService instance = RazorpayService._();
  RazorpayService._();

  Razorpay? _razorpay;
  bool _initialized = false;

  /// No built-in key id.
  ///
  /// This used to hold a hardcoded test key, which meant checkout opened under
  /// an account that did not own the subscription the backend had just created
  /// — so the mandate could never be authorized. The key now comes from the
  /// subscription backend response (see [openSubscriptionCheckout]).
  static const String fallbackKey = '';
  static const String _prefKey = 'custom_razorpay_key';

  String _currentKey = fallbackKey;
  String get currentKey => _currentKey;

  // No client secret is stored or used anywhere in this service. A Razorpay key
  // secret authorizes order creation and subscription reads/cancels for the
  // whole account, so it stays on the subscription backend — the only place
  // that needs it. The old code persisted one in shared preferences and used it
  // for on-device Basic-auth calls (`setKey`, `openCheckout`,
  // `fetchSubscription`, and a direct-cancel fallback); those paths are gone.

  Function(PaymentSuccessResponse)? onSuccess;
  Function(PaymentFailureResponse)? onFailure;
  Function(ExternalWalletResponse)? onExternalWallet;

  /// Initialize Razorpay event listeners
  Future<void> init({
    Function(PaymentSuccessResponse)? onSuccess,
    Function(PaymentFailureResponse)? onFailure,
    Function(ExternalWalletResponse)? onExternalWallet,
  }) async {
    if (onSuccess != null) this.onSuccess = onSuccess;
    if (onFailure != null) this.onFailure = onFailure;
    if (onExternalWallet != null) this.onExternalWallet = onExternalWallet;

    if (_initialized && _razorpay != null) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedKey = prefs.getString(_prefKey);
      if (savedKey != null && savedKey.isNotEmpty && savedKey != 'rzp_test_YOUR_KEY_HERE') {
        _currentKey = savedKey;
      } else {
        _currentKey = fallbackKey;
      }

    } catch (_) {}

    _razorpay = Razorpay();
    _razorpay!.on(Razorpay.EVENT_PAYMENT_SUCCESS, _handlePaymentSuccess);
    _razorpay!.on(Razorpay.EVENT_PAYMENT_ERROR, _handlePaymentError);
    _razorpay!.on(Razorpay.EVENT_EXTERNAL_WALLET, _handleExternalWallet);
    _initialized = true;
  }

  void _handlePaymentSuccess(PaymentSuccessResponse response) {
    debugPrint('Razorpay: Payment SUCCESS - ${response.paymentId}');
    onSuccess?.call(response);
  }

  void _handlePaymentError(PaymentFailureResponse response) {
    debugPrint('Razorpay: Payment ERROR [${response.code}] - ${response.message}');
    onFailure?.call(response);
  }

  void _handleExternalWallet(ExternalWalletResponse response) {
    debugPrint('Razorpay: EXTERNAL WALLET - ${response.walletName}');
    onExternalWallet?.call(response);
  }

  static bool _hasText(String? value) {
    return value != null && value.trim().isNotEmpty;
  }

  static const String _prefUserId = 'sm_device_user_id';
  static const String _secureDeviceTokenKey = 'sm_device_token';

  /// The device token is a credential, so it lives in the keychain rather than
  /// in shared preferences next to the rest of the app state. Same device-only
  /// accessibility as the BYOK keys: it must not travel into an iCloud backup.
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  );

  String? _cachedDeviceToken;

  /// Get or create a persistent unique user ID for subscription and trial tracking
  Future<String> getOrCreateUserId() async {
    final prefs = await SharedPreferences.getInstance();
    var userId = prefs.getString(_prefUserId);
    if (userId == null || userId.isEmpty) {
      final randSuffix = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
      userId = 'usr_$randSuffix';
      await prefs.setString(_prefUserId, userId);
    }
    return userId;
  }

  /// Returns this install's device token, creating it on first use.
  ///
  /// The backend binds a token to a user id on first claim and requires it on
  /// every later call, so possession of a guessable user id is no longer enough
  /// to read or change someone's subscription.
  ///
  /// Falls back to an in-memory token when secure storage is unavailable (tests,
  /// a locked keychain): a session-scoped token still costs nothing, whereas
  /// throwing here would break the paywall on a device whose keychain is
  /// momentarily inaccessible.
  Future<String> getOrCreateDeviceToken() async {
    final cached = _cachedDeviceToken;
    if (cached != null) return cached;

    try {
      final existing = await _secureStorage.read(key: _secureDeviceTokenKey);
      if (existing != null && existing.isNotEmpty) {
        _cachedDeviceToken = existing;
        return existing;
      }
    } catch (e) {
      debugPrint('RazorpayService: could not read the device token: $e');
    }

    final token = _generateDeviceToken();
    try {
      await _secureStorage.write(key: _secureDeviceTokenKey, value: token);
    } catch (e) {
      debugPrint('RazorpayService: could not persist the device token: $e');
    }
    _cachedDeviceToken = token;
    return token;
  }

  static String _generateDeviceToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Creates a recurring subscription with a free trial period on the backend.
  ///
  /// The server owns the provider credentials, which is the only correct place
  /// for them: this method used to fall back to calling Razorpay directly from
  /// the device, and then — when even that was unavailable — to returning a
  /// locally-invented `sub_sm_trial_…` id that the app treated as a real
  /// subscription. There are now exactly two outcomes: a real subscription from
  /// the server, or a [SubscriptionUnavailableException] the paywall can show.
  Future<Map<String, dynamic>?> createSubscriptionWithTrial({
    int trialDays = 3,
    double monthlyAmount = 499.0,
    String planTitle = 'Startmaxing Pro',
    String? customerEmail,
    String? customerContact,
  }) async {
    try {
      final stableUserId = await getOrCreateUserId();

      if (!BackendConfig.isConfigured) {
        throw const SubscriptionUnavailableException(
          'Subscriptions are not available in this build. Please update the app.',
        );
      }

      final backendUri = BackendConfig.resolve('/api/subscription/create');
      if (backendUri == null) {
        throw const SubscriptionUnavailableException(
          'Subscriptions are not available in this build. Please update the app.',
        );
      }

      final deviceToken = await getOrCreateDeviceToken();

      http.Response backendRes;
      try {
        backendRes = await http
            .post(
              backendUri,
              headers: {
                'Content-Type': 'application/json',
                'x-device-token': deviceToken,
              },
              body: jsonEncode({
                'userId': stableUserId,
                'planTitle': planTitle,
                'customerEmail': customerEmail,
                'customerContact': customerContact,
              }),
            )
            .timeout(BackendConfig.requestTimeout);
      } on TimeoutException {
        throw const SubscriptionUnavailableException(
          'The subscription service did not respond. Please check your connection and try again.',
        );
      } catch (e) {
        debugPrint('RazorpayService: subscription backend unreachable: $e');
        throw const SubscriptionUnavailableException(
          'Could not reach the subscription service. Please check your connection and try again.',
        );
      }

      Map<String, dynamic> data;
      try {
        data = jsonDecode(backendRes.body) as Map<String, dynamic>;
      } catch (e) {
        debugPrint('RazorpayService: unreadable backend response: $e');
        throw const SubscriptionUnavailableException(
          'The subscription service returned an unreadable response. Please try again later.',
        );
      }

      if (backendRes.statusCode == 200 || backendRes.statusCode == 201) {
        debugPrint(
            'RazorpayService: backend created subscription -> ${data['id']}');
        return data;
      }

      if (backendRes.statusCode == 409) {
        // The server already holds a live record for this device or email.
        // Returning it lets the caller adopt that status instead of buying a
        // second subscription — which is what the old code did, because it
        // treated every 409 as a success and then minted a local trial.
        debugPrint(
            'RazorpayService: backend reports an existing subscription -> ${data['status']}');
        return data;
      }

      debugPrint(
          'RazorpayService: backend returned ${backendRes.statusCode}: ${backendRes.body}');
      final serverMessage = data['error'] as String?;
      if (serverMessage == 'unauthorized' || serverMessage == 'forbidden') {
        throw const SubscriptionUnavailableException(
          'This device is not authorized to manage that subscription. Please reinstall or contact support.',
        );
      }
      throw SubscriptionUnavailableException(
        serverMessage ??
            'The subscription service could not start a trial (${backendRes.statusCode}).',
      );
    } on SubscriptionUnavailableException {
      rethrow;
    } catch (e) {
      debugPrint('RazorpayService: Exception creating subscription: $e');
      throw SubscriptionUnavailableException(
        'Could not start the free trial: $e',
      );
    }
  }

  /// Launches Razorpay Checkout to authorize a recurring subscription.
  ///
  /// Only `subscription_id` is sent. The old options also carried `amount`,
  /// which is wrong for a subscription: the amount comes from the plan on the
  /// provider's side, and sending both is a documented way to have checkout
  /// open and then fail.
  Future<void> openSubscriptionCheckout({
    required String subscriptionId,
    required String planName,
    String? userName,
    String? userEmail,
    String? userContact,
    String? keyOverride,
  }) async {
    // The key that owns the subscription. A build with a locally saved key
    // still works, but the backend's own key always wins for a subscription it
    // created.
    final resolvedKey = (keyOverride != null && keyOverride.trim().isNotEmpty)
        ? keyOverride.trim()
        : _currentKey;
    final options = <String, dynamic>{
      'key': resolvedKey,
      'subscription_id': subscriptionId,
      'name': 'Startmaxing',
      'description': planName,
      'currency': 'INR',
      // Only real details. Placeholder values used to be sent as the buyer's
      // own contact and email.
      if (_hasText(userContact) || _hasText(userEmail) || _hasText(userName))
        'prefill': {
          if (_hasText(userContact)) 'contact': userContact,
          if (_hasText(userEmail)) 'email': userEmail,
          if (_hasText(userName)) 'name': userName,
        },
      'theme': {
        'color': '#00D2FF',
      },
      'modal': {
        'confirm_close': true,
      },
      'retry': {
        'enabled': true,
        'max_count': 1,
      },
    };

    if (!_initialized || _razorpay == null) {
      await init();
    }

    try {
      _razorpay?.open(options);
    } catch (e) {
      debugPrint('RazorpayService: failed to open subscription checkout: $e');
    }
  }

  /// Cancels a subscription at the end of the current cycle.
  ///
  /// Routed through the backend, which holds the provider credentials. There is
  /// no on-device fallback: cancelling needs the account secret, which is never
  /// stored on the device.
  ///
  /// Returns true only when the provider confirmed it. The caller must not
  /// change any local state otherwise.
  Future<bool> cancelSubscription(String subscriptionId) async {
    if (subscriptionId.isEmpty) {
      debugPrint('RazorpayService: cancelSubscription called without an id');
      return false;
    }

    final backendUri = BackendConfig.resolve('/api/subscription/cancel');
    if (backendUri != null) {
      try {
        final userId = await getOrCreateUserId();
        final deviceToken = await getOrCreateDeviceToken();
        final res = await http
            .post(
              backendUri,
              headers: {
                'Content-Type': 'application/json',
                'x-device-token': deviceToken,
              },
              body: jsonEncode({
                'userId': userId,
                'subscriptionId': subscriptionId,
              }),
            )
            .timeout(BackendConfig.requestTimeout);

        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          if (data['success'] == true) return true;
          debugPrint('RazorpayService: backend refused the cancellation: ${res.body}');
          return false;
        }
        debugPrint(
            'RazorpayService: backend cancellation failed (${res.statusCode}): ${res.body}');
        return false;
      } catch (e) {
        debugPrint('RazorpayService: cancellation request failed: $e');
        return false;
      }
    }

    // No backend in this build means there is no authority that can cancel the
    // subscription, so the caller is told nothing happened. There is deliberately
    // no on-device fallback: cancelling needs the account secret, which is not
    // kept on the device.
    debugPrint(
        'RazorpayService: no backend configured; nothing can cancel this subscription.');
    return false;
  }

  /// Clear native event listeners and callback handlers
  void clearListeners() {
    try {
      _razorpay?.clear();
    } catch (e) {
      debugPrint('RazorpayService: Error clearing listeners: $e');
    }
    onSuccess = null;
    onFailure = null;
    onExternalWallet = null;
    _initialized = false;
  }

  void dispose() {
    clearListeners();
  }
}
