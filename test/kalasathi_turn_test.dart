import 'dart:async';
import 'dart:convert';

import 'package:artisanx/models/kalasathi_turn_model.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'kalasathi_test_support.dart';

http.Response _jsonResponse(Object body, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      status,
      headers: {'content-type': 'application/json'},
    );

void main() {
  group('ApiService.kalaSathiTurn (HTTP mocked)', () {
    test('posts the Hindi message and returns the structured Hindi reply', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return _jsonResponse({
          'status': 'success',
          'reply_hi': 'आप मिट्टी के दीये बना सकती हैं।',
          'reply_en': 'You could make clay diyas.',
          'user_text_en': 'What should I make?',
          'model': 'openai/gpt-oss-120b',
        });
      });

      final outcome = await ApiService.kalaSathiTurn(messageHi: 'क्या बनाऊँ?', client: client);

      expect(sent.method, 'POST');
      expect(sent.url.toString(), '${ApiService.baseUrl}/ai/kalasathi/turn');
      expect(jsonDecode(sent.body), {'message_hi': 'क्या बनाऊँ?', 'history': []});
      expect(outcome.isSuccess, isTrue);
      expect(outcome.result!.replyHi, 'आप मिट्टी के दीये बना सकती हैं।');
      expect(outcome.result!.replyEn, 'You could make clay diyas.');
      expect(outcome.result!.userTextEn, 'What should I make?');
    });

    test('sends only the most recent messages, as role + text_hi', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body);
        return _jsonResponse({'status': 'success', 'reply_hi': 'ठीक', 'reply_en': 'OK', 'user_text_en': 'ok'});
      });
      final history = List.generate(
        10,
        (i) => KalaSathiMessage(
          role: i.isEven ? KalaSathiMessage.user : KalaSathiMessage.assistant,
          textHi: 'संदेश $i',
          textEn: 'message $i',
        ),
      );

      await ApiService.kalaSathiTurn(messageHi: 'अगला', history: history, client: client);

      expect(body['history'], [
        for (var i = 4; i < 10; i++) {'role': i.isEven ? 'user' : 'assistant', 'text_hi': 'संदेश $i'},
      ]);
    });

    test('backend error status becomes an honest failure, never an answer', () async {
      final client = MockClient((_) async => _jsonResponse({
            'status': 'error',
            'error': 'ai_unavailable',
            'message': 'KalaSathi could not answer right now. Please try again in a moment.',
            'reply_hi': null,
          }));
      final outcome = await ApiService.kalaSathiTurn(messageHi: 'नमस्ते', client: client);
      expect(outcome.isSuccess, isFalse);
      expect(outcome.errorMessage, contains('could not answer'));
    });

    test('malformed, non-200 and network failures never crash', () async {
      final failures = <http.Client>[
        MockClient((_) async => _jsonResponse({'status': 'success', 'reply_hi': 'नमस्ते'})),
        MockClient((_) async => _jsonResponse({'status': 'success', 'reply_hi': '', 'reply_en': 'x', 'user_text_en': 'y'})),
        MockClient((_) async => _jsonResponse(['not', 'an', 'object'])),
        MockClient((_) async => http.Response('<html>oops</html>', 200)),
        MockClient((_) async => _jsonResponse({'detail': 'validation'}, 422)),
        MockClient((_) async => http.Response('boom', 500)),
        MockClient((_) async => throw const SocketExceptionLike()),
      ];
      for (final client in failures) {
        final outcome = await ApiService.kalaSathiTurn(messageHi: 'नमस्ते', client: client);
        expect(outcome.isSuccess, isFalse);
        expect(outcome.result, isNull);
        expect(outcome.errorMessage, isNotEmpty);
      }
    });
  });

  group('KalaSathi screen turns (spoken)', () {
    testWidgets('A. a successful voice turn shows the Hindi reply', (tester) async {
      final voice = FakeVoiceInput();
      final asker = FakeAsker((_) => ok('नाज़ुक बर्तनों को बबल रैप में लपेटिए।'));
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'मिट्टी के बर्तन कैसे पैक करूँ?');

      expect(asker.messages, ['मिट्टी के बर्तन कैसे पैक करूँ?']);
      expect(find.text('मिट्टी के बर्तन कैसे पैक करूँ?'), findsOneWidget);
      expect(find.text('नाज़ुक बर्तनों को बबल रैप में लपेटिए।'), findsOneWidget);
      expect(find.text('KalaSathi is thinking...'), findsNothing);
    });

    testWidgets('B + C. a failed turn does not crash and keeps the transcript', (tester) async {
      final voice = FakeVoiceInput();
      final asker = FakeAsker(
        (_) => const KalaSathiTurnOutcome.failed('KalaSathi could not answer right now. Please try again.'),
      );
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'मुझे बेचने के सुझाव चाहिए');

      expect(tester.takeException(), isNull);
      expect(find.text('मुझे बेचने के सुझाव चाहिए'), findsOneWidget);
      expect(find.text('KalaSathi could not answer right now. Please try again.'), findsOneWidget);
      expect(find.textContaining('Namaste! I am KalaSathi'), findsOneWidget);
      expect(find.text('KalaSathi is thinking...'), findsNothing);
    });

    testWidgets('D. later turns send the earlier conversation as history', (tester) async {
      final voice = FakeVoiceInput();
      final asker = FakeAsker((call) => ok('जवाब $call', replyEn: 'answer $call', userEn: 'question $call'));
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'मैं मिट्टी के बर्तन बनाती हूँ');
      await speakTurn(tester, voice, 'इनमें से क्या बनाना अच्छा रहेगा?');

      expect(asker.histories[0], isEmpty);
      expect(asker.histories[1].map((m) => (m.role, m.textHi)).toList(), [
        ('user', 'मैं मिट्टी के बर्तन बनाती हूँ'),
        ('assistant', 'जवाब 1'),
      ]);
      expect(find.text('जवाब 2'), findsOneWidget);
    });

    testWidgets('a failed turn is not added to the history', (tester) async {
      final voice = FakeVoiceInput();
      final asker = FakeAsker(
        (call) => call == 1 ? const KalaSathiTurnOutcome.failed('try again') : ok('जवाब $call'),
      );
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'पहला सवाल');
      await waitOutSnackBar(tester);
      await speakTurn(tester, voice, 'दूसरा सवाल');

      expect(asker.histories[1], isEmpty);
      expect(find.text('जवाब 2'), findsOneWidget);
    });

    testWidgets('no new recording or turn while one is still in flight', (tester) async {
      final pending = Completer<KalaSathiTurnOutcome>();
      final voice = FakeVoiceInput();
      final asker = FakeAsker((_) => pending.future);
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'पहला सवाल');
      expect(find.text('KalaSathi is thinking...'), findsOneWidget);
      await tapAndWait(tester, micIdle);
      expect(voice.starts, 1);
      expect(asker.messages, ['पहला सवाल']);

      pending.complete(ok('पहला जवाब'));
      await tester.pump();
      expect(find.text('पहला जवाब'), findsOneWidget);
    });

    testWidgets('refresh discards an in-flight answer and the conversation', (tester) async {
      final pending = Completer<KalaSathiTurnOutcome>();
      final voice = FakeVoiceInput();
      final asker = FakeAsker((call) => call == 1 ? pending.future : ok('नया जवाब'));
      await pumpKalaSathi(tester, asker: asker, speaker: InstantSpeaker(), voice: voice);

      await speakTurn(tester, voice, 'पहला सवाल');
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      pending.complete(ok('पुराना जवाब'));
      await tester.pump();

      expect(find.text('पुराना जवाब'), findsNothing);
      await speakTurn(tester, voice, 'दूसरा सवाल');
      expect(asker.histories[1], isEmpty);
    });
  });
}

/// Stands in for a network error thrown by the HTTP client.
class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}
