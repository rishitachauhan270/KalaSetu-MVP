/// Typed client model for the backend's stateless
/// `POST /api/ai/b2b-voice-turn` (B2B / bulk-selling voice setup).
///
/// The backend is authoritative for everything here: which field is being
/// asked, the fixed Hindi question, every known value (a failed turn echoes
/// them back unchanged) and the deterministic bulk-price suggestion.
class B2BField {
  static const String availableQty = 'available_qty';
  static const String productionDays = 'production_days';
  static const String minOrderQty = 'min_order_qty';

  static const List<String> all = [availableQty, productionDays, minOrderQty];
}

class B2BVoiceTurnResult {
  /// "parse_failed" | "validation_failed" | "needs_more_info" | "complete".
  final String status;
  final bool? parsedOk;
  final bool? validationOk;

  final int? availableQty;
  final int? productionDays;
  final int? minOrderQty;

  final String? expectingField;
  final bool needsMoreInfo;
  final String? followUpQuestion;

  final String? error;

  /// Short fixed Hindi explanation to speak before re-asking.
  final String? errorMessage;

  final double? bulkPrice;
  final double? priceFloor;
  final double? priceCeiling;
  final bool? unitCostKnown;
  final String? priceError;
  final List<String> priceWarnings;

  const B2BVoiceTurnResult({
    required this.status,
    required this.needsMoreInfo,
    this.parsedOk,
    this.validationOk,
    this.availableQty,
    this.productionDays,
    this.minOrderQty,
    this.expectingField,
    this.followUpQuestion,
    this.error,
    this.errorMessage,
    this.bulkPrice,
    this.priceFloor,
    this.priceCeiling,
    this.unitCostKnown,
    this.priceError,
    this.priceWarnings = const [],
  });

  bool get isComplete => status == 'complete';

  /// The answer could not be used (unparseable or failed a business rule) —
  /// the same question is being asked again.
  bool get answerRejected =>
      status == 'parse_failed' || status == 'validation_failed';

  // Money fields arrive as JSON strings (Pydantic Decimal), e.g. "270".
  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static int? _toInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static String? _toStr(dynamic value) {
    final text = value?.toString();
    return (text == null || text.isEmpty) ? null : text;
  }

  factory B2BVoiceTurnResult.fromJson(Map<String, dynamic> json) {
    return B2BVoiceTurnResult(
      status: json['status']?.toString() ?? 'needs_more_info',
      parsedOk: json['parsed_ok'] as bool?,
      validationOk: json['validation_ok'] as bool?,
      availableQty: _toInt(json['available_qty']),
      productionDays: _toInt(json['production_days']),
      minOrderQty: _toInt(json['min_order_qty']),
      expectingField: _toStr(json['expecting_field']),
      needsMoreInfo: json['needs_more_info'] == true,
      followUpQuestion: _toStr(json['follow_up_question']),
      error: _toStr(json['error']),
      errorMessage: _toStr(json['error_message']),
      bulkPrice: _toDouble(json['bulk_price']),
      priceFloor: _toDouble(json['price_floor']),
      priceCeiling: _toDouble(json['price_ceiling']),
      unitCostKnown: json['unit_cost_known'] as bool?,
      priceError: _toStr(json['price_error']),
      priceWarnings: json['price_warnings'] is List
          ? (json['price_warnings'] as List).map((e) => e.toString()).toList()
          : const [],
    );
  }
}

enum B2BVoiceTurnFailure { network, unauthorized, forbidden, notFound, server }

/// Either a [result] (any HTTP 200 — including a rejected answer, which is
/// a normal turn outcome) or a [failure] when the request itself failed.
class B2BVoiceTurnOutcome {
  final B2BVoiceTurnResult? result;
  final B2BVoiceTurnFailure? failure;

  const B2BVoiceTurnOutcome.success(B2BVoiceTurnResult this.result)
      : failure = null;

  const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure this.failure)
      : result = null;

  bool get isSuccess => result != null;
}
