// Roll panels: sections that start as a compact bar, roll open on a tap or
// while the narration (the real FlutterTtsKalaSathiSpeaker, driven by the
// engine's word-progress events) talks about them, and roll closed after.

import 'dart:async';
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_narration.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/ai_product_upload_screen.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/widgets/narration_highlight.dart';
import 'package:artisanx/widgets/narration_roll_panel.dart';
import 'package:artisanx/widgets/narration_speaker_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

bool _isOpen(WidgetTester tester, String panelKey) {
  final crossFade = find.descendant(
    of: find.byKey(Key(panelKey)),
    matching: find.byType(AnimatedCrossFade),
  );
  return tester.widget<AnimatedCrossFade>(crossFade).crossFadeState == CrossFadeState.showSecond;
}

Future<void> _roll(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(NarrationRollPanel.rollDuration + const Duration(milliseconds: 50));
}

// ------------------------------------------------- flutter_tts channel stub

const _ttsChannel = MethodChannel('flutter_tts');
final List<String> _ttsSpoken = [];
Completer<int>? _ttsSpeech;

void _mockTts() {
  _ttsSpoken.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_ttsChannel, (call) async {
    if (call.method == 'speak') {
      _ttsSpoken.add(call.arguments as String);
      _ttsSpeech = Completer<int>();
      return _ttsSpeech!.future;
    }
    if (call.method == 'stop') _ttsFinish(0);
    return 1;
  });
}

void _ttsFinish([int result = 1]) {
  final speech = _ttsSpeech;
  if (speech != null && !speech.isCompleted) speech.complete(result);
}

/// The engine reporting that it starts the word at the offset of [phrase].
Future<void> _ttsReaches(WidgetTester tester, String phrase) async {
  final text = _ttsSpoken.last;
  final offset = text.indexOf(phrase);
  expect(offset, isNonNegative, reason: 'narration contains "$phrase"');
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    'flutter_tts',
    const StandardMethodCodec().encodeMethodCall(MethodCall('speak.onProgress', {
      'text': text,
      'start': '$offset',
      'end': '${offset + 1}',
      'word': text.substring(offset, offset + 1),
    })),
    (_) {},
  );
  await _roll(tester);
}

// ---------------------------------------------------------------- backend

Map<String, Object?> _order(int id, String product, String customer) => {
      'id': id, 'product_id': id, 'customer_id': 50, 'quantity': 2, 'total_price': '600.00',
      'status': 'processing', 'created_at': '2026-09-30T18:40:27Z', 'product_name': product,
      'artisan_name': 'Rishita', 'order_code': '#AX${1040 + id}', 'customer_name': customer,
    };

MockClient get _backend => MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/orders/')) {
        return http.Response(
          jsonEncode([_order(7, 'Terracotta Diya Set', 'Ravi Kumar'), _order(6, 'Bamboo Basket', 'Pooja')]),
          200,
        );
      }
      if (path.endsWith('/products/')) return http.Response('[]', 200);
      return http.Response('unavailable', 503);
    });

Future<void> _pump(WidgetTester tester, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final appState = http.runWithClient(
    () => AppState(initialArtisanLanguage: ArtisanLanguage.hi),
    () => _backend,
  );
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: home),
  ));
  await tester.pump();
  await tester.pump();
}

Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

