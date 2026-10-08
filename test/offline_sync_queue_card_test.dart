// "ऑफलाइन में सहेजे गए उत्पाद" (UI preview of offline-first + auto-sync):
// four static demo products, each saved locally and waiting to sync, shown
// on मेरी कार्यशाला right under "आपकी कला बढ़ रही है!!".
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/widgets/offline_sync_queue_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _names = ['बाँस की टोकरी', 'मिट्टी का दीपक', 'हाथ से बुना दुपट्टा', 'लकड़ी की सजावटी वस्तु'];

Future<void> _pumpCard(WidgetTester tester, {double width = 360}) async {
  tester.view.physicalSize = Size(width * 3, 2400);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const MaterialApp(
    home: Scaffold(
      body: Padding(
        padding: EdgeInsets.symmetric(horizontal: 20),
        child: OfflineSyncQueueCard(),
      ),
    ),
  ));
}

void main() {
  testWidgets('Hindi title, four saved products and the auto-publish message', (tester) async {
    await _pumpCard(tester);
    expect(find.text('ऑफलाइन में सहेजे गए उत्पाद'), findsOneWidget);
    expect(find.text('4'), findsOneWidget); // count badge
    for (final name in _names) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
    // Every product shows both statuses.
    expect(find.text('फ़ोन में सहेजा गया'), findsNWidgets(4));
    expect(find.text('सिंक होने की प्रतीक्षा में'), findsNWidgets(4));
    expect(find.text('इंटरनेट आने पर अपने-आप प्रकाशित होंगे'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the products sit in one horizontal row', (tester) async {
    await _pumpCard(tester);
    final tops = [for (var i = 0; i < 4; i++) tester.getTopLeft(find.byKey(Key('offline-queue-item-$i')))];
    for (var i = 1; i < 4; i++) {
      expect(tops[i].dy, tops[0].dy);
      expect(tops[i].dx, greaterThan(tops[i - 1].dx));
    }
    expect(
      find.ancestor(of: find.byKey(const Key('offline-queue-item-0')), matching: find.byType(SingleChildScrollView)),
      findsOneWidget,
    );
  });

  testWidgets('tiles do nothing when tapped (no buttons, no navigation)', (tester) async {
    await _pumpCard(tester);
    final card = find.byKey(const Key('offline-sync-queue'));
    for (final type in [InkWell, GestureDetector, ElevatedButton, TextButton, IconButton]) {
      expect(find.descendant(of: card, matching: find.byType(type)), findsNothing, reason: '$type');
    }
    await tester.tap(find.byKey(const Key('offline-queue-item-0')));
    await tester.pumpAndSettle();
    expect(find.byType(OfflineSyncQueueCard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fits a small phone (320dp) without overflow', (tester) async {
    await _pumpCard(tester, width: 320);
    expect(tester.takeException(), isNull);
  });

  testWidgets('on मेरी कार्यशाला: a collapsed bar at the top that rolls open, before the metric cards', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/orders/') || path.endsWith('/products/')) return http.Response(jsonEncode([]), 200);
      return http.Response('unavailable', 503);
    });
    final appState =
        http.runWithClient(() => AppState(initialArtisanLanguage: ArtisanLanguage.hi), () => client);
    await http.runWithClient(() async {
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const MaterialApp(home: ArtisanDashboardScreen()),
      ));
      await tester.pump();
      await tester.pump();
    }, () => client);

    // Collapsed by default: only the bar (offline icon + title) shows.
    final panel = find.byKey(const Key('offline-queue-panel'));
    final crossFade = find.descendant(of: panel, matching: find.byType(AnimatedCrossFade));
    expect(tester.widget<AnimatedCrossFade>(crossFade).crossFadeState, CrossFadeState.showFirst);
    expect(find.byIcon(Icons.cloud_off_rounded), findsOneWidget);
    expect(tester.getBottomLeft(panel).dy, lessThan(tester.getTopLeft(find.text('कुल उत्पाद')).dy));

    // A tap rolls the existing card open, still above the metric cards.
    await tester.tap(find.byIcon(Icons.cloud_off_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<AnimatedCrossFade>(crossFade).crossFadeState, CrossFadeState.showSecond);
    final card = find.byKey(const Key('offline-sync-queue'));
    expect(card, findsOneWidget);
    expect(tester.getBottomLeft(card).dy, lessThan(tester.getTopLeft(find.text('कुल उत्पाद')).dy));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 31));
  });
}
