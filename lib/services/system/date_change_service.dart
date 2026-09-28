// lib/services/system/date_change_service.dart

import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../util/date_util.dart';

/// Real-time service monitoring system date changes and midnight transitions.
///
/// Combines:
/// 1. Native Android BroadcastReceiver (`ACTION_DATE_CHANGED`, `ACTION_TIME_TICK`,
///    `ACTION_TIME_CHANGED`, `ACTION_TIMEZONE_CHANGED`) via [MethodChannel].
/// 2. Millisecond-accurate precision timer targeting exact local midnight (`00:00:00.000`).
/// 3. [WidgetsBindingObserver] lifecycle observer detecting date changes on resume.
class DateChangeService extends ChangeNotifier with WidgetsBindingObserver {
  static final DateChangeService instance = DateChangeService._internal();

  static const String channelName = 'trainlibre.system/date_change';
  final MethodChannel _channel = const MethodChannel(channelName);

  DateTime _lastKnownDate = DateTime.now().dateOnly;
  DateTime get lastKnownDate => _lastKnownDate;

  Timer? _precisionMidnightTimer;
  bool _initialized = false;

  DateChangeService._internal() {
    _init();
  }

  void _init() {
    if (_initialized) return;
    _initialized = true;

    // 1. Native system broadcast receiver channel handler
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDateChanged') {
        debugPrint('[DateChangeService] Received native system onDateChanged broadcast: ${call.arguments}');
        _handleDateChanged('native_broadcast');
      }
    });

    // 2. High-precision midnight timer
    _schedulePrecisionMidnightTimer();

    // 3. App lifecycle observation for screen-on / resume date-checking
    WidgetsBinding.instance.addObserver(this);
  }

  void _schedulePrecisionMidnightTimer() {
    _precisionMidnightTimer?.cancel();
    final now = DateTime.now();
    // Target the absolute first millisecond of the next calendar day
    final nextMidnight = DateTime(now.year, now.month, now.day + 1, 0, 0, 0, 10);
    final delay = nextMidnight.difference(now);

    _precisionMidnightTimer = Timer(delay, () {
      _handleDateChanged('precision_timer');
      _schedulePrecisionMidnightTimer();
    });
  }

  void _handleDateChanged(String source) {
    final currentToday = DateTime.now().dateOnly;
    final dateActuallyChanged = !currentToday.isSameDate(_lastKnownDate);
    _lastKnownDate = currentToday;

    debugPrint('[DateChangeService] Date change event ($source). Date changed: $dateActuallyChanged, Today: $currentToday');
    // Notify all listeners (UI app bars, view models, health sync)
    notifyListeners();
  }

  /// Manually force a check if midnight has passed.
  void checkDateRollover() {
    final currentToday = DateTime.now().dateOnly;
    if (!currentToday.isSameDate(_lastKnownDate)) {
      _handleDateChanged('manual_check');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      checkDateRollover();
      _schedulePrecisionMidnightTimer();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _precisionMidnightTimer?.cancel();
    super.dispose();
  }
}