void main() {
  tearDown(() => NarrationHighlight.active.value = const {});

  // ================================================== the panel itself

  group('NarrationRollPanel', () {
    Future<void> pumpPanel(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NarrationRollPanel(
            key: const Key('panel'),
            narrates: (id) => id == 'section',
            collapsed: (toggle) => RollPanelBar(icon: Icons.inbox, title: 'BAR', onTap: toggle),
            expanded: (toggle) => GestureDetector(onTap: toggle, child: const Text('CONTENT')),
          ),
        ),
      ));
    }

    testWidgets('starts collapsed; a tap rolls it open, another rolls it closed', (tester) async {
      await pumpPanel(tester);
      expect(_isOpen(tester, 'panel'), isFalse);

      await tester.tap(find.text('BAR'));
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isTrue);

      await tester.tap(find.text('CONTENT'));
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isFalse);
    });

    testWidgets('opens while the narration speaks about it, closes when it moves on', (tester) async {
      await pumpPanel(tester);

      NarrationHighlight.active.value = {'other'};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isFalse);

      NarrationHighlight.active.value = {'section'};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isTrue);

      NarrationHighlight.active.value = {'other'};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isFalse);
    });

    testWidgets('opened by hand: stays open after the narration moves on', (tester) async {
      await pumpPanel(tester);
      await tester.tap(find.text('BAR'));
      await _roll(tester);

      NarrationHighlight.active.value = {'section'};
      await _roll(tester);
      NarrationHighlight.active.value = const {};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isTrue);
    });

    testWidgets('closed by hand during the narration: stays closed until the next time', (tester) async {
      await pumpPanel(tester);
      NarrationHighlight.active.value = {'section'};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isTrue);

      await tester.tap(find.text('CONTENT'));
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isFalse);

      NarrationHighlight.active.value = const {};
      await _roll(tester);
      NarrationHighlight.active.value = {'section'};
      await _roll(tester);
      expect(_isOpen(tester, 'panel'), isTrue, reason: 'the next narration opens it again');
    });
  });

  // ================================================== real screens

  group('with the screen narration (device TTS engine stub)', () {
    setUp(_mockTts);
    tearDown(() {
      _ttsFinish();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_ttsChannel, null);
    });

    testWidgets('मेरी कार्यशाला: offline and recent-orders panels follow the narration', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, const ArtisanDashboardScreen());
        expect(find.text('नमस्ते, Asha Devi'), findsNothing);
        expect(find.text('आपकी कला बढ़ रही है!!'), findsNothing);
        expect(_isOpen(tester, 'offline-queue-panel'), isFalse);
        expect(_isOpen(tester, 'recent-orders-panel'), isFalse);

        await tester.tap(find.byType(NarrationSpeakerButton));
        await tester.pump();
        await tester.pump();
        expect(_ttsSpoken, hasLength(1));

        // The offline sentence: that panel rolls open (orders stay closed).
        await _ttsReaches(tester, ArtisanNarration.offlineQueue(4));
        expect(_isOpen(tester, 'offline-queue-panel'), isTrue);
        expect(_isOpen(tester, 'recent-orders-panel'), isFalse);

        // Next sentence (the metric cards): it rolls closed again.
        await _ttsReaches(tester, 'सबसे ऊपर तीन मुख्य जानकारी');
        expect(_isOpen(tester, 'offline-queue-panel'), isFalse);

        // The orders: open for the heading sentence and each order.
        await _ttsReaches(tester, 'नीचे आपके हाल के ऑर्डर हैं');
        expect(_isOpen(tester, 'recent-orders-panel'), isTrue);
        await _ttsReaches(tester, 'पहला ऑर्डर');
        expect(_isOpen(tester, 'recent-orders-panel'), isTrue);
        await _ttsReaches(tester, 'दूसरा ऑर्डर');
        expect(_isOpen(tester, 'recent-orders-panel'), isTrue);
        // No order code / total on the cards.
        expect(find.textContaining('#AX104'), findsNothing);

        // The speaker sentence: the orders roll closed.
        await _ttsReaches(tester, 'यह जानकारी फिर से सुनने के लिए');
        expect(_isOpen(tester, 'recent-orders-panel'), isFalse);

        _ttsFinish();
        await _roll(tester);
        expect(_isOpen(tester, 'offline-queue-panel'), isFalse);
        await _drainTimers(tester);
      }, () => _backend);
    });

    testWidgets('AI से बनाएं: four steps, और जानकारी follows the narration', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, const AiProductUploadScreen());

        // No page title / AI heading, and no numbered step headings.
        expect(find.text('AI से बनाएँ'), findsNothing);
        expect(find.text('AI द्वारा बनाई गई जानकारी'), findsNothing);
        for (final heading in ['फोटो', 'बोलें', 'दाम', 'प्रकाशित करें', '1', '2', '3', '4']) {
          expect(find.text(heading), findsNothing, reason: heading);
        }
        expect(_isOpen(tester, 'more-info-panel'), isFalse);

        await tester.tap(find.byType(NarrationSpeakerButton));
        await tester.pump();
        await tester.pump();

        // Name / description / materials / price sentence: और जानकारी opens.
        await _ttsReaches(tester, 'आपकी बात सुनकर AI');
        expect(_isOpen(tester, 'more-info-panel'), isTrue);

        // The location sentence (inside और जानकारी): still open.
        await _ttsReaches(tester, ArtisanNarration.addLocation);
        expect(_isOpen(tester, 'more-info-panel'), isTrue);

        // The publish sentence: it rolls closed.
        await _ttsReaches(tester, 'सब कुछ देख लेने के बाद');
        expect(_isOpen(tester, 'more-info-panel'), isFalse);

        _ttsFinish();
        await _roll(tester);

        // By hand: open, close.
        Finder bar({required bool open}) =>
            find.byWidgetPredicate((w) => w is RollPanelBar && w.title == 'और जानकारी' && w.open == open);
        await tester.ensureVisible(bar(open: false));
        await tester.tap(bar(open: false));
        await _roll(tester);
        expect(_isOpen(tester, 'more-info-panel'), isTrue);
        await tester.ensureVisible(find.byKey(const Key('location-field')));
        await tester.pump();
        expect(find.byKey(const Key('location-field')).hitTestable(), findsOneWidget);
        await tester.ensureVisible(bar(open: true));
        await tester.pump();
        await tester.tap(bar(open: true));
        await _roll(tester);
        expect(_isOpen(tester, 'more-info-panel'), isFalse);
        await _drainTimers(tester);
      }, () => _backend);
    });
  });
}
