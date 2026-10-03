import 'dart:math' as math;
import 'dart:typed_data';

// Used by the KalaSathi screen and the artisan Hindi onboarding.
/// Whether a 16-bit PCM WAV recording contains enough voice-level audio to
/// be worth sending to BHASHINI ASR.
///
/// Needed because BHASHINI does not reject silence: 2s of pure digital
/// silence was observed live to come back as `status: success` with an
/// invented transcript ("अ है"). Counting loud 20ms frames (rather than one
/// peak sample) keeps the click of tapping the mic from counting as speech.
bool kalaSathiHasSpeech(
  Uint8List wav, {
  int frameRmsThreshold = 300,
  int minLoudFrames = 8,
}) {
  // Locate the "data" chunk instead of assuming a fixed 44-byte header.
  var offset = 12;
  var dataStart = -1;
  var dataLength = 0;
  while (offset + 8 <= wav.length) {
    final id = String.fromCharCodes(wav.sublist(offset, offset + 4));
    final size = ByteData.sublistView(
      wav,
      offset + 4,
      offset + 8,
    ).getUint32(0, Endian.little);
    if (id == 'data') {
      dataStart = offset + 8;
      dataLength = size;
      break;
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  if (dataStart < 0) return false;

  final end = (dataLength == 0 || dataStart + dataLength > wav.length)
      ? wav.length
      : dataStart + dataLength;
  final samples = ByteData.sublistView(wav, dataStart, end);
  final sampleCount = samples.lengthInBytes ~/ 2;

  const frameSize = 320; // 20ms at 16kHz
  var loudFrames = 0;
  for (var frame = 0; frame + frameSize <= sampleCount; frame += frameSize) {
    var sumSquares = 0.0;
    for (var i = frame; i < frame + frameSize; i++) {
      final s = samples.getInt16(i * 2, Endian.little);
      sumSquares += s * s;
    }
    if (math.sqrt(sumSquares / frameSize) >= frameRmsThreshold) {
      loudFrames++;
      if (loudFrames >= minLoudFrames) return true;
    }
  }
  return false;
}
