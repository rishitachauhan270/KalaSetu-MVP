enum OrderStatus { readyToShip, processing, delivered, pending }

class OrderModel {
  final int id;
  final String orderCode;
  final int userId;
  final int productId;
  final String productName;
  final String? artisanName;

  /// Who placed the order (the buyer's name); null when not provided.
  final String? customerName;
  final int quantity;
  final double totalPrice;
  final OrderStatus status;
  final DateTime createdAt;

  OrderModel({
    required this.id,
    required this.orderCode,
    required this.userId,
    required this.productId,
    required this.productName,
    this.artisanName,
    this.customerName,
    required this.quantity,
    required this.totalPrice,
    required this.status,
    required this.createdAt,
  });

  String get statusDisplay {
    switch (status) {
      case OrderStatus.readyToShip:
        return 'Ready to ship';
      case OrderStatus.processing:
        return 'Processing';
      case OrderStatus.delivered:
        return 'Delivered';
      case OrderStatus.pending:
        return 'Pending';
    }
  }

  static double? _toDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString());
  }

  factory OrderModel.fromJson(Map<String, dynamic> json) {
    OrderStatus parseStatus(String? st) {
      switch (st?.toLowerCase()) {
        case 'ready_to_ship':
        case 'ready to ship':
          return OrderStatus.readyToShip;
        case 'processing':
          return OrderStatus.processing;
        case 'delivered':
          return OrderStatus.delivered;
        default:
          return OrderStatus.pending;
      }
    }

    return OrderModel(
      id: json['id'] ?? 0,
      orderCode: json['order_code'] ?? '#AX1048',
      userId: json['user_id'] ?? 1,
      productId: json['product_id'] ?? 1,
      productName: json['product_name'] ?? 'Indigo Serving Bowl',
      artisanName: json['artisan_name'] ?? 'Asha Devi',
      customerName: json['customer_name']?.toString(),
      quantity: json['quantity'] ?? 1,
      // The backend sends this Decimal as a string ("3540.00"); a number is
      // accepted too (as ProductModel does for prices).
      totalPrice: _toDouble(json['total_price']) ?? 1499.0,
      status: parseStatus(json['status']),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at']) ?? DateTime.now()
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'order_code': orderCode,
      'user_id': userId,
      'product_id': productId,
      'product_name': productName,
      'artisan_name': artisanName,
      'customer_name': customerName,
      'quantity': quantity,
      'total_price': totalPrice,
      'status': statusDisplay.toLowerCase().replaceAll(' ', '_'),
      'created_at': createdAt.toIso8601String(),
    };
  }
}
