import 'dart:async';
import 'dart:convert';

import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/providers/product_search_controller.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/screens/customer/product_details_screen.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

Map<String, dynamic> _json(int id, String name, {num price = 800, String category = 'Pottery'}) => {
      'id': id,
      'name': name,
      'description': '$name, handmade.',
      'price': price.toStringAsFixed(2),
      'category': category,
      'stock': 15,
      'state': 'Rajasthan',
      'seller_name': 'Asha Devi',
      'seller_location': 'Rajasthan',
      'image_url': '',
      'tags': ['#pottery'],
      'material': 'Natural Clay',
      'made_in': 'Jaipur, Rajasthan',
    };

ProductModel _product(int id, String name, {num price = 800, String category = 'Pottery'}) =>
    ProductModel.fromJson(_json(id, name, price: price, category: category));

/// Catalogue served by the mocked GET /api/products/ (AppState's normal load).
final _catalogue = [
  _json(1, 'Catalogue Bowl'),
  _json(2, 'Catalogue Basket', category: 'Baskets'),
];

/// A fake backend search the test completes by hand, in any order.
class _FakeSearch {
  final List<String> queries = [];
  final Map<String, Completer<List<ProductModel>>> pending = {};

  Future<List<ProductModel>> call(String query) {
    queries.add(query);
    return (pending[query] = Completer<List<ProductModel>>()).future;
  }

  void complete(String query, List<ProductModel> products) => pending[query]!.complete(products);
  void fail(String query) => pending[query]!.completeError(Exception('offline'));
}

/// The real customer home screen with a real AppState whose catalogue
/// request is answered by a MockClient — no live backend.
Future<void> _pumpHome(WidgetTester tester, ProductSearcher search) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final mock = MockClient((request) async {
    if (request.url.path == '/api/products/') {
      return http.Response(jsonEncode(_catalogue), 200, headers: {'content-type': 'application/json'});
    }
    return http.Response('[]', 200);
  });
  final appState = http.runWithClient(() => AppState(), () => mock);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: CustomerHomeScreen(searchProducts: search)),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('customer-search-field')), text);
  await tester.pump();
}

Future<void> _settleDebounce(WidgetTester tester) => tester.pump(const Duration(milliseconds: 450));

