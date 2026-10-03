// Artisan "read this screen aloud": the speaker button narrates the current
// screen in Hindi through the existing TTS speaker, built from the data the
// screen shows. Nothing is displayed. Customer speakers are unchanged.
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_narration.dart';
import 'package:artisanx/models/order_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/ai_product_upload_screen.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/auth/welcome_auth_screen.dart';
import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/widgets/accessible_speaker_button.dart';
import 'package:artisanx/widgets/narration_speaker_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'kalasathi_test_support.dart' show ControlledSpeaker;

// --------------------------------------------------------------- test data

Map<String, Object?> _order(int id, String product, String customer, int qty, String total, String status) => {
      'id': id, 'user_id': 2, 'product_id': id, 'quantity': qty, 'total_price': total,
      'status': status, 'created_at': '2026-09-30T18:40:27Z', 'product_name': product,
      'artisan_name': 'Asha Devi', 'order_code': '#AX${1040 + id}', 'customer_name': customer,
    };

final _twoOrders = [
  _order(7, 'Terracotta Diya Set', 'Ravi Kumar', 4, '600.00', 'processing'),
  _order(6, 'Bamboo Fruit Basket', 'Pooja Sharma', 1, '450.00', 'ready_to_ship'),
];

/// Backend stand-in recording every request: artisan stats + orders.
class _Backend {
  _Backend({this.stats, List<Map<String, Object?>>? orders}) : orders = orders ?? _twoOrders;

  final Map<String, Object?>? stats;
  final List<Map<String, Object?>> orders;
  final List<String> requests = [];

  MockClient get client => MockClient((request) async {
        final path = request.url.path;
        requests.add(path);
        if (path.endsWith('/orders/')) return http.Response(jsonEncode(orders), 200);
        if (path.endsWith('/products/')) return http.Response('[]', 200);
        if (path.endsWith('/artisan/stats') && stats != null) {
          return http.Response(jsonEncode(stats), 200);
        }
        return http.Response('unavailable', 503);
      });
}

// ------------------------------------------------------- TTS channel capture

const _ttsChannel = MethodChannel('flutter_tts');
final List<String> _spoken = [];

void _mockTts() {
  _spoken.clear();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_ttsChannel, (call) async {
    if (call.method == 'speak') _spoken.add(call.arguments as String);
    return 1;
  });
}

void _unmockTts() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    .setMockMethodCallHandler(_ttsChannel, null);

// ---------------------------------------------------------------- helpers

Future<AppState> _pump(
  WidgetTester tester,
  _Backend backend,
  Widget home, {
  double pixelRatio = 2.0,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final appState = http.runWithClient(
    () => AppState(initialArtisanLanguage: ArtisanLanguage.hi),
    () => backend.client,
  );
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: home),
  ));
  await tester.pump();
  await tester.pump();
  return appState;
}

Finder get _narrationSpeaker => find.byType(NarrationSpeakerButton);

Future<void> _tapSpeaker(WidgetTester tester) async {
  await tester.tap(_narrationSpeaker);
  await tester.pump();
  await tester.pump();
}

Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

