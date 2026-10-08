import 'package:flutter/foundation.dart' show visibleForTesting;

/// Demo-only values that must not live in the repository.
///
/// They come from a local, git-ignored `demo_config.json` (see
/// `demo_config.example.json`) passed at build time:
///
///     flutter run --dart-define-from-file=demo_config.json
abstract final class DemoConfig {
  static const String _aadhaarPhone = String.fromEnvironment('DEMO_AADHAAR_PHONE');

  /// Tests set this instead of a build-time value.
  @visibleForTesting
  static String? aadhaarPhoneOverride;

  /// The phone number the login screen's Aadhaar demo scan fills in; empty
  /// when the app was built without `demo_config.json`.
  static String get aadhaarPhone => (aadhaarPhoneOverride ?? _aadhaarPhone).trim();
}
