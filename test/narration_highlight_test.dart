// Narration highlight: while the speaker reads a screen aloud, the control
// the current sentence talks about pops out (NarrationHighlightTarget), in
// step with the TTS engine's word-progress events. Purely visual.

import 'dart:async';
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_narration.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/ai_product_upload_screen.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/auth/welcome_auth_screen.dart';
import 'package:artisanx/services/kalasathi_speech_service.dart';
import 'package:artisanx/widgets/craft_floating_buttons.dart';
import 'package:artisanx/widgets/narration_highlight.dart';
import 'package:artisanx/widgets/narration_speaker_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'kalasathi_test_support.dart' show InstantSpeaker;

Set<String> get _active => NarrationHighlight.active.value;

/// Scale of the highlight target [id] as currently painted.
double _scaleOf(WidgetTester tester, String id) {
  final target = find.byWidgetPredicate((w) => w is NarrationHighlightTarget && w.id == id);
  final transform = tester.widget<Transform>(
    find.descendant(of: target, matching: find.byType(Transform)).first,
  );
  return transform.transform.getMaxScaleOnAxis();
}

/// A speaker reporting word offsets by hand; speech ends on [finish].
class _ProgressSpeaker implements ProgressReportingSpeaker {
  final List<String> spoken = [];
  Completer<void>? _done;
  void Function(int offset)? listener;

  @override
  set onWordStart(void Function(int offset)? l) => listener = l;

  @override
  Future<void> speak(String textHi) {
    spoken.add(textHi);
    _done = Completer<void>();
    return _done!.future;
  }

  @override
  Future<void> stop() async => finish();

  void word(int offset) => listener?.call(offset);

  void finish() {
    final done = _done;
    if (done != null && !done.isCompleted) done.complete();
  }
}

// ------------------------------------------------- flutter_tts channel stub

const _ttsChannel = MethodChannel('flutter_tts');
final List<String> _ttsSpoken = [];
Completer<int>? _ttsSpeech;

/// The device engine: speak() keeps "talking" until [_ttsFinish].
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

/// The engine reporting that it starts speaking the word at [offset].
Future<void> _ttsWord(WidgetTester tester, int offset) async {
  final text = _ttsSpoken.last;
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
  await tester.pump();
}

/// Offset of [phrase] in the narration being spoken.
int _at(String phrase) {
  final i = _ttsSpoken.last.indexOf(phrase);
  expect(i, isNonNegative, reason: 'narration contains "$phrase"');
  return i;
}

// ---------------------------------------------------------------- backend

