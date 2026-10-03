import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';

/// Builds a 16kHz mono 16-bit PCM WAV exactly like VoiceCaptureService
/// records, from per-sample amplitudes.
Uint8List _wav(List<int> samples) {
  final data = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    data.setInt16(i * 2, samples[i], Endian.little);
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
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little); // PCM
  header.setUint16(22, 1, Endian.little); // mono
  header.setUint32(24, 16000, Endian.little);
  header.setUint32(28, 32000, Endian.little);
  header.setUint16(32, 2, Endian.little);
  header.setUint16(34, 16, Endian.little);
  ascii(36, 'data');
  header.setUint32(40, data.lengthInBytes, Endian.little);

  return Uint8List.fromList([
    ...header.buffer.asUint8List(),
    ...data.buffer.asUint8List(),
  ]);
}

List<int> _tone(int sampleCount, int amplitude) => List.generate(
      sampleCount,
      (i) => (amplitude * math.sin(2 * math.pi * 220 * i / 16000)).round(),
    );

void main() {
  group('kalaSathiHasSpeech', () {
    test('pure silence is never treated as speech', () {
      expect(kalaSathiHasSpeech(_wav(List.filled(32000, 0))), isFalse);
    });

    test('low background noise is not speech', () {
      expect(kalaSathiHasSpeech(_wav(_tone(32000, 150))), isFalse);
    });

    test('a single mic-tap click is not speech', () {
      final samples = List.filled(32000, 0);
      for (var i = 0; i < 320; i++) {
        samples[i] = 20000;
      }
      expect(kalaSathiHasSpeech(_wav(samples)), isFalse);
    });

    test('voice-level audio is speech', () {
      final samples = [
        ...List.filled(8000, 0),
        ..._tone(16000, 4000),
        ...List.filled(8000, 0),
      ];
      expect(kalaSathiHasSpeech(_wav(samples)), isTrue);
    });

    test('malformed bytes without a data chunk are not speech', () {
      expect(kalaSathiHasSpeech(Uint8List(100)), isFalse);
    });
  });
}
