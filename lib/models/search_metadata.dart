/// Internal, search-only product facts sent when publishing (the backend
/// stores them privately; customers never receive them). SEO keywords are
/// not repeated here: in this app they are the product's hashtags, sent
/// once through the existing `tags` field.
class SearchMetadata {
  static final RegExp _whitespace = RegExp(r'\s+');

  static String? _clean(String? value) {
    final text = value?.replaceAll(_whitespace, ' ').trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// Trimmed, whitespace-collapsed, no empty entries, no case-insensitive
  /// duplicates (first spelling kept), original order preserved.
  static List<String> normalizeList(Iterable<String> values) {
    final seen = <String>{};
    final result = <String>[];
    for (final value in values) {
      final text = _clean(value);
      if (text != null && seen.add(text.toLowerCase())) result.add(text);
    }
    return result;
  }

  /// Items typed/generated into one comma-separated text field.
  static List<String> splitCommaList(String text) => normalizeList(text.split(','));

  /// The `search_metadata` request object, or null when there is nothing
  /// real to send (never invented).
  static Map<String, dynamic>? build({String? origin, String featuresText = ''}) {
    final cleanOrigin = _clean(origin);
    final features = splitCommaList(featuresText);
    if (cleanOrigin == null && features.isEmpty) return null;
    return {
      'origin': ?cleanOrigin,
      'features': features,
    };
  }
}
