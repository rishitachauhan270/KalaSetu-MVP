import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/artisan_strings.dart';
import '../../models/kalasathi_turn_model.dart';
import '../../theme/app_theme.dart';
import '../../services/api_service.dart';
import '../../services/kalasathi_speech_service.dart';
import '../../services/speech_detection.dart';
import '../../services/voice_capture_service.dart';
import '../../providers/app_state.dart';
import '../../widgets/active_voice_ripple.dart';
import '../../widgets/accessible_speaker_button.dart';

// Moved to the shared speech_detection service; re-exported so existing
// imports of it from this screen keep working.
export '../../services/speech_detection.dart' show kalaSathiHasSpeech;

/// One KalaSathi conversation turn (see [ApiService.kalaSathiTurn]).
typedef KalaSathiAsker = Future<KalaSathiTurnOutcome> Function({
  required String messageHi,
  List<KalaSathiMessage> history,
});

/// The microphone + Hindi speech recognition the screen uses: by default the
/// app's [VoiceCaptureService] and the existing BHASHINI ASR endpoint.
/// Replaceable only so tests can drive a whole voice turn without a device.
class KalaSathiVoiceInput {
  const KalaSathiVoiceInput({
    required this.isRecording,
    required this.startRecording,
    required this.stopRecording,
    required this.cancelRecording,
    required this.transcribe,
  });

  final bool Function() isRecording;
  final Future<bool> Function() startRecording;
  final Future<Uint8List?> Function() stopRecording;
  final Future<void> Function() cancelRecording;

  /// BHASHINI ASR of base64 WAV audio (the backend's response map, or null).
  final Future<Map<String, dynamic>?> Function(String audioBase64) transcribe;

  // KalaSathi conversations are Hindi-only. The language is always pinned
  // (never auto-detected): BHASHINI audio language-ID on short clips was
  // observed live to misdetect Hindi as Telugu — see the same pinning in
  // the upload screen's voice flow.
  static const String asrLanguage = 'hi';

  static final KalaSathiVoiceInput device = KalaSathiVoiceInput(
    isRecording: () => VoiceCaptureService.isRecording,
    startRecording: VoiceCaptureService.startRecording,
    stopRecording: VoiceCaptureService.stopRecording,
    cancelRecording: VoiceCaptureService.cancelRecording,
    transcribe: (audioBase64) => ApiService.bhashiniSpeechToText(
      audioBase64: audioBase64,
      language: asrLanguage,
    ),
  );
}

class KalaSathiAssistantScreen extends StatefulWidget {
  const KalaSathiAssistantScreen({
    super.key,
    this.askKalaSathi,
    this.speaker,
    this.voiceInput,
    this.strings,
  });

  /// For tests; defaults to ApiService.kalaSathiTurn.
  final KalaSathiAsker? askKalaSathi;

  /// For tests; defaults to the device's flutter_tts (Hindi).
  final KalaSathiSpeaker? speaker;

  /// For tests; defaults to [KalaSathiVoiceInput.device].
  final KalaSathiVoiceInput? voiceInput;

  /// Artisan-side labels (opened from an artisan screen); null keeps the
  /// existing English labels. KalaSathi's Hindi replies are never affected.
  final ArtisanStrings? strings;

  @override
  State<KalaSathiAssistantScreen> createState() =>
      _KalaSathiAssistantScreenState();
}

class _KalaSathiAssistantScreenState extends State<KalaSathiAssistantScreen> {
  bool _isListening = false;
  bool _isThinking = false;
  String _userQuery = '';
  late String _assistantReply = _s?.kalaSathiGreeting ??
      'Namaste! I am KalaSathi, your craft companion. Tap the microphone and speak to get voice and AI support.';

  ArtisanStrings? get _s => widget.strings;

  KalaSathiVoiceInput get _voice =>
      widget.voiceInput ?? KalaSathiVoiceInput.device;

  // 16kHz mono 16-bit WAV is 32,000 bytes/second plus a 44-byte header, so
  // anything under ~0.3s is an instant tap-and-stop, not real speech.
  static const int _minSpeechBytes = 44 + 9600;

