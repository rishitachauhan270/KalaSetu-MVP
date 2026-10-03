import 'dart:async';

import 'package:artisanx/services/kalasathi_speech_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'kalasathi_test_support.dart';

const _reply1 = 'नाज़ुक बर्तनों को बबल रैप में लपेटिए।';
const _speaking = 'KalaSathi is speaking... tap mic to stop';

Finder get _speakerButton => find.byIcon(Icons.volume_up_outlined);

void main() {
  group('KalaSathi screen speech', () {
    testWidgets('A. a successful reply is spoken automatically and stays written', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_reply1)), speaker: speaker, voice: voice);

      await speakTurn(tester, voice, 'पैकिंग कैसे करूँ?');

      expect(speaker.spoken, [_reply1]);
      expect(find.text(_reply1), findsOneWidget);
      expect(find.text(_speaking), findsOneWidget);

      speaker.finishAll();
      await tester.pump();
      expect(find.text(_speaking), findsNothing);
      expect(find.text(_reply1), findsOneWidget);
    });

    testWidgets('C. a speech failure keeps the written reply and the conversation going', (tester) async {
      final speaker = ControlledSpeaker()..failNext = true;
      final voice = FakeVoiceInput();
      final asker = FakeAsker((call) => ok(call == 1 ? _reply1 : 'जवाब $call'));
      await pumpKalaSathi(tester, asker: asker, speaker: speaker, voice: voice);

      await speakTurn(tester, voice, 'पहला सवाल');

      expect(tester.takeException(), isNull);
      expect(find.text(_reply1), findsOneWidget);
      expect(find.textContaining('could not speak the answer aloud'), findsOneWidget);
      expect(find.text(_speaking), findsNothing);

      // Not stuck: once the error is gone, the next turn works and is spoken.
      await waitOutSnackBar(tester);
      await speakTurn(tester, voice, 'दूसरा सवाल');
      expect(asker.messages, ['पहला सवाल', 'दूसरा सवाल']);
      expect(speaker.spoken.last, 'जवाब 2');
    });

    testWidgets('D. leaving the screen stops the speech', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_reply1)), speaker: speaker, voice: voice);
      await speakTurn(tester, voice, 'सवाल');
      expect(speaker.stopCalls, 0);

      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pump();

      expect(speaker.stopCalls, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('E. no new turn or recording can start while KalaSathi is speaking', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      final asker = FakeAsker((_) => ok(_reply1));
      await pumpKalaSathi(tester, asker: asker, speaker: speaker, voice: voice);
      await speakTurn(tester, voice, 'सवाल');
      expect(voice.starts, 1);

      // The mic only interrupts the speech: no recording starts.
      await tapAndWait(tester, micIdle);
      expect(speaker.stopCalls, 1);
      expect(voice.starts, 1);
      expect(voice.recording, isFalse);
      expect(asker.messages, ['सवाल']);
      expect(find.text(_speaking), findsNothing);
      expect(find.text('Tap mic to speak in any Indian language'), findsOneWidget);

      // The next tap starts the next turn's recording.
      await tapAndWait(tester, micIdle);
      expect(voice.starts, 2);
    });

    testWidgets('F. after speech ends the mic starts a real recording again', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_reply1)), speaker: speaker, voice: voice);
      await speakTurn(tester, voice, 'सवाल');
      speaker.finishAll();
      await tester.pump();

      await tapAndWait(tester, micIdle);
      expect(voice.starts, 2);
      expect(find.text('Listening via Bhashini Voice AI...'), findsOneWidget);
      expect(speaker.stopCalls, 0);
    });

    testWidgets('the speaker button replays the latest reply, or stops it', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_reply1)), speaker: speaker, voice: voice);
      await speakTurn(tester, voice, 'सवाल');
      speaker.finishAll();
      await tester.pump();

      await tapAndWait(tester, _speakerButton);
      expect(speaker.spoken, [_reply1, _reply1]);
      expect(find.text(_speaking), findsOneWidget);

      await tapAndWait(tester, _speakerButton);
      expect(speaker.stopCalls, 1);
      expect(find.text(_speaking), findsNothing);
      // Real playback — not the old SnackBar-only fake.
      expect(find.text('Bhashini Text-to-Speech (Hindi/English)'), findsNothing);
    });

    testWidgets('refresh stops the speech', (tester) async {
      final speaker = ControlledSpeaker();
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_reply1)), speaker: speaker, voice: voice);
      await speakTurn(tester, voice, 'सवाल');

      await tapAndWait(tester, find.byIcon(Icons.refresh));
      expect(speaker.stopCalls, 1);
      expect(find.text(_reply1), findsNothing);
      expect(find.text(_speaking), findsNothing);
    });
  });

  group('FlutterTtsKalaSathiSpeaker (flutter_tts platform channel mocked)', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('flutter_tts');
    late List<MethodCall> calls;
    late Object? Function(MethodCall call) reply;
    Completer<int>? speakResult;

    setUp(() {
      calls = [];
      reply = (_) => 1;
      speakResult = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'speak' && speakResult != null) return speakResult!.future;
        return reply(call);
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    /// Delivers a native → Dart flutter_tts callback (e.g. "speak.onError").
    Future<void> nativeCallback(String method, Object? args) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        'flutter_tts',
        const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
        (_) {},
      );
    }

    test('B. speaks the reply in hi-IN with the upload flow settings', () async {
      final speaker = FlutterTtsKalaSathiSpeaker(tts: FlutterTts());
      await speaker.speak(_reply1);

      final byMethod = {for (final c in calls) c.method: c.arguments};
      expect(byMethod['setLanguage'], 'hi-IN');
      expect(byMethod['setSpeechRate'], 0.45);
      expect(byMethod['awaitSpeakCompletion'], true);
      expect(byMethod['speak'], _reply1);
      final order = calls.map((c) => c.method).toList();
      expect(order.indexOf('setLanguage'), lessThan(order.indexOf('speak')));
    });

    test('speak only completes when flutter_tts reports the utterance done', () async {
      speakResult = Completer<int>();
      final speaker = FlutterTtsKalaSathiSpeaker(tts: FlutterTts());
      var done = false;
      final speaking = speaker.speak(_reply1).then((_) => done = true);
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);

      speakResult!.complete(1);
      await speaking;
      expect(done, isTrue);
    });

    test('an engine error fails the utterance instead of hanging', () async {
      speakResult = Completer<int>(); // flutter_tts never resolves speak on error
      final speaker = FlutterTtsKalaSathiSpeaker(tts: FlutterTts());
      final speaking = speaker.speak(_reply1);
      await Future<void>.delayed(Duration.zero);

      final failed = expectLater(speaking, throwsA(isA<KalaSathiSpeechException>()));
      await nativeCallback('speak.onError', 'Error from TextToSpeech (speak) - -8');
      await failed;
    });

    test('a missing Hindi voice is a speech error, not silent success', () async {
      reply = (call) => call.method == 'setLanguage' ? 0 : 1;
      final speaker = FlutterTtsKalaSathiSpeaker(tts: FlutterTts());
      await expectLater(speaker.speak(_reply1), throwsA(isA<KalaSathiSpeechException>()));
      expect(calls.where((c) => c.method == 'speak'), isEmpty);
    });

    test('stop ends a pending utterance and stops the engine', () async {
      speakResult = Completer<int>();
      final speaker = FlutterTtsKalaSathiSpeaker(tts: FlutterTts());
      final speaking = speaker.speak(_reply1);
      await Future<void>.delayed(Duration.zero);

      await speaker.stop();
      await speaking; // completes normally — a stop is not an error
      expect(calls.where((c) => c.method == 'stop'), isNotEmpty);
    });
  });
}
