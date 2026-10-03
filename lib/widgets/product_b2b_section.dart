import 'package:flutter/material.dart';

import '../models/product_b2b_model.dart';
import '../theme/app_theme.dart';

/// Read-only "Bulk / Wholesale Available" card on the customer product
/// details page. Informational only — no bulk ordering action exists yet,
/// and the retail price / cart shown elsewhere on the page are unchanged.
class ProductB2BSection extends StatelessWidget {
  final ProductB2BInfo info;

  const ProductB2BSection({super.key, required this.info});

  /// "₹250" for whole rupees, "₹251.50" otherwise (matching the page's
  /// existing whole-rupee style without hiding real paise).
  static String formatRupees(double amount) {
    final whole = amount == amount.roundToDouble();
    return '₹${amount.toStringAsFixed(whole ? 0 : 2)}';
  }

  static String _pieces(int n) => '$n ${n == 1 ? 'piece' : 'pieces'}';
  static String _days(int n) => '$n ${n == 1 ? 'day' : 'days'}';

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.mustardGold.withValues(alpha: 0.55)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text('💼', style: TextStyle(fontSize: 16)),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Bulk / Wholesale Available',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textDark,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _row('Bulk price', '${formatRupees(info.bulkPrice)} / piece', highlight: true),
          _row('Minimum order', _pieces(info.minOrderQty)),
          if (info.productionDays != null) _row('Production time', _days(info.productionDays!)),
          if (info.availableQty != null) _row('Available for bulk', _pieces(info.availableQty!)),
          const SizedBox(height: 6),
          const Text(
            'The price above is for regular orders. Bulk ordering in the app is coming soon.',
            style: TextStyle(fontSize: 11, color: AppTheme.textMuted, height: 1.4),
          ),
        ],
      ),
    );
  }

  Widget _row(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
            ),
          ),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: highlight ? AppTheme.terracotta : AppTheme.textDark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
