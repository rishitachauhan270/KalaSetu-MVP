// Client models for the owner-only B2B listing CRUD API
// (`POST/GET /api/products/{product_id}/b2b`).

/// The confirmed B2B voice-setup values to persist for ONE product. Built
/// only from the backend's own B2B voice-turn responses — never re-asked,
/// never recalculated in Flutter. The server re-validates all of it
/// against the product's real Product.price before saving.
class B2BListingDraft {
  final int availableQty;
  final int minOrderQty;
  final int productionDays;
  final double bulkPrice;

  /// The Dynamic Pricing Assistant's per-piece cost the bulk price was
  /// calculated from; null = unknown (never invented).
  final double? unitCost;

  const B2BListingDraft({
    required this.availableQty,
    required this.minOrderQty,
    required this.productionDays,
    required this.bulkPrice,
    this.unitCost,
  });

  // The backend accepts at most 2 decimal places.
  static String _money(double value) => value.toStringAsFixed(2);

  Map<String, dynamic> toJson() => {
        'available_qty': availableQty,
        'min_order_qty': minOrderQty,
        'production_days': productionDays,
        'bulk_price': _money(bulkPrice),
        'unit_cost_snapshot': unitCost == null ? null : _money(unitCost!),
      };
}

class B2BListing {
  final int id;
  final int productId;
  final bool isActive;
  final int availableQty;
  final int minOrderQty;
  final int productionDays;
  final double bulkPrice;
  final double? unitCostSnapshot;

  const B2BListing({
    required this.id,
    required this.productId,
    required this.isActive,
    required this.availableQty,
    required this.minOrderQty,
    required this.productionDays,
    required this.bulkPrice,
    this.unitCostSnapshot,
  });

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  factory B2BListing.fromJson(Map<String, dynamic> json) => B2BListing(
        id: _toInt(json['id']),
        productId: _toInt(json['product_id']),
        isActive: json['is_active'] == true,
        availableQty: _toInt(json['available_qty']),
        minOrderQty: _toInt(json['min_order_qty']),
        productionDays: _toInt(json['production_days']),
        bulkPrice: _toDouble(json['bulk_price']) ?? 0,
        unitCostSnapshot: _toDouble(json['unit_cost_snapshot']),
      );

  static bool _sameMoney(double? a, double? b) =>
      (a == null && b == null) ||
      (a != null && b != null && (a - b).abs() < 0.005);

  /// True when this stored listing is exactly [draft] — i.e. an earlier
  /// attempt already saved it (e.g. its response was lost to a timeout).
  bool matches(B2BListingDraft draft) =>
      availableQty == draft.availableQty &&
      minOrderQty == draft.minOrderQty &&
      productionDays == draft.productionDays &&
      _sameMoney(bulkPrice, draft.bulkPrice) &&
      _sameMoney(unitCostSnapshot, draft.unitCost);
}

enum B2BListingApiStatus {
  created,
  alreadyExists, // HTTP 409
  invalid, // HTTP 400/422 — the server rejected the values
  unauthorized,
  forbidden,
  notFound,
  network,
  server,
}

class B2BListingApiResponse {
  final B2BListingApiStatus status;
  final B2BListing? listing;

  /// Server validation error codes, e.g. "bulk_price_above_retail".
  final List<String> errors;

  const B2BListingApiResponse(this.status, {this.listing, this.errors = const []});
}
