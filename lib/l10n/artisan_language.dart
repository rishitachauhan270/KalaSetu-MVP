/// The language of the artisan (workshop) UI. The customer marketplace is
/// not affected by it.
enum ArtisanLanguage {
  en('en'),
  hi('hi');

  const ArtisanLanguage(this.code);

  /// Stable code used for persistence.
  final String code;

  /// The default until the artisan explicitly chooses a language.
  static const ArtisanLanguage fallback = ArtisanLanguage.en;

  /// The language stored as [code]; [fallback] for a missing, unknown or
  /// malformed value.
  static ArtisanLanguage fromCode(String? code) {
    for (final language in values) {
      if (language.code == code) return language;
    }
    return fallback;
  }
}
