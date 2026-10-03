import 'package:artisanx/models/pricing_explanation_model.dart';
import 'package:artisanx/widgets/pricing_explanation_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// Shapes exactly as the Stage 2 backend returns them for the canonical
// 50 + 3h x 180 + 0 product (numbers arrive as JSON doubles).
const _costAboveMarket = {
  'suggested_price': 710.0,
  'total_cost': 590.0,
  'fair_price': 708.0,
  'margin_percent': 20.0,
  'pricing_basis': 'fair_price',
  'price_warnings': ['cost_above_market'],
  'price_warning_message': 'आपकी लागत ₹590 है, जो AI के अनुमानित बाज़ार दाम (अधिकतम ₹400) से ज़्यादा है।',
  'market_price_min': 300.0,
  'market_price_max': 400.0,
};

void main() {
  group('PricingExplanation.fromCatalogResponse', () {
    test('parses the backend breakdown as-is (no recalculation)', () {
      final p = PricingExplanation.fromCatalogResponse(Map<String, dynamic>.from(_costAboveMarket));
      expect(p.totalCost, 590);
      expect(p.fairPrice, 708);
      expect(p.marginPercent, 20);
      expect(p.suggestedPrice, 710);
      expect(p.basis, 'fair_price');
      expect(p.warnings, ['cost_above_market']);
      expect(p.hasWarning, isTrue);
    });

    test('older/incomplete responses without the new fields are safe', () {
      final p = PricingExplanation.fromCatalogResponse({'suggested_price': 800, 'needs_more_info': false});
      expect(p.totalCost, isNull);
      expect(p.basis, isNull);
      expect(p.warnings, isEmpty);
      expect(p.hasWarning, isFalse);
      expect(p.suggestedPrice, 800);
    });

    test('nulls, empty strings and odd types never crash', () {
      final p = PricingExplanation.fromCatalogResponse({
        'total_cost': null,
        'pricing_basis': '',
        'price_warnings': 'not a list',
        'price_warning_message': '  ',
        'margin_percent': '20',
      });
      expect(p.basis, isNull);
      expect(p.warnings, isEmpty);
      expect(p.warningMessage, isNull);
      expect(p.marginPercent, 20);
    });

    test('a warning code without its message is not shown', () {
      final p = PricingExplanation.fromCatalogResponse({'price_warnings': ['market_unavailable']});
      expect(p.hasWarning, isFalse);
    });
  });

  group('pricingBasisText', () {
    test('artisan-friendly wording for every basis', () {
      expect(pricingBasisText('fair_price', marginPercent: 20), 'Based on your cost + 20% skill margin');
      expect(pricingBasisText('fair_price', marginPercent: 12.5), 'Based on your cost + 12.5% skill margin');
      expect(pricingBasisText('market_mid'), 'Based on the estimated market range');
      expect(pricingBasisText('market_capped'),
          'Based on the estimated market range, adjusted to protect your margin');
      expect(pricingBasisText('artisan_stated'), 'Based on the selling price you stated');
    });

    test('no basis -> nothing is invented', () {
      expect(pricingBasisText(null), isNull);
      expect(pricingBasisText('something_new'), isNull);
    });

    test('never exposes technical terms', () {
      for (final basis in ['fair_price', 'market_mid', 'market_capped', 'artisan_stated']) {
        final text = pricingBasisText(basis, marginPercent: 20)!.toLowerCase();
        for (final word in ['pricing_basis', 'llm', 'groq', 'deterministic', '_']) {
          expect(text.contains(word), isFalse, reason: '$basis: $word');
        }
      }
    });
  });

  group('PricingExplanationView', () {
    Future<void> pump(WidgetTester tester, Map<String, dynamic> json, {bool edited = false}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PricingExplanationView(
            explanation: PricingExplanation.fromCatalogResponse(json),
            priceEdited: edited,
          ),
        ),
      ));
    }

    testWidgets('shows basis and the backend Hindi warning', (tester) async {
      await pump(tester, Map<String, dynamic>.from(_costAboveMarket));
      expect(find.text('Based on your cost + 20% skill margin'), findsOneWidget);
      expect(find.textContaining('आपकी लागत ₹590'), findsOneWidget);
    });

    testWidgets('no warning -> only the basis', (tester) async {
      await pump(tester, {'suggested_price': 800.0, 'pricing_basis': 'market_mid', 'price_warnings': []});
      expect(find.text('Based on the estimated market range'), findsOneWidget);
      expect(find.byIcon(Icons.info_outline), findsNothing);
    });

    testWidgets('edited price: says so and shows what was suggested', (tester) async {
      await pump(tester, Map<String, dynamic>.from(_costAboveMarket), edited: true);
      expect(find.text('You changed this price (suggested: ₹710)'), findsOneWidget);
      expect(find.text('Based on your cost + 20% skill margin'), findsNothing);
      expect(find.textContaining('आपकी लागत ₹590'), findsOneWidget); // warning still visible
    });

    testWidgets('nothing to explain -> renders nothing', (tester) async {
      await pump(tester, {'suggested_price': 800.0});
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('is display-only: no buttons or inputs', (tester) async {
      await pump(tester, Map<String, dynamic>.from(_costAboveMarket));
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(ElevatedButton), findsNothing);
      expect(find.byType(TextButton), findsNothing);
    });
  });
}