Map<String, Object?> _order(int id, String product, String customer) => {
      'id': id, 'product_id': id, 'customer_id': 50, 'quantity': 2, 'total_price': '600.00',
      'status': 'processing', 'created_at': '2026-09-30T18:40:27Z', 'product_name': product,
      'artisan_name': 'Asha Devi', 'order_code': '#AX${1040 + id}', 'customer_name': customer,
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

  // ================================================== highlight target

  group('NarrationHighlightTarget', () {
    Future<int> pumpTarget(WidgetTester tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: NarrationHighlightTarget(
              id: 'btn',
              child: ElevatedButton(onPressed: () => taps++, child: const Text('Press')),
            ),
          ),
        ),
      ));
      return taps;
    }

    testWidgets('normal size when not referenced; pops out while referenced; settles back', (tester) async {
      await pumpTarget(tester);
      final size = tester.getSize(find.byType(ElevatedButton));
      expect(_scaleOf(tester, 'btn'), 1.0);

      NarrationHighlight.active.value = {'other'};
      await tester.pump(const Duration(milliseconds: 300));
      expect(_scaleOf(tester, 'btn'), 1.0, reason: 'only the referenced id pops');

      NarrationHighlight.active.value = {'btn'};
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 550));
      expect(_scaleOf(tester, 'btn'), closeTo(NarrationHighlightTarget.popScale, 0.005));
      // Paint-only: the layout size never changes.
      expect(tester.getSize(find.byType(ElevatedButton)), size);

      // Keeps pulsing while referenced.
      await tester.pump(const Duration(milliseconds: 550));
      expect(_scaleOf(tester, 'btn'), lessThan(1.01));
      await tester.pump(const Duration(milliseconds: 550));
      expect(_scaleOf(tester, 'btn'), greaterThan(1.07));

      NarrationHighlight.active.value = const {};
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_scaleOf(tester, 'btn'), 1.0);
    });

    testWidgets('purely visual: never presses the control, which stays tappable', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: NarrationHighlightTarget(
              id: 'btn',
              child: ElevatedButton(onPressed: () => taps++, child: const Text('Press')),
            ),
          ),
        ),
      ));

      NarrationHighlight.active.value = {'btn'};
      await tester.pump(const Duration(milliseconds: 400));
      expect(taps, 0);

      await tester.tap(find.text('Press'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(taps, 1);
      NarrationHighlight.active.value = const {};
      await tester.pump(const Duration(milliseconds: 250));
    });
  });

  // ================================================== speaker button

  group('NarrationSpeakerButton with segments', () {
    const segments = [
      NarrationSegment('पहला वाक्य।'),
      NarrationSegment('हरे बटन को दबाएँ।', {'green'}),
      NarrationSegment('फोटो जोड़ें।', {'photo'}),
    ];
    final text = NarrationSegment.join(segments);

    Future<void> pumpButton(WidgetTester tester, KalaSathiSpeaker speaker) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: NarrationSpeakerButton(segments: () => segments, speaker: speaker),
        ),
      ));
    }

    testWidgets('speaks the joined text; highlights follow the spoken word', (tester) async {
      final speaker = _ProgressSpeaker();
      await pumpButton(tester, speaker);
      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();

      expect(speaker.spoken, [text]);
      expect(_active, isEmpty, reason: 'nothing until the engine reports a word');

      speaker.word(0); // first sentence: no control
      expect(_active, isEmpty);
      speaker.word(text.indexOf('हरे'));
      expect(_active, {'green'});
      speaker.word(text.indexOf('बटन')); // later word, same sentence
      expect(_active, {'green'});
      speaker.word(text.indexOf('फोटो'));
      expect(_active, {'photo'}, reason: 'only the current sentence');

      speaker.finish();
      await tester.pump();
      expect(_active, isEmpty, reason: 'cleared when the narration ends');
    });

    testWidgets('tapping again stops the narration and clears the highlight', (tester) async {
      final speaker = _ProgressSpeaker();
      await pumpButton(tester, speaker);
      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();
      speaker.word(text.indexOf('हरे'));
      expect(_active, {'green'});

      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();
      expect(_active, isEmpty);
      speaker.word(text.indexOf('फोटो')); // late event from the stopped run
      expect(_active, isEmpty);
    });

    testWidgets('leaving the screen clears the highlight', (tester) async {
      final speaker = _ProgressSpeaker();
      await pumpButton(tester, speaker);
      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();
      speaker.word(text.indexOf('हरे'));
      expect(_active, {'green'});

      await tester.pumpWidget(const SizedBox());
      expect(_active, isEmpty);
    });

    testWidgets('a speaker without progress events: same speech, no highlight', (tester) async {
      final speaker = InstantSpeaker();
      await pumpButton(tester, speaker);
      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();
      await tester.pump();
      expect(speaker.spoken, [text]);
      expect(_active, isEmpty);
    });
  });

  // ================================================== real screens

  group('artisan screens (device TTS engine stub)', () {
    setUp(_mockTts);
    tearDown(() {
      _ttsFinish();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_ttsChannel, null);
    });

    testWidgets('dashboard: each sentence highlights its own control, in step', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, const ArtisanDashboardScreen());
        await tester.tap(find.byType(NarrationSpeakerButton));
        await tester.pump();
        await tester.pump();

        expect(_ttsSpoken, hasLength(1));
        expect(_ttsSpoken.single, contains('मेरी कार्यशाला'));

        await _ttsWord(tester, _at('सबसे ऊपर तीन मुख्य जानकारी'));
        expect(_active, {NarrationTargets.metrics});

        await _ttsWord(tester, _at('नया सामान बेचने के लिए'));
        expect(_active, {NarrationTargets.addProduct});
        await tester.pump(const Duration(milliseconds: 550));
        expect(_scaleOf(tester, NarrationTargets.addProduct), greaterThan(1.05));
        expect(_scaleOf(tester, NarrationTargets.metrics), lessThan(1.01));
        // Highlighting never pressed it: still on the dashboard.
        expect(find.byType(AiProductUploadScreen), findsNothing);

        await _ttsWord(tester, _at('पहला ऑर्डर'));
        expect(_active, {NarrationTargets.order(0)});
        await _ttsWord(tester, _at('दूसरा ऑर्डर'));
        expect(_active, {NarrationTargets.order(1)});

        await _ttsWord(tester, _at(ArtisanNarration.dashboardHelp));
        expect(_active, {NarrationTargets.kalaSathi});

        _ttsFinish();
        await tester.pump();
        await tester.pump();
        expect(_active, isEmpty);
        await _drainTimers(tester);
      }, () => _backend);
    });

    testWidgets('login: role, ID photo, phone/OTP and continue in narration order', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, const WelcomeAuthScreen());
        await tester.tap(find.byType(NarrationSpeakerButton));
        await tester.pump();
        await tester.pump();

        expect(_ttsSpoken.single, ArtisanNarration.login());

        await _ttsWord(tester, _at('अगर आप कारीगर हैं'));
        expect(_active, {NarrationTargets.roleArtisan});
        await _ttsWord(tester, _at('अगर आप ग्राहक हैं'));
        expect(_active, {NarrationTargets.roleCustomer});
        await _ttsWord(tester, _at('कारीगर चुनने के बाद'));
        expect(_active, {NarrationTargets.idPhoto});
        await _ttsWord(tester, _at('जब आप आधार कार्ड'));
        expect(_active, {NarrationTargets.phone, NarrationTargets.otp});
        await _ttsWord(tester, _at('जब यह हो जाए'));
        expect(_active, {NarrationTargets.continueButton});

        // Stop via the speaker: highlight cleared, nothing pressed.
        await tester.tap(find.byType(NarrationSpeakerButton));
        await tester.pump();
        expect(_active, isEmpty);
        expect(find.byType(ArtisanDashboardScreen), findsNothing);
        await _drainTimers(tester);
      }, () => _backend);
    });
  });

  // ================================================== customer side

  testWidgets('customer KalaSathi button (no highlight id) is unchanged', (tester) async {
    await tester.pumpWidget(ChangeNotifierProvider<AppState>(
      create: (_) => http.runWithClient(AppState.new, () => _backend),
      child: const MaterialApp(home: Scaffold(body: CraftFloatingButtons())),
    ));
    expect(find.byType(NarrationHighlightTarget), findsNothing);
    expect(find.text('KalaSathi AI'), findsOneWidget);
    await _drainTimers(tester);
  });
}
