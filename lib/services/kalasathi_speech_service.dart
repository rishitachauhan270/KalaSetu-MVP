import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

/// Speaks KalaSathi's Hindi replies aloud, on the device.
///
/// An interface so the screen can be tested without a real TTS engine.
abstract class KalaSathiSpeaker {
  /// Speaks [textHi] and completes once speech has finished or was
  /// [stop]ped. Throws [KalaSathiSpeechException] if it could not be spoken.
  Future<void> speak(String textHi);

  /// Stops any speech in progress (a pending [speak] then completes).
  Future<void> stop();
}

class KalaSathiSpeechException implements Exception {
  final String message;
  const KalaSathiSpeechException(this.message);

  @override
  String toString() => 'KalaSathiSpeechException: $message';
}

/// [KalaSathiSpeaker] backed by the app's existing flutter_tts, with the same
/// Hindi settings as the product-upload voice flow's spoken questions.
class FlutterTtsKalaSathiSpeaker implements KalaSathiSpeaker {
  static const String locale = 'hi-IN';
  static const double speechRate = 0.45;

  FlutterTtsKalaSathiSpeaker({FlutterTts? tts}) : _tts = tts ?? FlutterTts() {
    // With awaitSpeakCompletion(true), flutter_tts 4.2.5 on Android never
    // resolves speak() when the engine reports an error — without this
    // handler a failed utterance would leave the screen "speaking" forever.
    _tts.setErrorHandler((message) {
      _finish(KalaSathiSpeechException('Text-to-speech error: $message'));
    });
  }

  final FlutterTts _tts;
  Completer<void>? _current;

  void _finish([KalaSathiSpeechException? error]) {
    final current = _current;
    if (current == null || current.isCompleted) return;
    _current = null;
    if (error == null) {
      current.complete();
    } else {
      current.completeError(error);
    }
  }

  @override
  Future<void> speak(String textHi) async {
    await stop();

    // Engine-wide settings: set on every utterance, exactly like the upload
    // screen does, since both screens share the one native TTS engine.
    final languageSet = await _tts.setLanguage(locale);
    if (languageSet != 1) {
      throw const KalaSathiSpeechException(
        'Hindi (hi-IN) speech is not available on this device.',
      );
    }
    await _tts.setSpeechRate(speechRate);
    await _tts.awaitSpeakCompletion(true);

    final completer = Completer<void>();
    _current = completer;

    _tts.speak(textHi).then((result) {
      // 1 = spoken to the end. 0 also comes back after stop(), but stop()
      // has already completed the utterance by then.
      _finish(result == 1
          ? null
          : const KalaSathiSpeechException('Text-to-speech did not speak the reply.'));
    }, onError: (Object e) {
      _finish(KalaSathiSpeechException('Text-to-speech failed: $e'));
    });

    return completer.future;
  }

  @override
  Future<void> stop() async {
    _finish();
    await _tts.stop();
  }
}
