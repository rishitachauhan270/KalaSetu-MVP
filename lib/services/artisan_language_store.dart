import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/artisan_language.dart';

/// Where the artisan UI language is kept on this device. Device-wide, not
/// per user: it survives logout and is read again by the next session.
abstract class ArtisanLanguageStore {
  /// The saved language; [ArtisanLanguage.fallback] when nothing (or nothing
  /// valid) is saved, or the store can't be read. Never throws.
  Future<ArtisanLanguage> load();

  /// Saves [language]. Throws if it could not be saved.
  Future<void> save(ArtisanLanguage language);
}

/// [ArtisanLanguageStore] backed by the platform's shared preferences.
class SharedPreferencesArtisanLanguageStore implements ArtisanLanguageStore {
  const SharedPreferencesArtisanLanguageStore();

  static const String key = 'artisan_ui_language';

  @override
  Future<ArtisanLanguage> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // get() rather than getString(): a value of another type (corrupt
      // data) must fall back instead of throwing.
      final stored = prefs.get(key);
      return ArtisanLanguage.fromCode(stored is String ? stored : null);
    } catch (e) {
      debugPrint('[ArtisanLanguageStore] could not read the language: $e');
      return ArtisanLanguage.fallback;
    }
  }

  @override
  Future<void> save(ArtisanLanguage language) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, language.code)) {
      throw StateError('Shared preferences did not save "$key".');
    }
  }
}
