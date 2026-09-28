/// Where the Startmaxing subscription backend lives.
///
/// This exists because the address used to be a literal `http://10.0.2.2:4000`
/// inside `SubscriptionService` and `RazorpayService`. `10.0.2.2` is the Android
/// emulator's alias for the host machine's loopback: it resolves on a
/// development machine and nowhere else. On a real phone every request to it
/// failed, which is how the paywall ended up never reaching the server at all.
///
/// Provide the host at build time:
///
/// ```
/// flutter build apk --dart-define=BACKEND_BASE_URL=https://api.example.com
/// flutter run   --dart-define=BACKEND_BASE_URL=http://10.0.2.2:4000   # emulator
/// ```
///
/// There is deliberately **no** default and no debug-only fallback. A guessed
/// domain would point every install at a host that does not exist, and a
/// `kDebugMode` branch would make the one code path that matters for money
/// behave differently under `flutter test` than in the build being shipped.
/// [isConfigured] is what lets the paywall say "not available in this build"
/// instead of pretending a purchase happened.
class BackendConfig {
  const BackendConfig._();

  /// The Android emulator's alias for the host machine. Not a default — pass it
  /// through `--dart-define=BACKEND_BASE_URL` when running against a local
  /// server, so that what the emulator talks to is never a surprise.
  static const String emulatorBaseUrl = 'http://10.0.2.2:4000';

  static const String _configuredBaseUrl =
      String.fromEnvironment('BACKEND_BASE_URL', defaultValue: '');

  /// Base URL of the subscription backend, or null when this build has none.
  static String? get baseUrlOrNull {
    final configured = _configuredBaseUrl.trim();
    if (configured.isEmpty) return null;
    return configured.replaceAll(RegExp(r'/+$'), '');
  }

  /// Whether any backend is reachable from this build.
  ///
  /// Callers must branch on this. Treating "no backend" as "request failed, use
  /// the fallback" is what used to hand out a device-local trial.
  static bool get isConfigured => baseUrlOrNull != null;

  /// Resolves a backend path, or null when this build has no backend.
  ///
  /// [path] must start with a slash, e.g. `/api/subscription/create`.
  static Uri? resolve(String path) {
    final base = baseUrlOrNull;
    if (base == null) return null;
    return Uri.parse('$base$path');
  }

  /// How long a call to the subscription backend may take.
  ///
  /// Without a bound the provider and webhook paths could hang until the
  /// platform socket timeout, leaving the paywall spinning.
  static const Duration requestTimeout = Duration(seconds: 10);
}
