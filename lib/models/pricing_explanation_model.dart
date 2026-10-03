/// The backend's deterministic pricing breakdown from
/// `POST /api/ai/generate-catalog` (voice flow). Display-only: Flutter never
/// calculates a price — every number here is exactly what the backend's
/// pricing engine decided, and only `suggested_price` ever reaches the
/// editable Suggested Price field (handled separately by the screen).
class PricingExplanation {
  final double? totalCost;
  final double? fairPrice;

  /// The configured skill margin percentage used for the fair price
  /// (e.g. 20) — NOT the profit amount shown in ESTIMATED MARGIN.
  final double? marginPercent;

  /// The backend's suggested price, kept only to tell whether the artisan
  /// has since edited the Suggested Price field.
  final double? suggestedPrice;

  /// "fair_price" | "market_mid" | "market_capped" | "artisan_stated"
  final String? basis;
  final List<String> warnings;

  /// The backend's fixed Hindi warning text for the artisan.
  final String? warningMessage;

  const PricingExplanation({
    this.totalCost,
    this.fairPrice,
    this.marginPercent,
    this.suggestedPrice,
    this.basis,
    this.warnings = const [],
    this.warningMessage,
  });

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static String? _toStr(dynamic value) {
    final text = value?.toString().trim();
    return (text == null || text.isEmpty) ? null : text;
  }

  /// Missing/null fields (older responses, incomplete pricing) stay null.
  factory PricingExplanation.fromCatalogResponse(Map<String, dynamic> json) {
    final warnings = json['price_warnings'];
    return PricingExplanation(
      totalCost: _toDouble(json['total_cost']),
      fairPrice: _toDouble(json['fair_price']),
      marginPercent: _toDouble(json['margin_percent']),
      suggestedPrice: _toDouble(json['suggested_price']),
      basis: _toStr(json['pricing_basis']),
      warnings: warnings is List ? warnings.map((e) => e.toString()).toList() : const [],
      warningMessage: _toStr(json['price_warning_message']),
    );
  }

  bool get hasWarning => warnings.isNotEmpty && warningMessage != null;
}

/// "20" for 20.0, "12.5" for 12.5.
String _percent(double value) =>
    value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toString();

/// Short, artisan-friendly wording for WHY the suggested price is what it
/// is; null when there is no basis (then nothing is shown).
String? pricingBasisText(String? basis, {double? marginPercent}) {
  switch (basis) {
    case 'fair_price':
      final margin = marginPercent == null ? '' : ' + ${_percent(marginPercent)}%';
      return 'Based on your cost$margin skill margin';
    case 'market_mid':
      return 'Based on the estimated market range';
    case 'market_capped':
      return 'Based on the estimated market range, adjusted to protect your margin';
    case 'artisan_stated':
      return 'Based on the selling price you stated';
    default:
      return null;
  }
}
