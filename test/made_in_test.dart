import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/customer/product_details_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// What GET /api/products/{id} returns for a product whose artisan said
/// "Shillong, Meghalaya में बनाया गया है" (the backend's `made_in` is the
/// stored canonical origin; `state` is still the app's fixed "Rajasthan").
Map<String, dynamic> _response({String? madeIn}) => {
      'id': 44,
      'name': 'Beautiful Blue Vase',
      'description': 'Handmade blue vase',
      'price': '770.00',
      'category': 'Pottery',
      'stock': 15,
      'state': 'Rajasthan',
      'seller_name': 'Asha',
      'seller_location': 'Rajasthan',
      'image_url': '',
      'material': 'Natural Clay',
      'made_in': ?madeIn,
    };

/// The real customer product page, on a 540×1200 logical screen (wider than a
/// phone because flutter_test's square glyphs are wider than real text). (AppState's
/// startup refresh hits flutter_test's fake HTTP client, which answers 400:
/// no real network call is made.)
Future<void> _pumpDetails(WidgetTester tester, ProductModel product) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider(
    create: (_) => AppState(),
    child: MaterialApp(home: ProductDetailsScreen(product: product)),
  ));
  await tester.pump();
}

void main() {
  test('customer model takes "Made in" from the API response', () {
    expect(ProductModel.fromJson(_response(madeIn: 'Shillong, Meghalaya')).madeIn, 'Shillong, Meghalaya');
    expect(ProductModel.fromJson(_response(madeIn: 'Jaipur, Rajasthan')).madeIn, 'Jaipur, Rajasthan');
    // The seller's state does not override the product origin.
    expect(ProductModel.fromJson(_response(madeIn: 'Shillong, Meghalaya')).state, 'Rajasthan');
  });

  testWidgets('product page shows MADE IN Shillong, Meghalaya — not Rajasthan, India', (tester) async {
    final product = ProductModel.fromJson(_response(madeIn: 'Shillong, Meghalaya'));
    await _pumpDetails(tester, product);

    expect(find.text('MADE IN'), findsOneWidget);
    expect(find.text('Shillong, Meghalaya'), findsOneWidget);
    expect(find.text('Rajasthan, India'), findsNothing);
  });

  testWidgets('legacy product keeps its "<state>, India" Made in', (tester) async {
    final product = ProductModel.fromJson(_response(madeIn: 'Rajasthan, India'));
    await _pumpDetails(tester, product);
    expect(find.text('Rajasthan, India'), findsOneWidget);
  });
}
