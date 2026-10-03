import 'package:flutter/material.dart';

import '../l10n/artisan_strings.dart';
import '../theme/app_theme.dart';

/// One external marketplace shown on the publish card. A generic tile (an
/// initial on the platform's colour + its name) — no brand logos/assets.
class MarketplaceOption {
  const MarketplaceOption({
    required this.code,
    required this.name,
    required this.initial,
    required this.color,
  });

  final String code;
  final String name;
  final String initial;
  final Color color;
}

/// UI PREVIEW of "one-tap multi-platform publishing": the artisan can pick
/// platforms, but nothing is published or sent anywhere — the selection is
/// only local state of the parent screen.
class MarketplacePublishCard extends StatelessWidget {
  const MarketplacePublishCard({
    super.key,
    required this.strings,
    required this.selected,
    required this.onToggle,
  });

  static const List<MarketplaceOption> options = [
    MarketplaceOption(code: 'amazon', name: 'Amazon', initial: 'a', color: Color(0xFFFF9900)),
    MarketplaceOption(code: 'ondc', name: 'ONDC', initial: 'O', color: Color(0xFF1C5DA8)),
    MarketplaceOption(code: 'flipkart', name: 'Flipkart', initial: 'F', color: Color(0xFF2874F0)),
    MarketplaceOption(code: 'meesho', name: 'Meesho', initial: 'M', color: Color(0xFF9F2089)),
  ];

  final ArtisanStrings strings;
  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('marketplace-publish-card'),
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.storefront_outlined, size: 20, color: AppTheme.forestGreen),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  strings.publishPlatformsTitle,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.textDark),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            strings.publishPlatformsSubtitle,
            style: const TextStyle(fontSize: 12, color: AppTheme.textMuted, height: 1.4),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            const gap = 10.0;
            final tileWidth = (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final option in options)
                  SizedBox(width: tileWidth, child: _optionTile(option)),
                SizedBox(width: tileWidth, child: _futureTile()),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _optionTile(MarketplaceOption option) {
    final isSelected = selected.contains(option.code);
    return Semantics(
      button: true,
      selected: isSelected,
      label: option.name,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: Key('marketplace-${option.code}'),
          borderRadius: BorderRadius.circular(14),
          onTap: () => onToggle(option.code),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected ? AppTheme.sageGreen : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isSelected ? AppTheme.forestGreen : AppTheme.borderLight,
                width: isSelected ? 1.6 : 1.0,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: option.color, borderRadius: BorderRadius.circular(8)),
                  child: Text(
                    option.initial,
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    option.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                  ),
                ),
                Icon(
                  isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 20,
                  color: isSelected ? AppTheme.forestGreen : AppTheme.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Not selectable: a hint that more platforms are coming.
  Widget _futureTile() {
    return Container(
      key: const Key('marketplace-future'),
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceWarm,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Row(
        children: [
          const Icon(Icons.add_business_outlined, size: 24, color: AppTheme.textMuted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  strings.publishPlatformsFuture,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                ),
                Text(
                  strings.publishPlatformsComingSoon,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