  // Incremented whenever a new turn starts or the screen is reset, so a
  // slow ASR/answer response from an older turn can never overwrite a newer
  // one.
  int _turnId = 0;

  bool _isStartingRecording = false;

  // The recent conversation, kept only in memory for this screen (closing
  // it starts a fresh conversation). Only completed turns are appended, so
  // a failed turn is simply retried with the same history.
  final List<KalaSathiMessage> _history = [];
  static const int _maxHistoryInMemory = 20;

  // True while KalaSathi is speaking a reply. No recording or new turn can
  // start meanwhile; tapping the mic only stops the speech.
  bool _isSpeaking = false;

  // Incremented whenever speech starts or is stopped, so a finished/failed
  // older utterance never changes the state of a newer one.
  int _speechId = 0;

  KalaSathiSpeaker? _speakerInstance;
  KalaSathiSpeaker get _speaker =>
      _speakerInstance ??= widget.speaker ?? FlutterTtsKalaSathiSpeaker();

  // AppState is cached so dispose() can reset the shared listening flag
  // without looking up an ancestor from a defunct context.
  AppState? _appState;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _appState = Provider.of<AppState>(context, listen: false);
  }

  @override
  void dispose() {
    _turnId++;
    _speechId++;
    // Only stops speech if this screen ever created/used a speaker.
    _speakerInstance?.stop();
    if (_isListening) {
      // Only this screen's own recording is cancelled — _isListening is
      // never set when another screen already owned the microphone.
      _voice.cancelRecording();
      final appState = _appState;
      // Deferred: notifying listeners while the tree is being finalized
      // would rebuild the floating KalaSathi button mid-unmount.
      Future.microtask(() => appState?.setVoiceAssistantActive(false));
    }
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppTheme.terracotta,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  /// Sends [messageHi] with the recent conversation and shows the reply.
  /// On failure the artisan's own words stay on screen and nothing is
  /// added to the conversation, so they can simply try again.
  Future<void> _askKalaSathi(String messageHi, int turn) async {
    final ask = widget.askKalaSathi ?? ApiService.kalaSathiTurn;
    final outcome = await ask(
      messageHi: messageHi,
      history: List.unmodifiable(_history),
    );

    if (!mounted || turn != _turnId) return;

    final result = outcome.result;
    if (result == null) {
      setState(() => _isThinking = false);
      _showError(
        outcome.errorMessage ??
            _s?.kalaSathiCouldNotAnswer ??
            'KalaSathi could not answer right now. Please try again.',
      );
      return;
    }

    setState(() {
      _history
        ..add(
          KalaSathiMessage(
            role: KalaSathiMessage.user,
            textHi: messageHi,
            textEn: result.userTextEn,
          ),
        )
        ..add(
          KalaSathiMessage(
            role: KalaSathiMessage.assistant,
            textHi: result.replyHi,
            textEn: result.replyEn,
          ),
        );
      if (_history.length > _maxHistoryInMemory) {
        _history.removeRange(0, _history.length - _maxHistoryInMemory);
      }
      _assistantReply = result.replyHi;
      _isThinking = false;
    });

    // Starts speaking in this same frame, so there is no gap in which the
    // mic could start a new turn over the reply.
    unawaited(_speak(result.replyHi));
  }

  /// Speaks [textHi] aloud. The written reply always stays on screen; a
  /// speech failure is only reported, never retried or replaced.
  Future<void> _speak(String textHi) async {
    if (!mounted) return;
    final speech = ++_speechId;
    setState(() => _isSpeaking = true);

    // Generous upper bound (~5 Hindi chars/s at the slow speech rate) so a
    // TTS engine that never reports back can't lock the mic forever.
    final limit = Duration(seconds: 20 + textHi.length ~/ 5);
    String? error;
    try {
      await _speaker.speak(textHi).timeout(limit);
    } on TimeoutException {
      error = _s?.kalaSathiStoppedSpeaking ??
          'KalaSathi stopped speaking unexpectedly.';
      await _speaker.stop();
    } on KalaSathiSpeechException catch (e) {
      debugPrint('[KalaSathi] $e');
      error = _s?.kalaSathiCouldNotSpeak ??
          'KalaSathi could not speak the answer aloud.';
    } catch (e) {
      debugPrint('[KalaSathi] speech failed: $e');
      error = _s?.kalaSathiCouldNotSpeak ??
          'KalaSathi could not speak the answer aloud.';
    }

    if (!mounted || speech != _speechId) return;
    setState(() => _isSpeaking = false);
    if (error != null) {
      _showError(
        _s?.kalaSathiSpeechErrorHint(error) ??
            '$error You can read it above or tap the speaker to try again.',
      );
    }
  }

  void _stopSpeaking() {
    if (!_isSpeaking) return;
    _speechId++;
    _speaker.stop();
    setState(() => _isSpeaking = false);
  }

  /// The existing speaker button: replays the latest reply, or stops it.
  void _onSpeakerTap() {
    if (_isListening || _isThinking || _isStartingRecording) return;
    if (_isSpeaking) {
      _stopSpeaking();
    } else {
      _speak(_assistantReply);
    }
  }

  void _toggleListening() async {
    // While KalaSathi is speaking, the mic only interrupts the speech — it
    // never starts a recording over it. The next tap starts the next turn.
    if (_isSpeaking) {
      _stopSpeaking();
      return;
    }
    if (_isListening) {
      await _stopAndTranscribe();
    } else {
      await _startListening();
    }
  }

  Future<void> _startListening() async {
    // No new recording while a previous one is still being transcribed, or
    // while the recorder is still starting from a quick double tap.
    if (_isThinking || _isStartingRecording || _isSpeaking) return;

    // Another screen (e.g. the product upload screen this one is pushed on
    // top of) already owns the shared recorder — never hijack its recording.
    if (_voice.isRecording()) {
      _showError(
        _s?.kalaSathiMicInUse ??
            'The microphone is already in use. Please finish the other '
                'recording and try again.',
      );
      return;
    }

    final turn = ++_turnId;

    bool started;
    _isStartingRecording = true;
    try {
      started = await _voice.startRecording();
    } catch (e) {
      debugPrint('[KalaSathi] startRecording failed: $e');
      await _voice.cancelRecording();
      if (mounted && turn == _turnId) {
        _showError(
          _s?.kalaSathiCouldNotStartRecording ??
              'Could not start recording. Please try again.',
        );
      }
      return;
    } finally {
      _isStartingRecording = false;
    }

    if (!mounted || turn != _turnId) {
      // The screen was closed or reset while the recorder was starting.
      if (started) await _voice.cancelRecording();
      return;
    }

    if (!started) {
      _showError(
        _s?.kalaSathiMicPermissionNeeded ??
            'Microphone permission is needed to talk to KalaSathi. Please '
                'allow microphone access and try again.',
      );
      return;
    }

    setState(() {
      _isListening = true;
      _userQuery = _s?.kalaSathiListeningPlaceholder ??
          'Listening to your voice (Bhashini)...';
    });
    _appState?.setVoiceAssistantActive(true);
  }

  Future<void> _stopAndTranscribe() async {
    final turn = ++_turnId;

    setState(() {
      _isListening = false;
      _isThinking = true;
    });
    _appState?.setVoiceAssistantActive(false);

    // Only reached on a failed turn: clears the "Listening..." placeholder
    // so no text that wasn't actually recognized stays on screen.
    void fail(String message) {
      if (!mounted || turn != _turnId) return;
      setState(() {
        _isThinking = false;
        _userQuery = '';
      });
      _showError(message);
    }

    try {
      final audioBytes = await _voice.stopRecording();

      if (audioBytes == null ||
          audioBytes.length < _minSpeechBytes ||
          !kalaSathiHasSpeech(audioBytes)) {
        fail(
          _s?.kalaSathiNothingHeard ??
              "I couldn't hear anything. Tap the mic, speak, then tap it again "
                  'when you are done.',
        );
        return;
      }

      final asrResult = await _voice.transcribe(base64Encode(audioBytes));

      if (!mounted || turn != _turnId) return;

      if (asrResult == null) {
        fail(
          _s?.speechServiceUnreachable ??
              'Unable to reach the speech recognition service. Please check '
                  'your connection and try again.',
        );
        return;
      }

      // Never trust "transcript" unless the backend reports success.
      final transcript = asrResult['transcript']?.toString().trim() ?? '';
      if (asrResult['status']?.toString() != 'success' || transcript.isEmpty) {
        final error = asrResult['error']?.toString();
        if (transcript.isEmpty &&
            (error == null ||
                error == 'no_speech_recognized' ||
                error == 'empty_output')) {
          fail(
            _s?.kalaSathiNotUnderstood ??
                "Sorry, I couldn't understand that. Please speak clearly and try again.",
          );
        } else {
          final backendMessage = asrResult['message']?.toString();
          fail(
            (backendMessage != null && backendMessage.isNotEmpty)
                ? backendMessage
                : _s?.speechRecognitionFailed ??
                    'Speech recognition failed. Please try again.',
          );
        }
        return;
      }

      // Show what was actually heard while KalaSathi thinks.
      setState(() => _userQuery = transcript);

      await _askKalaSathi(transcript, turn);
    } catch (e) {
      debugPrint('[KalaSathi] voice turn failed: $e');
      fail(
        _s?.kalaSathiVoiceFailed ??
            'Something went wrong while processing your voice. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF9F5EC), // Soft cream sand background
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          _s?.kalaSathiTitle ?? 'KalaSathi',
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: AppTheme.textDark,
            letterSpacing: 0.3,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () {
              // Discard any in-flight turn, recording or speech.
              _turnId++;
              _stopSpeaking();
              if (_isListening) {
                _voice.cancelRecording();
                _appState?.setVoiceAssistantActive(false);
              }
              setState(() {
                _history.clear();
                _isListening = false;
                _isThinking = false;
                _userQuery = '';
                _assistantReply = _s?.kalaSathiResetGreeting ??
                    'Namaste! I am KalaSathi. How can I help you today?';
              });
            },
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(flex: 1),

            // Center Microphone with Active Multi-Ring Concentric Ripple Animation
            Center(
              child: GestureDetector(
                onTap: _toggleListening,
                child: ActiveVoiceRipple(
                  isActive: _isListening,
                  ringColor: const Color(0xFFC85A32),
                  minRadius: 52,
                  maxRadius: 110,
                  ringCount: 3,
                  child: Container(
                    width: 104,
                    height: 104,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFFE08D45), Color(0xFFC85A32)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFC85A32).withOpacity(0.4),
                          blurRadius: 20,
                          spreadRadius: 2,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Icon(
                      _isListening ? Icons.mic : Icons.mic_none,
                      size: 46,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 16),
            Text(
              _isListening
                  ? _s?.kalaSathiStatusListening ??
                        'Listening via Bhashini Voice AI...'
                  : _isThinking
                  ? _s?.kalaSathiStatusThinking ?? 'KalaSathi is thinking...'
                  : _isSpeaking
                  ? _s?.kalaSathiStatusSpeaking ??
                        'KalaSathi is speaking... tap mic to stop'
                  : _s?.kalaSathiStatusIdle ??
                        'Tap mic to speak in any Indian language',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: _isListening ? AppTheme.terracotta : AppTheme.textMuted,
              ),
            ),

            const Spacer(flex: 1),

            // Assistant Speech Bubble / Answer Card
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                  border: Border.all(color: AppTheme.borderLight),
                ),
                // Live-researched answers can be long: past ~38% of the
                // screen the card scrolls instead of overflowing it.
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.38,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (_userQuery.isNotEmpty) ...[
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Icon(
                                Icons.person_pin,
                                size: 18,
                                color: AppTheme.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _userQuery,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontStyle: FontStyle.italic,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Divider(height: 20),
                        ],
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: AppTheme.terracotta.withOpacity(0.12),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                Icons.auto_awesome,
                                size: 16,
                                color: AppTheme.terracotta,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _assistantReply,
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.45,
                                  color: AppTheme.textDark,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            AccessibleSpeakerButton(
                              textToRead: _assistantReply,
                              tooltip: _s?.kalaSathiPlayReplyTooltip ??
                                  'Play reply aloud',
                              onSpeak: _onSpeakerTap,
                              size: 34,
                              glowColor: AppTheme.terracotta,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
