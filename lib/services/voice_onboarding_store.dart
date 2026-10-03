import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the Hindi voice onboarding has ever been completed on this
/// device. Diagnostic information only: the voice screen opens on every
/// launch regardless (see [AppState.voiceOnboardingCompleted]).
abstract class VoiceOnboardingStore {
  /// True once completed; false when never completed, or when the saved
  /// value is missing/invalid or can't be read. Never throws.
  Future<bool> loadCompleted();

  /// Records completion. Throws if it could not be saved.
  Future<void> saveCompleted();
}

/// [VoiceOnboardingStore] backed by the platform's shared preferences.
class SharedPreferencesVoiceOnboardingStore implements VoiceOnboardingStore {
  const SharedPreferencesVoiceOnboardingStore();

  static const String key = 'voice_language_onboarding_completed';

  @override
  Future<bool> loadCompleted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // get() rather than getBool(): a value of another type (corrupt data)
      // counts as "not completed" instead of throwing.
      return prefs.get(key) == true;
    } catch (e) {
      debugPrint('[VoiceOnboardingStore] could not read the flag: $e');
      return false;
    }
  }

  @override
  Future<void> saveCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(key, true)) {
      throw StateError('Shared preferences did not save "$key".');
    }
  }
}