void main() {
  // ===================================================== narration builders

  group('ArtisanNarration', () {
    test('login: intro -> roles -> ID photo -> automatic number/OTP -> continue -> speaker', () {
      final text = ArtisanNarration.login();
      const steps = [
        // Introduction
        'नमस्ते। यह कलासेतु ऐप है। इस ऐप की मदद से आप अपने बनाए हुए सामान को बेच सकते हैं और अपने ऑर्डर देख सकते हैं।',
        // Role selection: कारीगर on the left, ग्राहक on the right
        'अगर आप कारीगर हैं, तो बाईं तरफ़ दिए गए कारीगर वाले बटन को दबाएँ।',
        'अगर आप ग्राहक हैं, तो दाईं तरफ़ दिए गए ग्राहक वाले बटन को दबाएँ।',
        // ID / card
        'कारीगर चुनने के बाद, अपनी पहचान आईडी या पहचान कार्ड की फोटो दें।',
        // Automatic mobile number + OTP
        'आधार कार्ड की फोटो डालेंगे, तो उसमें से आपका मोबाइल नंबर अपने आप आ जाएगा',
        'OTP भी अपने आप भर दिया जाएगा।',
        // Continue
        'नीचे दिए गए लाल-भूरे रंग वाले ‘सुरक्षित रूप से जारी रखें’ बटन को दबाएँ।',
        // Speaker / help
        'ऊपर दिए गए स्पीकर के निशान को दबाएँ।',
      ];
      var from = 0;
      for (final step in steps) {
        final at = text.indexOf(step, from);
        expect(at, isNot(-1), reason: 'missing or out of order: $step');
        from = at + step.length;
      }

      // No manual phone-number or OTP instructions.
      for (final manual in [
        'मोबाइल नंबर लिखें',
        'मोबाइल नंबर डालें',
        'मोबाइल नंबर भर',
        'फोन नंबर',
        'फ़ोन नंबर',
        'OTP लिखें',
        'OTP डालें',
        'OTP भरें',
        'OTP भेजें',
        'आया हुआ OTP',
      ]) {
        expect(text, isNot(contains(manual)), reason: manual);
      }
      expect(text, isNot(contains('कलासाथी'))); // no AI button on this screen
    });

    test('dashboard: reads the values it is given (nothing hard-coded)', () {
      final a = ArtisanNarration.dashboard(productCount: '12', orderCount: '2', earnings: '2789', orders: const []);
      final b = ArtisanNarration.dashboard(productCount: '5', orderCount: '9', earnings: '150', orders: const []);
      expect(a, contains('अभी आपके 12 उत्पाद हैं, 2 ऑर्डर हैं और आपकी कुल कमाई 2789 रुपये है।'));
      expect(b, contains('अभी आपके 5 उत्पाद हैं, 9 ऑर्डर हैं और आपकी कुल कमाई 150 रुपये है।'));
      expect(a, isNot(equals(b)));
      for (final demo in ['33', '7828', '7,828']) {
        expect(a, isNot(contains(demo)));
      }
      expect(a, contains('नया उत्पाद जोड़ें'));
    });

    test('dashboard: the green add-product button, and ends with the orange KalaSathi button', () {
      const addProduct = 'दिए गए हरे ‘नया उत्पाद जोड़ें’ वाले बटन को दबाएं।';
      const help = 'अगर कोई मदद चाहिए हो तो नारंगी रंग के ‘कलासाथी AI’ बटन को दबाएं।';
      expect(ArtisanNarration.dashboardHelp, help);
      for (final queue in [0, 4]) {
        final text = ArtisanNarration.dashboard(
            productCount: '3', orderCount: '0', earnings: '0', orders: const [], offlineQueueCount: queue);
        expect(text, contains('नया सामान बेचने के लिए, $addProduct'));
        expect(text, endsWith(help));
        expect(help.allMatches(text).length, 1); // said once, not twice
        expect(text, isNot(contains('मदद के लिए, नीचे नारंगी'))); // the old help sentence is gone
        // The rest is unchanged: speaker sentence right before the help.
        expect(text, endsWith('यह जानकारी फिर से सुनने के लिए, ऊपर स्पीकर के निशान को दबाएँ। $help'));
      }
    });

    test('dashboard: the offline queue is narrated after the intro, only when shown', () {
      const sentence = 'आपके चार उत्पाद अभी ऐप में जमा हैं। '
          'जब आपका इंटरनेट वापस आएगा, तो ये उत्पाद अपने-आप प्रकाशित हो जाएँगे।';
      expect(ArtisanNarration.offlineQueue(4), sentence);

      final shown = ArtisanNarration.dashboard(
          productCount: '3', orderCount: '0', earnings: '0', orders: const [], offlineQueueCount: 4);
      expect(shown, contains(sentence));
      // In screen order: intro, then the queue card, then the metric cards.
      expect(shown.indexOf('मेरी कार्यशाला स्क्रीन'), lessThan(shown.indexOf(sentence)));
      expect(shown.indexOf(sentence), lessThan(shown.indexOf('सबसे ऊपर तीन मुख्य जानकारी')));

      // Without the card, the narration is exactly as before.
      final without = ArtisanNarration.dashboard(productCount: '3', orderCount: '0', earnings: '0', orders: const []);
      expect(without, isNot(contains('ऐप में जमा')));
      expect(shown.replaceFirst('$sentence ', ''), without);
    });

    test('dashboard: unknown earnings are said to be unavailable, not ₹0', () {
      final text = ArtisanNarration.dashboard(productCount: '3', orderCount: '0', earnings: null, orders: const []);
      expect(text, contains('कमाई की जानकारी अभी उपलब्ध नहीं है।'));
      expect(text, isNot(contains('0 रुपये')));
    });

    test('dashboard: each order — product, customer, quantity, Hindi status', () {
      final orders = _twoOrders.map((o) => NarrationOrder.fromOrder(OrderModel.fromJson(o))).toList();
      final text = ArtisanNarration.dashboard(productCount: '2', orderCount: '2', earnings: '1050', orders: orders);
      expect(
        text,
        contains('पहला ऑर्डर — Terracotta Diya Set। ग्राहक Ravi Kumar हैं। मात्रा 4 है। इसकी स्थिति है — तैयार हो रहा है।'),
      );
      expect(
        text,
        contains('दूसरा ऑर्डर — Bamboo Fruit Basket। ग्राहक Pooja Sharma हैं। मात्रा 1 है। इसकी स्थिति है — भेजने के लिए तैयार।'),
      );
      expect(text, isNot(contains('तीसरा ऑर्डर')));
      expect(text, isNot(contains('सभी देखें')));
    });

    test('dashboard: no orders -> the empty-state sentence, no invented order', () {
      final text = ArtisanNarration.dashboard(productCount: '1', orderCount: '0', earnings: '0', orders: const []);
      expect(text, contains('अभी कोई हाल का ऑर्डर नहीं है।'));
      expect(text, isNot(contains('पहला ऑर्डर')));
    });

    test('dashboard: more orders than narrated -> points to सभी देखें', () {
      final many = List.generate(
        7,
        (i) => NarrationOrder(productName: 'Item $i', quantity: 1, status: 'बाकी है'),
      );
      final text = ArtisanNarration.dashboard(productCount: '7', orderCount: '7', earnings: '700', orders: many);
      expect(text, contains('पाँचवाँ ऑर्डर — Item 4।'));
      expect(text, isNot(contains('Item 5')));
      expect(text, contains('बाकी ऑर्डर देखने के लिए सभी देखें पर दबाएँ।'));
    });

    test('Create with AI: the workflow, and only the values on the screen', () {
      final empty = ArtisanNarration.createWithAi(hasPhoto: false);
      expect(empty, contains('कैमरे के बटन को दबाएँ'));
      expect(empty, contains('उत्पाद की जानकारी बोलें'));
      expect(empty, contains('देखें और प्रकाशित करें'));
      expect(empty, contains('कलासाथी AI'));
      expect(empty, isNot(contains('रुपये')));
      expect(empty, isNot(contains('उत्पाद का नाम है')));

      final filled = ArtisanNarration.createWithAi(
        hasPhoto: true,
        productTitle: 'नीला मिट्टी का कटोरा',
        categoryLabel: 'मिट्टी के बर्तन',
        pricing: const NarrationPricing(
          totalCost: '750', marketMin: '900', marketMax: '1400', suggestedPrice: '1100', margin: 350,
        ),
      );
      for (final part in [
        'फोटो लग गई है',
        'अभी उत्पाद का नाम है — नीला मिट्टी का कटोरा।',
        'श्रेणी है — मिट्टी के बर्तन।',
        'आपकी कुल लागत 750 रुपये है।',
        'दाम 900 से 1400 रुपये तक है।',
        'सुझाया गया दाम 1100 रुपये है।',
        'अनुमानित मुनाफ़ा 350 रुपये है।',
      ]) {
        expect(filled, contains(part), reason: part);
      }
      final loss = ArtisanNarration.createWithAi(hasPhoto: true, pricing: const NarrationPricing(margin: -40));
      expect(loss, contains('40 रुपये का नुकसान'));
    });

    test('Create with AI: the location box is narrated after the category, before pricing', () {
      const sentence = 'आप ‘मेरा स्थान जोड़ें’ बटन को दबाकर अपनी लोकेशन डाल सकते हैं।';
      expect(ArtisanNarration.addLocation, sentence);

      final text = ArtisanNarration.createWithAi(
        hasPhoto: true,
        categoryLabel: 'मिट्टी के बर्तन',
        pricing: const NarrationPricing(totalCost: '750'),
      );
      expect(sentence.allMatches(text).length, 1);
      expect(text.indexOf('श्रेणी है — मिट्टी के बर्तन।'), lessThan(text.indexOf(sentence)));
      expect(text.indexOf(sentence), lessThan(text.indexOf('आपकी कुल लागत 750 रुपये है।')));
      expect(text.indexOf(sentence), lessThan(text.indexOf('देखें और प्रकाशित करें')));

      // Everything else is exactly as before: the same sentences, in order.
      expect(
        text.replaceFirst('$sentence ', ''),
        'इस स्क्रीन में आप अपने नए सामान को बेचने के लिए तैयार करते हैं। '
        'आपके सामान की फोटो लग गई है। फोटो बदलने के लिए ऊपर फोटो को दबाएँ। '
        'फिर हरे रंग के उत्पाद की जानकारी बोलें बटन को दबाएँ, और अपने सामान के बारे में बोलकर बताएँ। '
        'आपकी बात सुनकर AI उत्पाद का नाम, विवरण, सामग्री और दाम भर देगा। '
        'श्रेणी है — मिट्टी के बर्तन। '
        'आपकी कुल लागत 750 रुपये है। '
        'सब कुछ देख लेने के बाद, नीचे टिक वाले हरे देखें और प्रकाशित करें बटन को दबाएँ। '
        'मदद के लिए, नारंगी रंग के कलासाथी AI बटन को दबाएँ।',
      );
    });

    test('Create with AI: the platforms card is narrated only once it is shown', () {
      const sentence =
          'अगर आप अपने इस product को Amazon, ONDC, Flipkart या दूसरे marketplaces पर भी बेचना चाहते हैं, '
          'तो यहाँ अपना platform select करें।';
      expect(ArtisanNarration.marketplaceOptions, sentence);
      const b2b = 'अगर आपको थोक में इस सामान को बेचना है तो पीले ‘हाँ, थोक में बेचें’ बटन को दबाएं।';
      expect(ArtisanNarration.b2bOffer, b2b);

      final shown = ArtisanNarration.createWithAi(hasPhoto: true, showsMarketplaceOptions: true);
      expect(shown, contains(sentence));
      expect(shown, contains(b2b));
      expect(shown, isNot(contains('Review')));
      // Platforms -> B2B -> the final publish step.
      expect(shown.indexOf(sentence), lessThan(shown.indexOf(b2b)));
      expect(shown.indexOf(b2b), lessThan(shown.indexOf('देखें और प्रकाशित करें')));

      final hidden = ArtisanNarration.createWithAi(hasPhoto: true);
      expect(hidden, isNot(contains(sentence)));
      expect(hidden, isNot(contains(b2b)));
    });
  });

  // ================================================== speaker button itself

  group('NarrationSpeakerButton', () {
    Future<ControlledSpeaker> pumpButton(WidgetTester tester, String Function() narration,
        {bool enabled = true}) async {
      final speaker = ControlledSpeaker();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: NarrationSpeakerButton(narration: narration, speaker: speaker, enabled: enabled),
          ),
        ),
      ));
      return speaker;
    }

    testWidgets('speaks the narration built at tap time; nothing is shown', (tester) async {
      var count = 1;
      final speaker = await pumpButton(tester, () => 'कुल $count');
      count = 2;
      await _tapSpeaker(tester);
      expect(speaker.spoken, ['कुल 2']);
      expect(find.byType(SnackBar), findsNothing);
      expect(find.text('कुल 2'), findsNothing);
      expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget); // speaking
      speaker.finishAll();
      await tester.pump();
      expect(find.byIcon(Icons.volume_up_outlined), findsOneWidget); // idle again
    });

    testWidgets('tapping while it speaks stops it — never two at once', (tester) async {
      final speaker = await pumpButton(tester, () => 'पाठ');
      await _tapSpeaker(tester);
      await _tapSpeaker(tester);
      expect(speaker.spoken, ['पाठ']);
      expect(speaker.stopCalls, 1);
      await _tapSpeaker(tester); // starts afresh after stopping
      expect(speaker.spoken, ['पाठ', 'पाठ']);
      speaker.finishAll();
      await tester.pump();
    });

    testWidgets('disabled: does not start', (tester) async {
      final speaker = await pumpButton(tester, () => 'पाठ', enabled: false);
      await _tapSpeaker(tester);
      expect(speaker.spoken, isEmpty);
    });

    testWidgets('leaving the screen stops the narration', (tester) async {
      final speaker = await pumpButton(tester, () => 'पाठ');
      await _tapSpeaker(tester);
      await tester.pumpWidget(const SizedBox());
      expect(speaker.stopCalls, 1);
    });
  });

  // ========================================= real screens, real TTS speaker

  group('screens', () {
    setUp(_mockTts);
    tearDown(_unmockTts);

    testWidgets('dashboard: narrates its live values and orders', (tester) async {
      final backend = _Backend(stats: {'total_products': 12, 'total_orders': 2, 'total_revenue': 1050.0});
      await http.runWithClient(() async {
        await _pump(tester, backend, const ArtisanDashboardScreen());
        expect(find.text('12'), findsOneWidget); // what the card shows

        await _tapSpeaker(tester);
        expect(_spoken, hasLength(1));
        final text = _spoken.single;
        expect(text, contains('मेरी कार्यशाला'));
        expect(text, contains('अभी आपके 12 उत्पाद हैं, 2 ऑर्डर हैं और आपकी कुल कमाई 1050 रुपये है।'));
        expect(text, contains('पहला ऑर्डर — Terracotta Diya Set। ग्राहक Ravi Kumar हैं। मात्रा 4 है।'));
        expect(text, contains('इसकी स्थिति है — भेजने के लिए तैयार।'));
        expect(text, isNot(contains('7828')));
        // Narration only: no SnackBar, no KalaSathi, no extra requests.
        expect(find.byType(SnackBar), findsNothing);
        expect(find.byType(KalaSathiAssistantScreen), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('dashboard: other values -> other narration', (tester) async {
      final backend = _Backend(
        stats: {'total_products': 3, 'total_orders': 0, 'total_revenue': 0.0},
        orders: const [],
      );
      await http.runWithClient(() async {
        await _pump(tester, backend, const ArtisanDashboardScreen());
        await _tapSpeaker(tester);
        final text = _spoken.single;
        expect(text, contains('अभी आपके 3 उत्पाद हैं, 0 ऑर्डर हैं'));
        expect(text, contains('अभी कोई हाल का ऑर्डर नहीं है।'));
        expect(text, isNot(contains('पहला ऑर्डर')));
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('dashboard: the KalaSathi button still opens KalaSathi', (tester) async {
      final backend = _Backend(stats: {'total_products': 1, 'total_orders': 0, 'total_revenue': 0.0});
      await http.runWithClient(() async {
        await _pump(tester, backend, const ArtisanDashboardScreen());
        await tester.tap(find.text('कलासाथी AI'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(KalaSathiAssistantScreen), findsOneWidget);
        expect(_spoken, isEmpty); // opening KalaSathi is not the narration
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('Create with AI: narrates the workflow, triggers nothing', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pump(tester, backend, const AiProductUploadScreen(), pixelRatio: 1.5);
        final requestsBefore = backend.requests.length;

        await _tapSpeaker(tester);
        final text = _spoken.single;
        expect(text, contains('कैमरे के बटन को दबाएँ'));
        expect(text, contains('उत्पाद की जानकारी बोलें'));
        expect(text, contains('देखें और प्रकाशित करें'));
        // No AI generation / image enhancement / pricing / any request.
        expect(backend.requests.length, requestsBefore);
        expect(find.byType(SnackBar), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('login: narrates the artisan login steps', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pump(tester, backend, const WelcomeAuthScreen(), textScale: 0.8);
        await _tapSpeaker(tester);
        final text = _spoken.single;
        expect(text, equals(ArtisanNarration.login()));
        expect(text, contains('बाईं तरफ़ दिए गए कारीगर वाले बटन'));
        expect(text, contains('मोबाइल नंबर अपने आप आ जाएगा'));
        expect(text, contains('लाल-भूरे रंग वाले ‘सुरक्षित रूप से जारी रखें’ बटन'));
        expect(text, isNot(contains('98765'))); // no phone number
        expect(text, isNot(contains('123456'))); // no OTP
        expect(find.byType(SnackBar), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('customer marketplace: its speaker is unchanged (English, no TTS)', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pump(tester, backend, const CustomerHomeScreen());
        expect(_narrationSpeaker, findsNothing);
        await tester.tap(find.byType(AccessibleSpeakerButton).first);
        await tester.pump();
        expect(find.text('Bhashini Text-to-Speech (Hindi/English)'), findsOneWidget);
        expect(_spoken, isEmpty);
        expect(find.text('Featured today'), findsOneWidget);
        await _drainTimers(tester);
      }, () => backend.client);
    });
  });
}
