// The artisan string table is wired through the shared widgets as an
// optional override: artisan screens can swap their text, while customer
// screens (which pass nothing) keep their existing English text.
import 'dart:convert';

import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/models/order_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:artisanx/widgets/craft_floating_buttons.dart';
import 'package:artisanx/widgets/custom_navbar.dart';
import 'package:artisanx/widgets/status_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// Every string is its own key, e.g. «navDashboard» — so a test sees exactly
/// which table entry reached the screen.
class _MarkerStrings extends ArtisanStrings {
  const _MarkerStrings();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString(); // Symbol("navDashboard")
    return '«${name.substring(8, name.length - 2)}»';
  }
}

const _markers = _MarkerStrings();

Finder _semanticsLabel(String label) =>
    find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

Widget _withAppState(Widget child) {
  final appState = http.runWithClient(
    () => AppState(),
    () => MockClient((_) async => http.Response(jsonEncode([]), 200)),
  );
  return ChangeNotifierProvider<AppState>.value(value: appState, child: child);
}

void main() {
  testWidgets('without an AppState above, the English table is used', (tester) async {
    late ArtisanStrings resolved;
    await tester.pumpWidget(_host(Builder(builder: (context) {
      resolved = ArtisanStrings.of(context);
      return const SizedBox();
    })));
    expect(resolved, same(ArtisanStrings.en));
  });

  testWidgets('English table matches the existing artisan labels', (tester) async {
    const en = ArtisanStrings.en;
    expect(en.dashboardTitle, 'My Workshop');
    expect(en.dashboardGreeting('Asha'), 'Namaste, Asha');
    expect(en.speakProductDetails, 'Speak product details');
    expect(en.categoryLabel('Pottery'), 'Pottery'); // a value is shown as-is
    expect(en.pricingBasis('fair_price', marginPercent: 20), 'Based on your cost + 20% skill margin');
    expect(en.priceChangedFromSuggested('₹710'), 'You changed this price (suggested: ₹710)');
  });

  group('CustomBottomNavBar', () {
    testWidgets('artisan items use the given strings', (tester) async {
      await tester.pumpWidget(_host(CustomBottomNavBar(
        currentIndex: 0,
        onTap: (_) {},
        isArtisan: true,
        strings: _markers,
      )));
      for (final key in ['navDashboard', 'navProducts', 'navAdd', 'navOrders', 'navProfile']) {
        expect(find.text('«$key»'), findsOneWidget);
      }
    });

    testWidgets('artisan items without strings keep the existing English', (tester) async {
      await tester.pumpWidget(_host(CustomBottomNavBar(currentIndex: 0, onTap: (_) {}, isArtisan: true)));
      for (final label in ['Dashboard', 'Products', 'Add', 'Orders', 'Profile']) {
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('customer items never use artisan strings', (tester) async {
      await tester.pumpWidget(_host(CustomBottomNavBar(currentIndex: 0, onTap: (_) {}, strings: _markers)));
      for (final label in ['Home', 'Search', 'Cart', 'Orders', 'Profile']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.textContaining('«'), findsNothing);
    });
  });

  group('CraftFloatingButtons', () {
    testWidgets('without strings (customer screens) keeps the existing English', (tester) async {
      await tester.pumpWidget(_withAppState(_host(const CraftFloatingButtons())));
      expect(find.text('KalaSathi AI'), findsOneWidget);
      expect(find.text('Voice Assistant'), findsOneWidget);
      expect(_semanticsLabel('Open KalaSathi AI Voice Assistant'), findsOneWidget);

      await tester.tap(find.text('KalaSathi AI'));
      // The KalaSathi screen's glow never stops: never pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // route transition
      expect(find.byType(KalaSathiAssistantScreen), findsOneWidget);
      expect(find.text('KalaSathi'), findsOneWidget);
      expect(find.text('Tap mic to speak in any Indian language'), findsOneWidget);
    });

    testWidgets('with artisan strings, passes them on to the KalaSathi screen', (tester) async {
      await tester.pumpWidget(_withAppState(_host(const CraftFloatingButtons(strings: _markers))));
      expect(find.text('«kalaSathiButtonTitle»'), findsOneWidget);
      expect(find.text('«kalaSathiButtonSubtitle»'), findsOneWidget);
      expect(_semanticsLabel('«kalaSathiButtonSemantics»'), findsOneWidget);

      await tester.tap(find.text('«kalaSathiButtonTitle»'));
      // The KalaSathi screen's glow never stops: never pumpAndSettle.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // route transition
      expect(find.text('«kalaSathiTitle»'), findsOneWidget);
      expect(find.text('«kalaSathiStatusIdle»'), findsOneWidget);
      expect(find.text('«kalaSathiGreeting»'), findsOneWidget);
      expect(find.byTooltip('«kalaSathiPlayReplyTooltip»'), findsOneWidget);
    });
  });

  testWidgets('StatusBadge shows the table labels (English by default)', (tester) async {
    await tester.pumpWidget(_host(const Column(children: [
      StatusBadge(status: OrderStatus.readyToShip),
      StatusBadge(status: OrderStatus.processing),
      StatusBadge(status: OrderStatus.delivered),
      StatusBadge(status: OrderStatus.pending),
    ])));
    for (final label in ['Ready to ship', 'Processing', 'Delivered', 'Pending']) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.pumpWidget(_host(const StatusBadge(status: OrderStatus.delivered, strings: _markers)));
    expect(find.text('«statusDelivered»'), findsOneWidget);
  });
}
