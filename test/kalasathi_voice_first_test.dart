import 'dart:convert';

import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'kalasathi_test_support.dart';

const _oldChips = [
  'How do I pack delicate ceramics?',
  'Track my order #AX1048',
  'सुरक्षित पैकेजिंग और शिपिंग कैसे करें?',
  'How does KalaSetu suggest product prices?',
  'Explain pgvector semantic search',
];

const _liveReply =
    'हाल की जानकारी के आधार पर त्योहारों से पहले हाथ से बने दीयों और सजावटी गमलों की माँग दिख रही है। '
    'आपके मिट्टी के काम के लिए रंगीन दीये और छोटे गमले अच्छे विकल्प हो सकते हैं। '
    'सरकारी वेबसाइट के अनुसार प्रधानमंत्री विश्वकर्मा योजना कारीगरों के लिए है, लेकिन पात्रता की शर्तें आधिकारिक साइट पर जाँच लीजिए। '
    'क्या आप जानना चाहेंगी कि इन्हें ऑनलाइन कैसे बेचें?';

void main() {
  group('KalaSathi voice-first screen', () {
    testWidgets('14. the suggested-question chips are gone', (tester) async {
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok('ठीक')), speaker: InstantSpeaker(), voice: FakeVoiceInput());

      for (final chip in _oldChips) {
        expect(find.text(chip), findsNothing, reason: chip);
      }
      expect(
        find.byWidgetPredicate((w) => w is ListView && w.scrollDirection == Axis.horizontal),
        findsNothing,
      );
      expect(find.textContaining('select a question'), findsNothing);
      // The voice-first controls remain.
      expect(find.text('KalaSathi'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back_ios_new), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsOneWidget);
      expect(micIdle, findsOneWidget);
      expect(find.byIcon(Icons.volume_up_outlined), findsOneWidget);
    });

    testWidgets('15 + 16. the Hindi transcript shows; no English transcript, no text input', (tester) async {
      final voice = FakeVoiceInput();
      final asker = FakeAsker((_) => ok(
            'आप दीये और गमले बना सकती हैं।',
            replyEn: 'ENGLISH REPLY You could make diyas and planters.',
            userEn: 'ENGLISH QUESTION What is selling now?',
          ));
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'अभी क्या बिक रहा है?');

      expect(find.text('अभी क्या बिक रहा है?'), findsOneWidget);
      expect(find.text('आप दीये और गमले बना सकती हैं।'), findsOneWidget);
      expect(find.textContaining('ENGLISH REPLY'), findsNothing);
      expect(find.textContaining('ENGLISH QUESTION'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(EditableText), findsNothing);
    });

    testWidgets('17. mic -> ASR -> KalaSathi -> TTS, reply_hi spoken unchanged', (tester) async {
      final voice = FakeVoiceInput();
      final speaker = InstantSpeaker();
      final asker = FakeAsker((_) => ok(_liveReply));
      await pumpKalaSathi(tester, asker: asker, speaker: speaker, voice: voice);

      await speakTurn(tester, voice, 'अभी कोई government schemes चल रही हैं क्या?');

      // The recorded audio went to ASR as base64 WAV...
      expect(voice.asrAudio, hasLength(1));
      expect(base64Decode(voice.asrAudio.single), speechWav());
      // ...the recognized Hindi text went to KalaSathi...
      expect(asker.messages, ['अभी कोई government schemes चल रही हैं क्या?']);
      // ...and the reply was shown and spoken exactly as returned.
      expect(find.text(_liveReply), findsOneWidget);
      expect(speaker.spoken, [_liveReply]);
    });

    testWidgets('a long live answer fits the phone screen without overflow', (tester) async {
      final voice = FakeVoiceInput();
      await pumpKalaSathi(tester, asker: FakeAsker((_) => ok(_liveReply)), speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'अभी क्या चल रहा है? ' * 6);

      expect(tester.takeException(), isNull);
      expect(find.text(_liveReply), findsOneWidget);
    });

    test('the device voice input still pins Hindi for BHASHINI ASR', () {
      expect(KalaSathiVoiceInput.asrLanguage, 'hi');
    });
  });
}
