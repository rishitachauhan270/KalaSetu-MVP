// Artisan dashboard "हाल के ऑर्डर": the orders the backend returns are shown
// (product photo from the catalogue, buyer, quantity, total, status), with
// Hindi labels. The fake backend answers exactly like the real one,
// including `total_price` as a decimal string ("3540.00").
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/models/order_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/widgets/narration_roll_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// The artisan's real orders, as `GET /api/orders/` returns them.
const List<Map<String, Object?>> _orders = [
  {
    'id': 4, 'user_id': 1, 'product_id': 42, 'quantity': 3, 'total_price': '3540.00',
    'status': 'processing', 'created_at': '2026-09-30T18:40:27.666629Z',
    'product_name': 'Beautiful Blue Vase', 'artisan_name': 'Asha Devi',
    'order_code': '#AX1044', 'customer_name': 'Asha Devi',
  },
  {
    'id': 3, 'user_id': 2, 'product_id': 8, 'quantity': 1, 'total_price': '1499.00',
    'status': 'processing', 'created_at': '2026-09-26T14:37:26.884117Z',
    'product_name': 'Indigo Glaze Serving Bowl', 'artisan_name': 'Asha Devi',
    'order_code': '#AX1043', 'customer_name': 'Meera Shah',
  },
  {
    'id': 2, 'user_id': 2, 'product_id': 2, 'quantity': 1, 'total_price': '1290.00',
    'status': 'ready_to_ship', 'created_at': '2026-09-20T06:52:36.197287Z',
    'product_name': 'Moonj Storage Basket', 'artisan_name': 'Asha Devi',
    'order_code': '#AX1042', 'customer_name': 'Meera Shah',
  },
];

/// Catalogue entries for two of the ordered products (42 has no listing).
const List<Map<String, Object?>> _products = [
  {'id': 8, 'name': 'Indigo Glaze Serving Bowl', 'price': '1499.00', 'category': 'Pottery',
   'stock': 10, 'image_url': '/uploads/products/8/bowl.jpg'},
  {'id': 2, 'name': 'Moonj Storage Basket', 'price': '1290.00', 'category': 'Baskets',
   'stock': 10, 'image_url': '/uploads/products/2/basket.jpg'},
];

MockClient _backend({List<Map<String, Object?>> orders = _orders}) => MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/orders/')) return http.Response(jsonEncode(orders), 200);
      if (path.endsWith('/products/')) return http.Response(jsonEncode(_products), 200);
      return http.Response('unavailable', 503); // e.g. /artisan/stats
    });

Future<void> _pumpDashboard(
  WidgetTester tester, {
  ArtisanLanguage language = ArtisanLanguage.hi,
  List<Map<String, Object?>> orders = _orders,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final client = _backend(orders: orders);
  final appState = http.runWithClient(() => AppState(initialArtisanLanguage: language), () => client);
  await http.runWithClient(() async {
    await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: appState,
      child: const MaterialApp(home: ArtisanDashboardScreen()),
    ));
    await tester.pump();
    await tester.pump();
  }, () => client);
}

