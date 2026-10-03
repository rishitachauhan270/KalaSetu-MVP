/// Customer-facing B2B / bulk-selling info for a product — the optional
/// `b2b` object on the public product responses. Read-only: there is no
/// bulk ordering yet. The backend only sends ACTIVE, currently-valid
/// listings and never internal data (e.g. the artisan's unit cost).
class ProductB2BInfo {
  final int minOrderQty;
  final double bulkPrice;
  final int? productionDays;

  /// The artisan's stated B2B supply capacity — NOT retail stock.
  final int? availableQty;

  const ProductB2BInfo({
    required this.minOrderQty,
    required this.bulkPrice,
    this.productionDays,
    this.availableQty,
  });

  static int? _toInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  /// Null (section hidden) unless [json] is an active listing with the two
  /// essentials a customer needs: a positive bulk price and a minimum order.
  /// Missing optional fields are simply left out — never guessed.
  static ProductB2BInfo? fromJson(dynamic json) {
    if (json is! Map) return null;
    if (json['is_active'] != true) return null;
    final minOrderQty = _toInt(json['min_order_qty']);
    final bulkPrice = _toDouble(json['bulk_price']);
    if (minOrderQty == null || minOrderQty <= 0 || bulkPrice == null || bulkPrice <= 0) {
      return null;
    }
    final days = _toInt(json['production_days']);
    final available = _toInt(json['available_qty']);
    return ProductB2BInfo(
      minOrderQty: minOrderQty,
      bulkPrice: bulkPrice,
      productionDays: (days != null && days > 0) ? days : null,
      availableQty: (available != null && available > 0) ? available : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'is_active': true,
        'min_order_qty': minOrderQty,
        'bulk_price': bulkPrice,
        'production_days': productionDays,
        'available_qty': availableQty,
      };
}