void main() {
  group('ApiService.searchProducts (HTTP mocked)', () {
    Future<Uri> searched(String query) async {
      late Uri seen;
      final client = MockClient((request) async {
        seen = request.url;
        return http.Response.bytes(utf8.encode(jsonEncode([_json(7, 'नीला फूलदान')])), 200);
      });
      final products = await ApiService.searchProducts(query, client: client);
      expect(products.single.name, 'नीला फूलदान'); // UTF-8 body decoded
      return seen;
    }

    test('2-3, 11-12. calls /api/products/search with q encoded and unchanged', () async {
      for (final query in [
        'traditional products from Jaipur',
        'under ₹500',
        '500 रुपये से कम',
        'जयपुर की पारंपरिक चीज़ें',
        'नीला फूलदान',
        'a&b=c?#%',
      ]) {
        final uri = await searched(query);
        expect(uri.path, '/api/products/search');
        expect(uri.queryParameters, {'q': query}, reason: query); // sent exactly as typed
        expect(uri.query.contains(' '), isFalse, reason: 'raw text concatenated: $query');
        expect(uri.toString(), startsWith(ApiService.baseUrl));
      }
    });

    test('9. HTTP failure throws (the screen turns it into the error state)', () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      expect(ApiService.searchProducts('blue vase', client: client), throwsException);
    });
  });

  group('ProductSearchController', () {
    testWidgets('1, 4. empty query never searches; debounce sends one request', (tester) async {
      final fake = _FakeSearch();
      final controller = ProductSearchController(search: fake.call);
      addTearDown(controller.dispose);
      for (final text in ['', '   ', '\n']) {
        controller.onQueryChanged(text);
      }
      await tester.pump(const Duration(seconds: 1));
      expect(fake.queries, isEmpty);
      expect(controller.status, ProductSearchStatus.idle);

      for (final text in ['b', 'bl', 'blu', 'blue', 'blue ', 'blue v', 'blue va', 'blue vas', 'blue vase']) {
        controller.onQueryChanged(text);
        await tester.pump(const Duration(milliseconds: 100)); // faster than the debounce
      }
      expect(fake.queries, isEmpty);
      expect(controller.status, ProductSearchStatus.loading); // 6. loading during debounce
      await tester.pump(const Duration(milliseconds: 450));
      expect(fake.queries, ['blue vase']); // one request, not nine
      fake.complete('blue vase', [_product(5, 'Blue Vase')]);
      await tester.pump();
      expect(controller.status, ProductSearchStatus.success);
    });

    testWidgets('5. latest query wins when responses arrive out of order', (tester) async {
      final fake = _FakeSearch();
      final controller = ProductSearchController(search: fake.call);
      addTearDown(controller.dispose);
      controller.onQueryChanged('blue');
      await tester.pump(const Duration(milliseconds: 450)); // "blue" is in flight
      controller.onQueryChanged('blue vase');
      await tester.pump(const Duration(milliseconds: 450)); // "blue vase" is in flight
      expect(fake.queries, ['blue', 'blue vase']);

      fake.complete('blue vase', [_product(5, 'Blue Vase')]);
      await tester.pump();
      fake.complete('blue', [_product(9, 'Blue Bowl'), _product(10, 'Blue Mug')]); // late + stale
      await tester.pump();
      expect(controller.query, 'blue vase');
      expect(controller.results.map((p) => p.id), [5]);

      // A stale ERROR is ignored too.
      controller.onQueryChanged('jaipur');
      await tester.pump(const Duration(milliseconds: 450));
      controller.onQueryChanged('jaipur vase');
      await tester.pump(const Duration(milliseconds: 450));
      fake.complete('jaipur vase', [_product(3, 'Jaipur Vase')]);
      fake.fail('jaipur');
      await tester.pump();
      expect(controller.status, ProductSearchStatus.success);
    });

    testWidgets('responses after clear or dispose are dropped', (tester) async {
      final fake = _FakeSearch();
      final controller = ProductSearchController(search: fake.call);
      controller.onQueryChanged('vase');
      await tester.pump(const Duration(milliseconds: 450));
      controller.clear();
      fake.complete('vase', [_product(1, 'Vase')]);
      await tester.pump();
      expect(controller.status, ProductSearchStatus.idle);
      expect(controller.results, isEmpty);

      controller.onQueryChanged('bowl');
      await tester.pump(const Duration(milliseconds: 450));
      controller.dispose();
      fake.complete('bowl', [_product(2, 'Bowl')]); // no notify-after-dispose error
      await tester.pump();
    });
  });

  group('Customer home screen', () {
    testWidgets('6-7, 14. loading, then backend results in the existing cards', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      expect(find.text('Catalogue Bowl'), findsOneWidget); // normal catalogue first

      await _type(tester, 'something traditional from Jaipur');
      expect(find.byKey(const Key('search-loading')), findsOneWidget);
      expect(find.text('Search results'), findsOneWidget);
      await _settleDebounce(tester);
      expect(fake.queries, ['something traditional from Jaipur']);
      expect(find.byKey(const Key('search-loading')), findsOneWidget);

      fake.complete('something traditional from Jaipur',
          [_product(44, 'Jaipur Blue Vase', price: 770), _product(45, 'Sanganer Bowl', price: 500)]);
      await tester.pump();
      expect(find.byKey(const Key('search-results')), findsOneWidget);
      expect(find.text('Jaipur Blue Vase'), findsOneWidget);
      expect(find.text('Sanganer Bowl'), findsOneWidget);
      expect(find.text('Catalogue Bowl'), findsNothing); // catalogue replaced while searching
      // Existing card content: price, seller • location.
      expect(find.text('₹770'), findsOneWidget);
      expect(find.text('Asha • Rajasthan'), findsNWidgets(2));
    });

    testWidgets('13. tapping a search result opens the existing product details', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      await _type(tester, 'blue vase');
      await _settleDebounce(tester);
      fake.complete('blue vase', [_product(44, 'Jaipur Blue Vase')]);
      await tester.pump();
      await tester.tap(find.text('Jaipur Blue Vase'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600)); // route transition (the page animates forever)
      expect(find.byType(ProductDetailsScreen), findsOneWidget);
      expect(tester.widget<ProductDetailsScreen>(find.byType(ProductDetailsScreen)).product.id, 44);
    });

    testWidgets('8. empty response shows "No products found" — never unrelated products', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      await _type(tester, 'laptop charger');
      await _settleDebounce(tester);
      fake.complete('laptop charger', []);
      await tester.pump();
      expect(find.byKey(const Key('search-empty')), findsOneWidget);
      expect(find.text('No products found'), findsOneWidget);
      expect(find.text('Catalogue Bowl'), findsNothing);
      await tester.tap(find.text('Clear search'));
      await tester.pump();
      expect(find.text('Catalogue Bowl'), findsOneWidget);
    });

    testWidgets('9. failure shows a safe error state; Retry searches again', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      await _type(tester, 'blue vase');
      await _settleDebounce(tester);
      fake.fail('blue vase');
      await tester.pump();
      expect(find.byKey(const Key('search-error')), findsOneWidget);
      expect(find.text("Couldn't search right now"), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(fake.queries, ['blue vase', 'blue vase']);
      fake.complete('blue vase', [_product(44, 'Jaipur Blue Vase')]);
      await tester.pump();
      expect(find.text('Jaipur Blue Vase'), findsOneWidget);
    });

    testWidgets('10. clearing the field returns to the catalogue without a request', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      await _type(tester, 'blue vase');
      await _settleDebounce(tester);
      fake.complete('blue vase', [_product(44, 'Jaipur Blue Vase')]);
      await tester.pump();

      await tester.tap(find.byKey(const Key('customer-search-clear')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Featured today'), findsOneWidget);
      expect(find.text('Catalogue Bowl'), findsOneWidget);
      expect(find.text('Jaipur Blue Vase'), findsNothing);
      // Deleting the text by hand works the same way.
      await _type(tester, 'bowl');
      await _type(tester, '');
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Catalogue Bowl'), findsOneWidget);
      expect(fake.queries, ['blue vase']); // no request for '' (and 'bowl' was debounced away)
    });

    testWidgets('11-12. Hindi and price text reach the backend exactly as typed', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      for (final query in ['500 रुपये से कम', 'under ₹500', 'नीला फूलदान']) {
        await _type(tester, query);
        await _settleDebounce(tester);
        fake.complete(query, []);
        await tester.pump();
      }
      expect(fake.queries, ['500 रुपये से कम', 'under ₹500', 'नीला फूलदान']);
    });

    testWidgets('keyboard search action searches immediately; category chips still apply', (tester) async {
      final fake = _FakeSearch();
      await _pumpHome(tester, fake.call);
      await _type(tester, 'handmade');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(fake.queries, ['handmade']); // no debounce wait
      fake.complete('handmade', [_product(1, 'Clay Bowl'), _product(2, 'Grass Basket', category: 'Baskets')]);
      await tester.pump();
      await tester.tap(find.text('Baskets'));
      await tester.pump();
      expect(find.text('Grass Basket'), findsOneWidget);
      expect(find.text('Clay Bowl'), findsNothing);
      await tester.pump(const Duration(seconds: 1)); // the debounce timer the typing started
    });
  });
}
