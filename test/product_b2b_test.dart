import 'package:artisanx/models/product_b2b_model.dart';
import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/widgets/product_b2b_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _productJson({Object? b2b = const _Absent()}) => {
      'id': 42,
      'name': 'Beautiful Blue Vase',
      'description': 'A vase',
      'price': '300.00',
      'category': 'Pottery',
      'stock': 15,
      'seller_id': 1,
      'image_url': '',
      if (b2b is! _Absent) 'b2b': b2b,
    };

class _Absent {
  const _Absent();
}

const _activeB2b = {
  'is_active': true,
  'available_qty': 200,
  'min_order_qty': 25,
  'production_days': 15,
  'bulk_price': '250.00', // backend sends money as a JSON string
};

void main() {
  group('ProductModel backwards compatibility', () {
    test('older response without a b2b key parses, b2b is null', () {
      final p = ProductModel.fromJson(_productJson());
      expect(p.b2b, isNull);
      expect(p.price, 300);
      expect(p.stock, 15);
    });

    test('explicit null b2b parses, b2b is null', () {
      expect(ProductModel.fromJson(_productJson(b2b: null)).b2b, isNull);
    });

    test('active b2b parses without touching retail price or stock', () {
      final p = ProductModel.fromJson(_productJson(b2b: _activeB2b));
      expect(p.b2b, isNotNull);
      expect(p.b2b!.bulkPrice, 250);
      expect(p.b2b!.minOrderQty, 25);
      expect(p.b2b!.productionDays, 15);
      expect(p.b2b!.availableQty, 200);
      expect(p.price, 300); // retail unchanged
      expect(p.stock, 15); // retail stock unchanged, not 200
    });

    test('copyWith keeps b2b (e.g. image URL resolution in fetchProducts)', () {
      final p = ProductModel.fromJson(_productJson(b2b: _activeB2b));
      expect(p.copyWith(imageUrl: 'x').b2b?.minOrderQty, 25);
    });
  });

  group('ProductB2BInfo.fromJson never shows incomplete or inactive data', () {
    test('inactive -> null', () {
      expect(ProductB2BInfo.fromJson({..._activeB2b, 'is_active': false}), isNull);
    });

    test('missing essentials -> null, no crash', () {
      expect(ProductB2BInfo.fromJson({'is_active': true}), isNull);
      expect(ProductB2BInfo.fromJson({'is_active': true, 'min_order_qty': 25}), isNull);
      expect(ProductB2BInfo.fromJson({'is_active': true, 'bulk_price': '250'}), isNull);
      expect(ProductB2BInfo.fromJson({..._activeB2b, 'bulk_price': '0'}), isNull);
      expect(ProductB2BInfo.fromJson({..._activeB2b, 'bulk_price': 'abc'}), isNull);
      expect(ProductB2BInfo.fromJson('not a map'), isNull);
      expect(ProductB2BInfo.fromJson(42), isNull);
    });

    test('missing optional fields are simply omitted', () {
      final info = ProductB2BInfo.fromJson({'is_active': true, 'min_order_qty': 25, 'bulk_price': 250});
      expect(info, isNotNull);
      expect(info!.productionDays, isNull);
      expect(info.availableQty, isNull);
    });
  });

  group('ProductB2BSection', () {
    Future<void> pump(WidgetTester tester, ProductB2BInfo info, {double width = 400}) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ProductB2BSection(info: info),
          ),
        ),
      ));
    }

    testWidgets('shows bulk price, minimum order, production and bulk supply', (tester) async {
      await pump(tester, ProductB2BInfo.fromJson(_activeB2b)!);
      expect(find.text('Bulk / Wholesale Available'), findsOneWidget);
      expect(find.text('₹250 / piece'), findsOneWidget);
      expect(find.text('25 pieces'), findsOneWidget);
      expect(find.text('15 days'), findsOneWidget);
      expect(find.text('Available for bulk'), findsOneWidget);
      expect(find.text('200 pieces'), findsOneWidget);
      expect(find.textContaining('Stock'), findsNothing); // never labelled as retail stock
    });

    testWidgets('the "coming soon" note is replaced by the Bulk Order button', (tester) async {
      await pump(tester, ProductB2BInfo.fromJson(_activeB2b)!);
      expect(find.textContaining('coming soon'), findsNothing);
      expect(find.text('Bulk Order / थोक में ऑर्डर करें'), findsOneWidget);
      expect(find.byKey(const Key('bulk-order-button')), findsOneWidget);
    });

    group('Bulk Order panel (UI only)', () {
      Future<void> open(WidgetTester tester, ProductB2BInfo info) async {
        await pump(tester, info);
        await tester.tap(find.byKey(const Key('bulk-order-button')));
        await tester.pumpAndSettle();
      }

      String total(WidgetTester tester) => tester.widget<Text>(find.byKey(const Key('bulk-total'))).data!;
      Future<void> enter(WidgetTester tester, String qty) async {
        await tester.enterText(find.byKey(const Key('bulk-quantity')), qty);
        await tester.pump();
      }

      testWidgets('shows the product\'s own minimum, bulk price and estimate', (tester) async {
        // Product values, not the screenshot's: min 25, ₹250, 200 available.
        await open(tester, ProductB2BInfo.fromJson(_activeB2b)!);
        final sheet = find.byType(BottomSheet);
        expect(find.descendant(of: sheet, matching: find.text('₹250 / piece')), findsOneWidget);
        expect(find.descendant(of: sheet, matching: find.text('25 pieces')), findsOneWidget);
        // Starts at the minimum: 25 × ₹250.
        expect(tester.widget<TextField>(find.byKey(const Key('bulk-quantity'))).controller!.text, '25');
        expect(total(tester), '₹6250');

        await enter(tester, '40');
        expect(total(tester), '₹10000'); // 40 × 250
        expect(find.text('40 × ₹250'), findsOneWidget);
        expect(find.byKey(const Key('bulk-quantity-error')), findsNothing);

        // +/- step by one piece.
        await tester.tap(find.byTooltip('More pieces'));
        await tester.pump();
        expect(total(tester), '₹10250'); // 41 × 250
      });

      testWidgets('below the minimum: a clear message, no total', (tester) async {
        await open(tester, ProductB2BInfo.fromJson(_activeB2b)!);
        await enter(tester, '10');
        expect(find.textContaining('Minimum bulk order is 25 pieces'), findsOneWidget);
        expect(total(tester), '—');
        await tester.tap(find.byTooltip('Fewer pieces'));
        await tester.pump();
        expect(find.byKey(const Key('bulk-quantity-error')), findsOneWidget);
      });

      testWidgets('more than the available bulk quantity: a clear message, no total', (tester) async {
        await open(tester, ProductB2BInfo.fromJson(_activeB2b)!);
        await enter(tester, '201');
        expect(find.textContaining('Only 200 pieces available for bulk'), findsOneWidget);
        expect(total(tester), '—');
        await enter(tester, '200');
        expect(find.byKey(const Key('bulk-quantity-error')), findsNothing);
        expect(total(tester), '₹50000');
      });

      testWidgets('no available quantity known: only the minimum applies', (tester) async {
        await open(tester, const ProductB2BInfo(minOrderQty: 10, bulkPrice: 99.5));
        await enter(tester, '5000');
        expect(find.byKey(const Key('bulk-quantity-error')), findsNothing);
        expect(total(tester), '₹497500');
      });

      testWidgets('Cancel returns to the product; nothing is ordered or confirmed', (tester) async {
        await open(tester, ProductB2BInfo.fromJson(_activeB2b)!);
        // No order action of any kind in the panel: only Cancel.
        final sheet = find.byType(BottomSheet);
        expect(find.descendant(of: sheet, matching: find.byType(ElevatedButton)), findsNothing);
        expect(find.descendant(of: sheet, matching: find.textContaining('Place')), findsNothing);
        expect(find.descendant(of: sheet, matching: find.textContaining('confirm')), findsNothing);

        await tester.tap(find.byKey(const Key('bulk-cancel')));
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        expect(find.text('Bulk / Wholesale Available'), findsOneWidget);
        expect(find.textContaining('submitted'), findsNothing);
      });

      testWidgets('fits a narrow phone without overflow', (tester) async {
        await pump(tester, ProductB2BInfo.fromJson(_activeB2b)!, width: 320);
        await tester.tap(find.byKey(const Key('bulk-order-button')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets('optional rows hidden when absent', (tester) async {
      await pump(tester, const ProductB2BInfo(minOrderQty: 25, bulkPrice: 250));
      expect(find.text('Production time'), findsNothing);
      expect(find.text('Available for bulk'), findsNothing);
      expect(find.text('₹250 / piece'), findsOneWidget);
    });

    testWidgets('fits a narrow phone without overflow', (tester) async {
      await pump(tester, ProductB2BInfo.fromJson(_activeB2b)!, width: 320);
      expect(tester.takeException(), isNull);
    });
  });

  test('price formatting: whole rupees without decimals, real paise kept', () {
    expect(ProductB2BSection.formatRupees(250), '₹250');
    expect(ProductB2BSection.formatRupees(251.5), '₹251.50');
  });
}
