import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:razorpay_flutter/razorpay_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/backend_config.dart';
import 'razorpay_service.dart';

/// Lifecycle status of the Startmaxing Pro subscription
enum SubscriptionStatus {
  none,
  trialing,
  active,
  cancelled,
  expired,
  failedPayment,
}


/// Service managing the Startmaxing Pro 3-day free trial and recurring ₹499/mo billing
class SubscriptionService extends ChangeNotifier {
  static final SubscriptionService instance = SubscriptionService._internal();
  factory SubscriptionService() => instance;
  SubscriptionService._internal();

  static const String planName = 'Startmaxing Pro';
  static const double monthlyPrice = 499.0;
  static const String currency = 'INR';
  static const int trialDays = 3;

  // Persistence keys
  static const String _prefStatus = 'sm_sub_status';
  static const String _prefTrialStart = 'sm_sub_trial_start';
  static const String _prefTrialEnd = 'sm_sub_trial_end';
  static const String _prefPeriodEnd = 'sm_sub_period_end';
  static const String _prefSubId = 'sm_sub_id';
  static const String _prefPaymentId = 'sm_sub_payment_id';

  SubscriptionStatus _status = SubscriptionStatus.none;
  SubscriptionStatus get status => _status;

  DateTime? _trialStartDate;
  DateTime? get trialStartDate => _trialStartDate;

  DateTime? _trialEndDate;
  DateTime? get trialEndDate => _trialEndDate;

  DateTime? _currentPeriodEnd;
  DateTime? get currentPeriodEnd => _currentPeriodEnd;

  String? _subscriptionId;
  String? get subscriptionId => _subscriptionId;

  String? _lastPaymentId;
  String? get lastPaymentId => _lastPaymentId;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  bool _initialized = false;

  /// Why the last subscription action failed, for the UI to show.
  ///
  /// The paywall used to have no way to report a failure because every failure
  /// path quietly produced a working local trial instead.
  String? _lastError;
  String? get lastError => _lastError;

  /// Test seams: let a test drive the server-verification branch without a real
  /// backend. Production leaves both null.
  @visibleForTesting
  Future<SubscriptionStatus?> Function()? debugConfirmOverride;
  @visibleForTesting
  bool Function()? debugBackendConfiguredOverride;
  @visibleForTesting
  Duration debugVerificationRetryDelay = const Duration(seconds: 2);

  bool get _isBackendConfigured =>
      debugBackendConfiguredOverride?.call() ?? BackendConfig.isConfigured;

  /// Returns the status the server confirms, or null when it does not (yet)
  /// confirm an entitlement. Never invents one.
  Future<SubscriptionStatus?> _confirmEntitlement() async {
    final override = debugConfirmOverride;
    if (override != null) return override();
    if (!_isBackendConfigured) return null;
    await _syncStatusWithProvider();
    return isProActive ? _status : null;
  }

  void clearError() {
    if (_lastError == null) return;
    _lastError = null;
    notifyListeners();
  }

  /// Returns the singleton to a pristine state. Tests only.
  @visibleForTesting
  void resetForTesting() {
    _status = SubscriptionStatus.none;
    _trialStartDate = null;
    _trialEndDate = null;
    _currentPeriodEnd = null;
    _subscriptionId = null;
    _lastPaymentId = null;
    _isLoading = false;
    _initialized = false;
    _lastError = null;
    debugConfirmOverride = null;
    debugBackendConfiguredOverride = null;
    debugVerificationRetryDelay = const Duration(seconds: 2);
  }

  /// Whether the user currently has access to Startmaxing Pro
  bool get isProActive {
    switch (_status) {
      case SubscriptionStatus.trialing:
        return !isPeriodExpired;
      case SubscriptionStatus.active:
        return !isPeriodExpired;
      case SubscriptionStatus.cancelled:
        return !isPeriodExpired;
      case SubscriptionStatus.none:
      case SubscriptionStatus.expired:
      case SubscriptionStatus.failedPayment:
        return false;
    }
  }

  /// Whether the user is specifically in the 3-day free trial
  bool get isTrialing =>
      _status == SubscriptionStatus.trialing && !isPeriodExpired;

  /// Effective end date of current access (trial or paid cycle)
  DateTime? get effectiveEndDate {
    if (_status == SubscriptionStatus.active) {
      return _currentPeriodEnd ?? _trialEndDate;
    }
    if (_status == SubscriptionStatus.trialing) {
      return _trialEndDate;
    }
    return _currentPeriodEnd ?? _trialEndDate;
  }

  /// Whether the current trial or cycle period has ended
  bool get isPeriodExpired {
    final end = effectiveEndDate;
    if (end == null) return false;
    return DateTime.now().isAfter(end);
  }

