// Shared fakes for the KalaSathi screen tests (not a test file itself).
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:artisanx/models/kalasathi_turn_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:artisanx/services/kalasathi_speech_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

/// 1s of 16kHz mono 16-bit WAV with a voice-level tone — passes the
/// screen's real silence check, like actual speech would.
Uint8List speechWav() {
  const samples = 16000;
  final data = ByteData(samples * 2);
  for (var i = 0; i < samples; i++) {
    data.setInt16(i * 2, (4000 * math.sin(2 * math.pi * 220 * i / 16000)).round(), Endian.little);
  }
  final header = ByteData(44);
  void ascii(int offset, String s) {
    for (var i = 0; i < s.length; i++) {
      header.setUint8(offset + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  header.setUint32(4, 36 + data.lengthInBytes, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  header
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, 16000, Endian.little)
    ..setUint32(28, 32000, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, data.lengthInBytes, Endian.little);
  return Uint8List.fromList([...header.buffer.asUint8List(), ...data.buffer.asUint8List()]);
}

/// Microphone + BHASHINI ASR stand-in: "hears" [nextTranscript].
class FakeVoiceInput {
  String nextTranscript = 'नमस्ते';
  bool recording = false;
  int starts = 0;
  final List<String> asrAudio = [];

  KalaSathiVoiceInput get input => KalaSathiVoiceInput(
        isRecording: () => recording,
        startRecording: () async {
          starts++;
          recording = true;
          return true;
        },
        stopRecording: () async {
          recording = false;
          return speechWav();
        },
        cancelRecording: () async => recording = false,
        transcribe: (audioBase64) async {
          asrAudio.add(audioBase64);
          return {'status': 'success', 'source': 'bhashini_live', 'language': 'hi', 'transcript': nextTranscript};
        },
      );
}

/// Records every turn the screen asks for and answers with [answer].
class FakeAsker {
  FakeAsker(this.answer);

  final FutureOr<KalaSathiTurnOutcome> Function(int call) answer;
  final List<String> messages = [];
  final List<List<KalaSathiMessage>> histories = [];

  Future<KalaSathiTurnOutcome> call({
    required String messageHi,
    List<KalaSathiMessage> history = const [],
  }) async {
    messages.add(messageHi);
    histories.add(List.of(history));
    return answer(messages.length);
  }
}

KalaSathiTurnOutcome ok(String replyHi, {String replyEn = 'reply', String userEn = 'question'}) =>
    KalaSathiTurnOutcome.success(
      KalaSathiTurnResult(replyHi: replyHi, replyEn: replyEn, userTextEn: userEn),
    );

/// Speech that finishes instantly.
class InstantSpeaker implements KalaSathiSpeaker {
  final List<String> spoken = [];

  @override
  Future<void> speak(String textHi) async => spoken.add(textHi);

  @override
  Future<void> stop() async {}
}

/// A speaker whose utterances the test finishes (or fails) by hand.
class ControlledSpeaker implements KalaSathiSpeaker {
  final List<String> spoken = [];
  final List<Completer<void>> pending = [];
  int stopCalls = 0;
  bool failNext = false;

  @override
  Future<void> speak(String textHi) {
    spoken.add(textHi);
    if (failNext) {
      failNext = false;
      return Future.error(const KalaSathiSpeechException('no Hindi voice'));
    }
    final done = Completer<void>();
    pending.add(done);
    return done.future;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    finishAll();
  }

  void finishAll() {
    for (final done in pending) {
      if (!done.isCompleted) done.complete();
    }
  }
}

Future<void> pumpKalaSathi(
  WidgetTester tester, {
  required FakeAsker asker,
  required KalaSathiSpeaker speaker,
  required FakeVoiceInput voice,
  Size size = const Size(1080, 2340), // the test phone's screen
  double pixelRatio = 2.8,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  final appState = http.runWithClient(
    () => AppState(),
    () => MockClient((_) async => http.Response(jsonEncode([]), 200)),
  );
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(
      home: KalaSathiAssistantScreen(
        askKalaSathi: asker.call,
        speaker: speaker,
        voiceInput: voice.input,
      ),
    ),
  ));
  await tester.pump();
}

Finder get micIdle => find.byIcon(Icons.mic_none);
Finder get micRecording => find.byIcon(Icons.mic);

/// The screen has endless ripple/glow animations, so never pumpAndSettle.
Future<void> tapAndWait(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// One spoken turn: tap the mic, "say" [transcript], tap the mic again.
Future<void> speakTurn(WidgetTester tester, FakeVoiceInput voice, String transcript) async {
  voice.nextTranscript = transcript;
  await tapAndWait(tester, micIdle);
  expect(micRecording, findsOneWidget, reason: 'recording should have started');
  await tapAndWait(tester, micRecording);
}

/// Lets an error SnackBar time out and animate away.
Future<void> waitOutSnackBar(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(seconds: 1));
  }
}
