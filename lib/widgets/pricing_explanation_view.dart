import 'package:flutter/material.dart';

import '../l10n/artisan_strings.dart';
import '../models/pricing_explanation_model.dart';
import '../theme/app_theme.dart';

/// The small helper text under the Suggested Price value: why the backend
/// suggested this price, plus its pricing warning (if any). Display-only —
/// it never changes the price.
class PricingExplanationView extends StatelessWidget {
  final PricingExplanation explanation;

  /// The artisan has typed a different price than the backend suggested.
  final bool priceEdited;

  final ArtisanStrings strings;

  const PricingExplanationView({
    super.key,
    required this.explanation,
    this.priceEdited = false,
    this.strings = ArtisanStrings.en,
  });

  @override
  Widget build(BuildContext context) {
    final suggested = explanation.suggestedPrice;
    final basisText = priceEdited && suggested != null
        ? strings.priceChangedFromSuggested('₹${suggested.round()}')
        : strings.pricingBasis(explanation.basis, marginPercent: explanation.marginPercent);

    if (basisText == null && !explanation.hasWarning) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (basisText != null) ...[
          const SizedBox(height: 6),
          Text(
            basisText,
            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted, height: 1.3),
          ),
        ],
        if (explanation.hasWarning) ...[
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.terracottaLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.info_outline, size: 14, color: AppTheme.terracotta),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    explanation.warningMessage!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppTheme.terracottaDark,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
