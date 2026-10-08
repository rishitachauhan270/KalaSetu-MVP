// Regression: a product published WITH a confirmed B2B listing must show the
// customer "Bulk / Wholesale Available" card in the same app session.
//
// The listing is attached AFTER the product is created (a separate request),
// while AppState already holds the freshly created product — without b2b.
// The customer view opened from the artisan dashboard reads that in-memory
// list, so the card was missing until the next full fetch (app restart or
// login). AppState.refreshProduct() now re-reads that one product.
//
// Real AppState.publishProduct, B2BPublishService, ApiService and the real
// customer ProductDetailsScreen; only HTTP is faked, answering like the API.
import 'dart:convert';

import 'package:artisanx/models/b2b_listing_model.dart';
import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/customer/product_details_screen.dart';
import 'package:artisanx/services/b2b_publish_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _id = 77;

/// The values from the older working screenshot.
const _draft = B2BListingDraft(availableQty: 200, minOrderQty: 15, productionDays: 15, bulkPrice: 1180);

Map<String, dynamic> _productJson({Map<String, dynamic>? b2b}) => {
      'id': _id,
      'name': 'Beautiful blue earthen vase',
      'description': 'Handmade blue vase',
      'price': '1180.00',
      'category': 'Pottery',
      'stock': 10,
      'seller_id': 1,
      'seller_name': 'Asha',
      'image_url': '',
      'made_in': 'Jaipur, Rajasthan',
      'b2b': b2b,
    };

/// Answers like the real API: creating the product returns it without b2b;
/// POST /products/{id}/b2b saves the listing; GET /products/{id} then
/// returns the public b2b object (exactly the shape of product 42/47).
class _Backend {
  Map<String, dynamic>? savedListing;
  bool detailFails = false;
  final List<String> requests = [];

  MockClient get client => MockClient((request) async {
        final path = request.url.path;
        requests.add('${request.method} $path');
        if (request.method == 'POST' && path.endsWith('/products/')) {
          return _json(_productJson(), 201);
        }
        if (request.method == 'POST' && path.endsWith('/products/$_id/b2b')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          savedListing = {
            'is_active': true,
            'available_qty': body['available_qty'],
            'min_order_qty': body['min_order_qty'],
            'production_days': body['production_days'],
            // The app sends money as a string, like the real API expects.
            'bulk_price': double.parse('${body['bulk_price']}').toStringAsFixed(2),
          };
          return _json({'id': 1, 'product_id': _id, ...body, 'is_active': true}, 200);
        }
        if (request.method == 'GET' && path.endsWith('/products/$_id')) {
          if (detailFails) return http.Response('down', 503);
          return _json(_productJson(b2b: savedListing), 200);
        }
        if (path.endsWith('/products/') || path.endsWith('/orders/')) return _json([], 200);
        return http.Response('unavailable', 503);
      });

  static http.Response _json(Object body, int status) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}

ProductModel _newProduct() => ProductModel(
      id: 0,
      name: 'Beautiful blue earthen vase',
      description: 'Handmade blue vase',
      price: 1180,
      category: 'Pottery',
      stock: 10,
      state: 'Rajasthan',
      sellerId: 1,
      sellerName: 'Asha',
      sellerLocation: 'Jaipur',
      imageUrl: '', // no media upload in this test
    );

ProductModel _stored(AppState s) => s.allProducts.firstWhere((p) => p.id == _id);

Future<void> _pumpDetails(WidgetTester tester, AppState appState) async {
  tester.view.physicalSize = const Size(1080, 2600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: ProductDetailsScreen(product: _stored(appState))),
  ));
  await tester.pump();
}

void main() {
  testWidgets('B2B confirmed during Create with AI: the customer card shows in the same session',
      (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      final appState = AppState();
      await tester.runAsync(() async {
        // 1. The existing publish flow: product first...
        await appState.publishProduct(_newProduct());
        // ...the stored copy has no b2b yet (the bug's starting point).
        expect(_stored(appState).b2b, isNull);

        // 2. ...then the confirmed voice B2B values are attached (real service).
        final result = await B2BPublishService.createForProduct(_id, _draft);
        expect(result.succeeded, isTrue);
        expect(backend.savedListing, {
          'is_active': true, 'available_qty': 200, 'min_order_qty': 15,
          'production_days': 15, 'bulk_price': '1180.00',
        });

        // 3. The fix: the one product is re-read.
        await appState.refreshProduct(_id);
      });

      final b2b = _stored(appState).b2b;
      expect(b2b, isNotNull);
      expect((b2b!.bulkPrice, b2b.minOrderQty, b2b.productionDays, b2b.availableQty),
          (1180.0, 15, 15, 200));

      // 4. The existing customer card shows exactly the screenshot's values.
      await _pumpDetails(tester, appState);
      expect(find.text('Bulk / Wholesale Available'), findsOneWidget);
      expect(find.text('₹1180 / piece'), findsOneWidget);
      expect(find.text('15 pieces'), findsOneWidget);
      expect(find.text('15 days'), findsOneWidget);
      expect(find.text('200 pieces'), findsOneWidget);
      // The "coming soon" note became the Bulk Order button.
      expect(find.textContaining('coming soon'), findsNothing);
      expect(find.text('Bulk Order / थोक में ऑर्डर करें'), findsOneWidget);
      // Retail price/stock are untouched.
      expect(_stored(appState).price, 1180);
      expect(_stored(appState).stock, 10);
    }, () => backend.client);
  });

  testWidgets('a product published without B2B shows no B2B card', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      final appState = AppState();
      await tester.runAsync(() async {
        await appState.publishProduct(_newProduct());
        await appState.refreshProduct(_id); // even if re-read: still no listing
      });
      expect(_stored(appState).b2b, isNull);
      await _pumpDetails(tester, appState);
      expect(find.text('Bulk / Wholesale Available'), findsNothing);
    }, () => backend.client);
  });

  testWidgets('a failed re-read keeps the published product (never empties the list)', (tester) async {
    final backend = _Backend()..detailFails = true;
    await http.runWithClient(() async {
      final appState = AppState();
      await tester.runAsync(() async {
        await appState.publishProduct(_newProduct());
        await B2BPublishService.createForProduct(_id, _draft);
        await appState.refreshProduct(_id);
      });
      expect(appState.allProducts.map((p) => p.id), contains(_id));
      expect(_stored(appState).name, 'Beautiful blue earthen vase');
    }, () => backend.client);
  });
}
