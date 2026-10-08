import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter;

import '../models/product_b2b_model.dart';
import '../theme/app_theme.dart';

/// "Bulk / Wholesale Available" card on the customer product details page,
/// with a "Bulk Order" button that opens a quantity / estimated-total panel
/// ([showBulkOrderSheet]). UI only: nothing is ordered or sent anywhere, and
/// the retail price / cart shown elsewhere on the page are unchanged.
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
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              key: const Key('bulk-order-button'),
              onPressed: () => showBulkOrderSheet(context, info),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.terracotta,
                foregroundColor: Colors.white,
                elevation: 1,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.inventory_2_outlined, size: 20),
              label: const FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  bulkOrderTitle,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static const String bulkOrderTitle = 'Bulk Order / थोक में ऑर्डर करें';

  /// The bulk-order panel: choose a quantity, see the minimum order, the
  /// bulk price per piece and the estimated total. UI only — it has no
  /// order action and calls no API; "Cancel" returns to the product.
  static Future<void> showBulkOrderSheet(BuildContext context, ProductB2BInfo info) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => _BulkOrderSheet(info: info),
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

/// Quantity picker + estimate for a bulk order. Starts at the minimum order;
/// the quantity must be at least [ProductB2BInfo.minOrderQty] and, when
/// known, at most [ProductB2BInfo.availableQty].
class _BulkOrderSheet extends StatefulWidget {
  const _BulkOrderSheet({required this.info});

  final ProductB2BInfo info;

  @override
  State<_BulkOrderSheet> createState() => _BulkOrderSheetState();
}

class _BulkOrderSheetState extends State<_BulkOrderSheet> {
  late final TextEditingController _quantity =
      TextEditingController(text: '${widget.info.minOrderQty}');

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  int? get _qty => int.tryParse(_quantity.text.trim());

  /// Why the quantity can't be used; null when it is fine.
  String? get _error {
    final qty = _qty;
    final min = widget.info.minOrderQty;
    final available = widget.info.availableQty;
    if (qty == null) return 'Enter the number of pieces.';
    if (qty < min) {
      return 'Minimum bulk order is ${ProductB2BSection._pieces(min)}. '
          'कम से कम $min पीस का ऑर्डर करें।';
    }
    if (available != null && qty > available) {
      return 'Only ${ProductB2BSection._pieces(available)} available for bulk. '
          'थोक में केवल $available पीस उपलब्ध हैं।';
    }
    return null;
  }

  void _step(int delta) {
    final next = ((_qty ?? widget.info.minOrderQty) + delta).clamp(0, 1 << 31);
    setState(() => _quantity.text = '$next');
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final qty = _qty;
    final error = _error;
    final total = (qty != null && error == null) ? qty * info.bulkPrice : null;

    return Padding(
      // Stay above the keyboard while typing the quantity.
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                ProductB2BSection.bulkOrderTitle,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textDark),
              ),
              const SizedBox(height: 14),
              _infoRow('Bulk price', '${ProductB2BSection.formatRupees(info.bulkPrice)} / piece', highlight: true),
              _infoRow('Minimum order', ProductB2BSection._pieces(info.minOrderQty)),
              if (info.availableQty != null)
                _infoRow('Available for bulk', ProductB2BSection._pieces(info.availableQty!)),
              const SizedBox(height: 16),
              const Text(
                'Quantity (pieces) / मात्रा',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textDark),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _stepButton(Icons.remove, 'Fewer pieces', () => _step(-1)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const Key('bulk-quantity'),
                      controller: _quantity,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _stepButton(Icons.add, 'More pieces', () => _step(1)),
                ],
              ),
              if (error != null) ...[
                const SizedBox(height: 8),
                Text(
                  error,
                  key: const Key('bulk-quantity-error'),
                  style: const TextStyle(fontSize: 13, color: AppTheme.terracotta, height: 1.4),
                ),
              ],
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.mustardGold.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Estimated total',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: AppTheme.textDark),
                      ),
                    ),
                    Text(
                      total == null ? '—' : ProductB2BSection.formatRupees(total),
                      key: const Key('bulk-total'),
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.terracotta),
                    ),
                  ],
                ),
              ),
              if (total != null && qty != null) ...[
                const SizedBox(height: 6),
                Text(
                  '$qty × ${ProductB2BSection.formatRupees(info.bulkPrice)}',
                  style: const TextStyle(fontSize: 12, color: AppTheme.textMuted),
                ),
              ],
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(
                  key: const Key('bulk-cancel'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.textDark,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  child: const Text('Cancel / रद्द करें', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14, color: AppTheme.textMuted))),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: highlight ? AppTheme.terracotta : AppTheme.textDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _stepButton(IconData icon, String tooltip, VoidCallback onTap) {
    return IconButton.filledTonal(
      onPressed: onTap,
      tooltip: tooltip,
      iconSize: 22,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      icon: Icon(icon),
    );
  }
}
