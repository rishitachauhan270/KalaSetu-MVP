import 'package:flutter/material.dart';

import '../l10n/artisan_strings.dart';
import '../models/order_model.dart';

class StatusBadge extends StatelessWidget {
  final OrderStatus status;

  /// Label texts (artisan order list).
  final ArtisanStrings strings;

  const StatusBadge({
    super.key,
    required this.status,
    this.strings = ArtisanStrings.en,
  });

  @override
  Widget build(BuildContext context) {
    Color bg;
    Color text;
    String label;

    switch (status) {
      case OrderStatus.readyToShip:
        bg = const Color(0xFFFDECE7);
        text = const Color(0xFFD64D29);
        label = strings.statusReadyToShip;
        break;
      case OrderStatus.processing:
        bg = const Color(0xFFFEF5E5);
        text = const Color(0xFFC07E1F);
        label = strings.statusProcessing;
        break;
      case OrderStatus.delivered:
        bg = const Color(0xFFEBF6EE);
        text = const Color(0xFF2E854B);
        label = strings.statusDelivered;
        break;
      case OrderStatus.pending:
        bg = const Color(0xFFF2EFE9);
        text = const Color(0xFF7A7570);
        label = strings.statusPending;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: text,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
    );
  }
}
