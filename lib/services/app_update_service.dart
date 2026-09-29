// lib/services/app_update_service.dart

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the native updater reports about the rolling "latest" release.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.available,
    required this.versionName,
    required this.versionCode,
    required this.currentVersionCode,
  });

  final bool available;
  final String versionName;
  final int versionCode;
  final int currentVersionCode;
}

/// Dart side of the in-app updater.
///
/// The engine lives natively in `com.startmaxing.app.update.AppUpdater`
/// (release lookup + APK download against the private GitHub repository) and
/// is reached over the `startmaxing.update/github` channel. Without a baked-in
/// `GITHUB_UPDATE_PAT` every check reports null — the UI treats that as "no
/// update information available".
class AppUpdateService {
  AppUpdateService._();

  static const MethodChannel _channel = MethodChannel(
    'startmaxing.update/github',
  );

  static const _lastCheckKey = 'app_update.last_check_ms';
  static const _checkInterval = Duration(hours: 24);

  /// Talks to the native updater immediately. Returns null when the release
  /// lookup failed (offline, missing token, no release yet).
  static Future<AppUpdateInfo?> checkNow() async {
    try {
      final result = await _channel.invokeMethod<dynamic>('checkForUpdate');
      if (result == null) return null;
      final map = Map<Object?, Object?>.from(result as Map);
      return AppUpdateInfo(
        available: map['available'] == true,
        versionName: map['versionName'] as String? ?? '',
        versionCode: (map['versionCode'] as num?)?.toInt() ?? 0,
        currentVersionCode:
            (map['currentVersionCode'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Runs [checkNow] at most once per [_checkInterval]; used by the launch
  /// prompt so background checks stay invisible most days.
  static Future<AppUpdateInfo?> checkIfDue() async {
    final prefs = await SharedPreferences.getInstance();
    final lastMs = prefs.getInt(_lastCheckKey) ?? 0;
    final due =
        DateTime.now().millisecondsSinceEpoch - lastMs >=
        _checkInterval.inMilliseconds;
    if (!due) return null;

    final info = await checkNow();
    await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
    return info;
  }

  /// Downloads the rolling APK and hands it to the system installer. Returns
  /// false when the download failed; on success the installer dialog is
  /// already on screen.
  static Future<bool> downloadAndInstall() async {
    try {
      await _channel.invokeMethod<dynamic>('downloadAndInstall');
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