/// "हाल के ऑर्डर" starts as a collapsed bar: a tap rolls it open.
Future<void> _openRecentOrders(WidgetTester tester, String title) async {
  final bar = find.widgetWithText(RollPanelBar, title);
  await tester.ensureVisible(bar);
  await tester.tap(bar);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

void main() {
  group('OrderModel.fromJson', () {
    test('reads total_price sent as a decimal string, as the backend does', () {
      expect(OrderModel.fromJson({..._orders.first}).totalPrice, 3540.0);
    });

    test('still reads a numeric total_price', () {
      expect(OrderModel.fromJson({..._orders.first, 'total_price': 650}).totalPrice, 650.0);
    });

    test('reads the buyer, which is optional', () {
      expect(OrderModel.fromJson({..._orders[1]}).customerName, 'Meera Shah');
      final withoutBuyer = Map<String, dynamic>.from(_orders[1])..remove('customer_name');
      expect(OrderModel.fromJson(withoutBuyer).customerName, isNull);
    });
  });

  group('artisan dashboard, Hindi', () {
    testWidgets('shows the real orders instead of the empty state', (tester) async {
      await _pumpDashboard(tester);
      await _openRecentOrders(tester, 'हाल के ऑर्डर');

      expect(find.text('हाल के ऑर्डर'), findsWidgets); // bar + open header
      expect(find.text('कोई ऑर्डर नहीं मिला।'), findsNothing);

      // Existing product names, exactly as stored.
      expect(find.text('Beautiful Blue Vase'), findsOneWidget);
      expect(find.text('Indigo Glaze Serving Bowl'), findsOneWidget);
      expect(find.text('Moonj Storage Basket'), findsOneWidget);

      // Buyer + quantity; the order code / total line is no longer shown.
      expect(find.text('ग्राहक: Asha Devi • मात्रा: 3'), findsOneWidget);
      expect(find.text('ग्राहक: Meera Shah • मात्रा: 1'), findsNWidgets(2));
      expect(find.textContaining('#AX104'), findsNothing);
      expect(find.textContaining('₹3540'), findsNothing);
      expect(find.textContaining('₹1499'), findsNothing);
      expect(find.textContaining('₹1290'), findsNothing);

      // Status, in Hindi.
      expect(find.text('स्थिति'), findsNWidgets(3));
      expect(find.text('तैयार हो रहा है'), findsNWidgets(2)); // processing
      expect(find.text('भेजने के लिए तैयार'), findsOneWidget); // ready_to_ship
      expect(find.text('Processing'), findsNothing);
      await _drainTimers(tester);
    });

    testWidgets("cards use the product's catalogue photo (none invented)", (tester) async {
      await _pumpDashboard(tester);

      Image thumb(int productId) => tester.widget<Image>(find.byKey(ValueKey('order-thumb-$productId')));
      expect((thumb(8).image as NetworkImage).url, endsWith('/uploads/products/8/bowl.jpg'));
      expect((thumb(2).image as NetworkImage).url, endsWith('/uploads/products/2/basket.jpg'));
      // Product 42 is not in the catalogue: a neutral icon, no stock photo.
      expect(find.byKey(const ValueKey('order-thumb-42')), findsNothing);
      expect(find.byIcon(Icons.inventory_2_outlined), findsWidgets);
      await _drainTimers(tester);
    });

    testWidgets('the empty state still shows when there are no orders', (tester) async {
      await _pumpDashboard(tester, orders: const []);
      expect(find.text('कोई ऑर्डर नहीं मिला।'), findsOneWidget);
      expect(find.text('स्थिति'), findsNothing);
      await _drainTimers(tester);
    });
  });

  testWidgets('artisan dashboard in English uses the English labels', (tester) async {
    await _pumpDashboard(tester, language: ArtisanLanguage.en);
    await _openRecentOrders(tester, 'Recent orders');
    expect(find.text('Recent orders'), findsWidgets); // bar + open header
    expect(find.text('Customer: Meera Shah • Qty: 1'), findsNWidgets(2));
    expect(find.text('Status'), findsNWidgets(3));
    expect(find.text('Processing'), findsNWidgets(2));
    await _drainTimers(tester);
  });

  testWidgets('the customer marketplace stays English with Hindi saved', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final client = _backend();
    final appState = http.runWithClient(() => AppState(initialArtisanLanguage: ArtisanLanguage.hi), () => client);
    await http.runWithClient(() async {
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(home: CustomerHomeScreen()),
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('Featured today'), findsOneWidget);
      expect(find.text('Orders'), findsOneWidget);
      expect(find.text('स्थिति'), findsNothing);
      expect(find.text('ग्राहक: Meera Shah • मात्रा: 1'), findsNothing);
    }, () => client);
    await _drainTimers(tester);
  });
}
