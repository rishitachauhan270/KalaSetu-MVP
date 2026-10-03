import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

/// Real microphone audio capture for the "Speak product details" voice
/// input and its follow-up-question loop. Records mono 16kHz WAV — the
/// format the backend's Bhashini ASR endpoint expects — to a temporary
/// file, then returns the raw bytes so they can be base64-encoded and
/// posted to `/api/ai/bhashini/asr`.
class VoiceCaptureService {
  static final AudioRecorder _recorder = AudioRecorder();

  static bool _isRecording = false;

  static bool get isRecording => _isRecording;

  /// Starts recording. Returns false (without starting) if microphone
  /// permission is unavailable/denied.
  static Future<bool> startRecording() async {
    if (_isRecording) return true;

    final hasPermission = await _recorder.hasPermission();
    if (!hasPermission) {
      return false;
    }

    final tempDir = await getTemporaryDirectory();
    final filePath =
        '${tempDir.path}/kalasetu_voice_${DateTime.now().millisecondsSinceEpoch}.wav';

    await _recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.wav,
        sampleRate: 16000,
        numChannels: 1,
      ),
      path: filePath,
    );

    _isRecording = true;
    return true;
  }

  /// Stops recording and returns the captured audio bytes, or null if
  /// nothing was recorded / recording wasn't active.
  static Future<Uint8List?> stopRecording() async {
    if (!_isRecording) return null;

    _isRecording = false;

    final path = await _recorder.stop();
    if (path == null) return null;

    final file = File(path);
    if (!await file.exists()) return null;

    final bytes = await file.readAsBytes();

    // Clean up the temp recording file now that we have the bytes.
    try {
      await file.delete();
    } catch (_) {}

    return bytes;
  }

  /// Stops any in-progress recording without needing the bytes (used when
  /// the artisan navigates away or an error interrupts the flow mid-record).
  static Future<void> cancelRecording() async {
    if (!_isRecording) return;
    _isRecording = false;
    try {
      await _recorder.stop();
    } catch (_) {}
  }
}
