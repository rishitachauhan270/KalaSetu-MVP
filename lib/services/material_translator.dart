import 'api_service.dart';

/// Translates the artisan's (usually Hindi) product MATERIAL into English
/// for the customer marketplace — and nothing else (title/description
/// translation is unchanged).
///
/// 1. A small fixed table of common craft materials, because general
///    machine translation gets these wrong for crafts (Bhashini renders
///    "प्राकृतिक मिट्टी" as "Natural Soil"; for a potter it is clay).
/// 2. Otherwise the existing Bhashini translation.
/// 3. If that fails, the original text — never an invented material.
class MaterialTranslator {
  static const Map<String, String> _words = {
    'प्राकृतिक': 'Natural',
    'मिट्टी': 'Clay',
    'बांस': 'Bamboo',
    'बाँस': 'Bamboo',
    'लकड़ी': 'Wood',
    'सूती': 'Cotton',
    'कपास': 'Cotton',
    'रेशम': 'Silk',
    'रेशमी': 'Silk',
    'जूट': 'Jute',
    'पीतल': 'Brass',
    'कपड़ा': 'Fabric',
  };

  static final RegExp _devanagari = RegExp(r'[ऀ-ॿ]');
  static final RegExp _edgePunctuation = RegExp(r'^[\s.,।!?;:"\x27()\-]+|[\s.,।!?;:"\x27()\-]+$');
  static final RegExp _whitespace = RegExp(r'\s+');

  /// Spelling variants of the same word unify: precomposed nukta letters
  /// ("ड़" U+095C) and chandrabindu/anusvara ("बाँस" == "बांस").
  static String _normalize(String text) => text
      .replaceAll('ड़', 'ड़')
      .replaceAll('ढ़', 'ढ़')
      .replaceAll('ँ', 'ं');

  static final Map<String, String> _normalizedWords = {
    for (final entry in _words.entries) _normalize(entry.key): entry.value,
  };

  /// Deterministic translation, or null when not every word is known.
  /// "प्राकृतिक मिट्टी" -> "Natural Clay"; "सूती कपड़ा" -> "Cotton Fabric".
  /// "प्राकृतिक मिट्टी / Prakritik mitti" -> "Natural Clay" (the first
  /// alternative that maps fully; the alternatives name the same material).
  static String? translateKnown(String material) {
    for (final alternative in material.split('/')) {
      final cleaned = _normalize(alternative.replaceAll(_edgePunctuation, '').trim());
      if (cleaned.isEmpty) continue;
      final words = cleaned.split(_whitespace);
      final english = words.map((w) => _normalizedWords[w]).toList();
      if (english.every((w) => w != null)) return english.join(' ');
    }
    return null;
  }

  /// The English material to publish, or null if there is none.
  static Future<String?> toEnglish(
    String? material, {
    Future<String?> Function(String text)? translate,
  }) async {
    final original = material?.trim() ?? '';
    if (original.isEmpty) return null;

    // Already English/Latin script (e.g. typed by the artisan): keep as-is.
    if (!_devanagari.hasMatch(original)) return original;

    final known = translateKnown(original);
    if (known != null) return known;

    final translateFn = translate ?? ((text) => ApiService.bhashiniTranslate(text: text));
    try {
      final translated = (await translateFn(original))?.trim();
      if (translated != null && translated.isNotEmpty) return translated;
    } catch (_) {
      // Fall through: keep the artisan's own words.
    }
    return original;
  }
}