  /// Days remaining in the 3-day trial (e.g. 3, 2, 1)
  int get trialDaysRemaining {
    if (_trialEndDate == null) return 0;
    final remaining = _trialEndDate!.difference(DateTime.now()).inHours;
    if (remaining <= 0) return 0;
    return (remaining / 24).ceil();
  }

  /// Formatted date string for UI display
  String formatExpiryDate() {
    final end = effectiveEndDate;
    if (end == null) return '';
    return DateFormat('MMM d, yyyy').format(end);
  }

  /// Initialize and load persistent subscription state
  Future<void> init({bool force = false}) async {
    if (_initialized && !force) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedStatusStr = prefs.getString(_prefStatus);
      if (savedStatusStr != null) {
        _status = SubscriptionStatus.values.firstWhere(
          (e) => e.name == savedStatusStr,
          orElse: () => SubscriptionStatus.none,
        );
      }

      final trialStartMs = prefs.getInt(_prefTrialStart);
      if (trialStartMs != null) {
        _trialStartDate = DateTime.fromMillisecondsSinceEpoch(trialStartMs);
      }

      final trialEndMs = prefs.getInt(_prefTrialEnd);
      if (trialEndMs != null) {
        _trialEndDate = DateTime.fromMillisecondsSinceEpoch(trialEndMs);
      }

      final periodEndMs = prefs.getInt(_prefPeriodEnd);
      if (periodEndMs != null) {
        _currentPeriodEnd = DateTime.fromMillisecondsSinceEpoch(periodEndMs);
      }

      _subscriptionId = prefs.getString(_prefSubId);
      _lastPaymentId = prefs.getString(_prefPaymentId);

      // Verify expiration transition
      if (_status == SubscriptionStatus.trialing && isPeriodExpired) {
        await _syncStatusWithProvider();
      } else if (_status == SubscriptionStatus.cancelled && isPeriodExpired) {
        _status = SubscriptionStatus.expired;
        await _saveState();
      }
    } catch (e) {
      debugPrint('SubscriptionService.init error: $e');
    } finally {
      _initialized = true;
      notifyListeners();
    }
  }

  /// Sync live status from backend server and Razorpay Subscriptions API if available
  Future<void> _syncStatusWithProvider() async {
    // The server is the authority on whether a trial or a cycle is live. When
    // this build has no backend there is nothing to ask, and the local state is
    // all there is — which the caller must then treat as unverified.
    final statusUri = await _statusUri();
    if (statusUri == null) {
      return;
    }

    try {
      final res = await _authorizedGet(statusUri)
          .timeout(const Duration(seconds: 4));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final serverStatus = data['status'] as String?;
        if (serverStatus != null && serverStatus != 'none') {
          _status = SubscriptionStatus.values.firstWhere(
            (e) => e.name == serverStatus,
            orElse: () => _status,
          );
          if (data['currentPeriodEnd'] != null) {
            _currentPeriodEnd = DateTime.tryParse(data['currentPeriodEnd'] as String);
          }
          if (data['trialEndDate'] != null) {
            _trialEndDate = DateTime.tryParse(data['trialEndDate'] as String);
          }
          if (data['subscriptionId'] != null) {
            _subscriptionId = data['subscriptionId'] as String;
          }
          await _saveState();
          notifyListeners();
          return;
        }
      } else {
        debugPrint(
            'Subscription status lookup returned ${res.statusCode}; keeping local state.');
      }
    } catch (e) {
      // Reported rather than swallowed: this call is the only thing that can
      // correct a stale local record, and invisibly failing it is how a device
      // ends up believing it is subscribed (or not) forever.
      debugPrint('Subscription status lookup failed: $e');
    }

    // With the server unreachable there is no authority to consult, and reading
    // the subscription directly from the provider would need the account
    // secret, which is deliberately not stored on the device. The local record
    // is the only source, so the period end decides.
    if (isPeriodExpired) {
      _status = SubscriptionStatus.expired;
      await _saveState();
    }
  }

  /// Starts the 3-day free trial for Startmaxing Pro.
  ///
  /// Throws [SubscriptionUnavailableException] with a user-facing message when
  /// the trial could not be started. It never activates a trial locally: this
  /// method used to grant three days of Pro on the device whenever the backend
  /// was unreachable (including from its own `catch`), so every install had
  /// unlimited trials and the server never saw a single one.
  /// [userName] / [userEmail] / [userContact] are prefill hints for checkout
  /// and are all optional: a caller that has no real detail to send should
  /// pass nothing rather than a placeholder, so the buyer types their own
  /// rather than seeing invented values in the payment sheet.
  Future<void> startFreeTrial({
    String? userName,
    String? userEmail,
    String? userContact,
    VoidCallback? onInitiated,
  }) async {
    _isLoading = true;
    _lastError = null;
    notifyListeners();

    try {
      final subResult = await RazorpayService.instance.createSubscriptionWithTrial(
        trialDays: trialDays,
        monthlyAmount: monthlyPrice,
        planTitle: planName,
        customerEmail: userEmail,
        customerContact: userContact,
      );

      final createdSubId = subResult?['id'] as String?;
      final resultStatus = subResult?['status'] as String?;

      // The server already has a live record for this device or account. Adopt
      // it rather than buying a second subscription: this is the 409 path, and
      // treating it as a fresh success is what used to re-mint a trial.
      if (resultStatus == 'active' ||
          resultStatus == 'trialing' ||
          resultStatus == 'cancelled') {
        _status = SubscriptionStatus.values.firstWhere(
          (e) => e.name == resultStatus,
          orElse: () => SubscriptionStatus.active,
        );
        final trialEndRaw = subResult?['trialEndDate'] as String?;
        final periodEndRaw =
            (subResult?['currentPeriodEnd'] as String?) ?? trialEndRaw;
        if (trialEndRaw != null) {
          _trialEndDate = DateTime.tryParse(trialEndRaw) ?? _trialEndDate;
        }
        if (periodEndRaw != null) {
          _currentPeriodEnd = DateTime.tryParse(periodEndRaw) ?? _currentPeriodEnd;
        }
        _subscriptionId = createdSubId ?? _subscriptionId;
        await _saveState();
        notifyListeners();
        return;
      }

      // A real subscription exists on the provider: authorize the mandate.
      // Activation happens in [handlePaymentSuccess], from the provider's own
      // callback — not from a local guess.
      if (createdSubId != null && _isProviderSubscriptionId(createdSubId)) {
        _subscriptionId = createdSubId;
        onInitiated?.call();
        await RazorpayService.instance.openSubscriptionCheckout(
          subscriptionId: createdSubId,
          planName: '$planName (3-Day Free Trial)',
          userName: userName,
          userEmail: userEmail,
          userContact: userContact,
          // The backend owns the provider credentials and returns the key that
          // owns this subscription; checkout has to open under that same key.
          keyOverride: subResult?['key'] as String?,
        );
        return;
      }

      // No subscription was created. Either the trial has already been claimed
      // for this device or account, or the provider refused — in both cases the
      // user has to be told, not handed a local trial.
      throw SubscriptionUnavailableException(
        _trialRejectedMessage(resultStatus),
      );
    } on SubscriptionUnavailableException catch (e) {
      _lastError = e.message;
      rethrow;
    } catch (e) {
      debugPrint('Error starting free trial: $e');
      final message = e is SubscriptionUnavailableException
          ? e.message
          : 'Could not start the free trial. Please check your connection and try again.';
      _lastError = message;
      throw SubscriptionUnavailableException(message);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// True for an id minted by the provider, false for the placeholder ids this
  /// app previously invented locally.
  static bool _isProviderSubscriptionId(String id) =>
      id.startsWith('sub_') &&
      !id.startsWith('sub_sm_') &&
      !id.startsWith('sub_trial_');

  String _trialRejectedMessage(String? serverStatus) {
    if (serverStatus == 'expired' ||
        serverStatus == 'cancelled' ||
        serverStatus == 'failedPayment') {
      return 'The free trial has already been used on this device. '
          'Subscribe to Startmaxing Pro to continue.';
    }
    return 'The free trial could not be started right now. Please try again later.';
  }

  /// Callback when Razorpay checkout payment/mandate authorization succeeds.
  ///
  /// The SDK callback confirms checkout finished — it is not proof by itself
  /// that a charge was captured and an entitlement granted. The backend's
  /// webhook is signature-verified and is the authority, so this method asks the
  /// server and activates only on its answer. It never invents a billing period
  /// locally, in any build: a release built without BACKEND_BASE_URL has the
  /// same unverified callback as a debug build, so neither may mint a
  /// subscription the server has not confirmed.
  Future<void> handlePaymentSuccess(PaymentSuccessResponse response) async {
    debugPrint('SubscriptionService: Payment Success ${response.paymentId}');

    _lastPaymentId = response.paymentId;
    if (response.orderId != null && response.orderId!.startsWith('sub_')) {
      _subscriptionId = response.orderId;
    }

    // The verified webhook can land a few seconds after checkout returns, so
    // give it a short window to be recorded before reporting a pending state.
    SubscriptionStatus? confirmed;
    for (var attempt = 0; attempt < 3; attempt++) {
      confirmed = await _confirmEntitlement();
      if (confirmed != null) break;
      if (attempt < 2) {
        await Future<void>.delayed(debugVerificationRetryDelay);
      }
    }

    if (confirmed != null) {
      _status = confirmed;
    } else {
      // Do not grant access on an unconfirmed payment. The next natural sync
      // (app start, restore, or reopening the paywall) will activate it once
      // the server has the record.
      _lastError = !_isBackendConfigured
          ? 'This build cannot verify payments, so the purchase could not be '
              'confirmed. Please update the app to the latest version.'
          : 'Your payment went through, but we are still confirming it with '
              'the provider. Please reopen this screen in a moment.';
    }

    await _saveState();
    notifyListeners();
  }

  /// Callback when Razorpay checkout fails.
  ///
  /// A failed retry on a subscription that is already live must not revoke it,
  /// and a real failure is persisted so a restart does not silently restore the
  /// previous status.
  void handlePaymentFailure(PaymentFailureResponse response) {
    debugPrint('SubscriptionService: Payment Failure ${response.code}: ${response.message}');
    if (response.code == Razorpay.PAYMENT_CANCELLED) return;
    if (isProActive) return;

    _status = SubscriptionStatus.failedPayment;
    _lastError = response.message ?? 'Payment authorization failed.';
    notifyListeners();
    unawaited(_saveState());
  }

  /// Restore previous subscription
  Future<bool> restorePurchase() async {
    _isLoading = true;
    notifyListeners();

    try {
      await _syncStatusWithProvider();

      if (isProActive) {
        notifyListeners();
        return true;
      }

      final prefs = await SharedPreferences.getInstance();
      final savedSubId = prefs.getString(_prefSubId);
      if (savedSubId != null && savedSubId.isNotEmpty) {
        _subscriptionId = savedSubId;
        await _syncStatusWithProvider();
        if (isProActive) {
          notifyListeners();
          return true;
        }
      }

      return false;
    } catch (e) {
      debugPrint('Error restoring purchase: $e');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Cancels the recurring subscription (access remains until the period end).
  ///
  /// Returns true only when the provider confirmed the cancellation. The old
  /// version set `cancelled` in both the success path and its own catch block,
  /// so a failed cancellation still told the user they had cancelled — while
  /// the mandate stayed live and kept charging.
  Future<bool> cancelSubscription() async {
    _isLoading = true;
    _lastError = null;
    notifyListeners();

    try {
      final id = _subscriptionId;
      if (id == null || id.isEmpty) {
        _lastError = 'There is no subscription on this device to cancel.';
        return false;
      }

      final cancelled = await RazorpayService.instance.cancelSubscription(id);
      if (!cancelled) {
        _lastError =
            'Could not cancel the subscription. Nothing has changed — please try again.';
        return false;
      }

      _status = SubscriptionStatus.cancelled;
      await _saveState();
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error cancelling subscription: $e');
      _lastError = 'Could not cancel the subscription: $e';
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Builds the status URL, or null when this build has no backend.
  Future<Uri?> _statusUri() async {
    if (!BackendConfig.isConfigured) {
      debugPrint(
          'No BACKEND_BASE_URL configured in this build; subscription state is local only.');
      return null;
    }
    final userId = await RazorpayService.instance.getOrCreateUserId();
    return BackendConfig.resolve('/api/subscription/status/$userId');
  }

  /// GET with the device token the backend binds to this user id.
  Future<http.Response> _authorizedGet(Uri uri) async {
    final token = await RazorpayService.instance.getOrCreateDeviceToken();
    return http.get(uri, headers: {'x-device-token': token});
  }

  /// Persist current subscription state to device
  Future<void> _saveState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefStatus, _status.name);

      if (_trialStartDate != null) {
        await prefs.setInt(_prefTrialStart, _trialStartDate!.millisecondsSinceEpoch);
      } else {
        await prefs.remove(_prefTrialStart);
      }

      if (_trialEndDate != null) {
        await prefs.setInt(_prefTrialEnd, _trialEndDate!.millisecondsSinceEpoch);
      } else {
        await prefs.remove(_prefTrialEnd);
      }

      if (_currentPeriodEnd != null) {
        await prefs.setInt(_prefPeriodEnd, _currentPeriodEnd!.millisecondsSinceEpoch);
      } else {
        await prefs.remove(_prefPeriodEnd);
      }

      if (_subscriptionId != null) {
        await prefs.setString(_prefSubId, _subscriptionId!);
      }

      if (_lastPaymentId != null) {
        await prefs.setString(_prefPaymentId, _lastPaymentId!);
      }
    } catch (e) {
      debugPrint('Failed to save subscription state: $e');
    }
  }
}
