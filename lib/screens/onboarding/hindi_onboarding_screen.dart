import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/kalasathi_speech_service.dart';
import '../../services/speech_detection.dart';
import '../../theme/app_theme.dart';
import '../../widgets/active_voice_ripple.dart';
import '../../widgets/decorative_background.dart';
import '../common/kalasathi_assistant_screen.dart' show KalaSathiVoiceInput;

/// Voice language onboarding — the first screen of the app on every launch,
/// before login and role selection: the user speaks anything into the mic;
/// once real speech is detected, the app confirms in Hindi (spoken), saves
/// Hindi and the onboarding's completion — after which [FirstLaunchGate]
/// shows the (now Hindi) authentication screen.
///
/// Nothing that is said is understood, transcribed or sent anywhere: the
/// recording only feeds the on-device [kalaSathiHasSpeech] level check and
/// is then discarded.
class HindiOnboardingScreen extends StatefulWidget {
  const HindiOnboardingScreen({super.key, this.voiceInput, this.speaker});

  /// For tests; defaults to [KalaSathiVoiceInput.device] (the app's
  /// VoiceCaptureService). Its `transcribe` is never used here.
  final KalaSathiVoiceInput? voiceInput;

  /// For tests; defaults to the device's flutter_tts (Hindi).
  final KalaSathiSpeaker? speaker;

  /// Spoken (and shown) once speech has been detected.
  static const String confirmationHi = 'आपका ऐप अब हिंदी में अनुकूलित है।';

  /// The way forward when the mic can't be used or nothing was heard.
  static const String continueWithoutSpeakingHi = 'बिना बोले आगे बढ़ें';

  /// A recording stops by itself after this long.
  static const Duration maxListening = Duration(seconds: 6);

  /// The confirmation is given up on after this long (the app continues).
  static const Duration speechTimeout = Duration(seconds: 12);

  @override
  State<HindiOnboardingScreen> createState() => _HindiOnboardingScreenState();
}

enum _Phase { idle, starting, listening, confirming }

class _HindiOnboardingScreenState extends State<HindiOnboardingScreen> {
  static const String _nothingHeardHi = 'कुछ सुनाई नहीं दिया। माइक दबाकर फिर से बोलें।';
  static const String _micPermissionHi = 'माइक की अनुमति नहीं मिली।';
  static const String _micErrorHi = 'माइक शुरू नहीं हो सका।';
  static const String _micSemanticsHi = 'माइक';

  _Phase _phase = _Phase.idle;

  /// Why the last attempt didn't work (Hindi); the fallback is shown with it.
  String? _problem;

  Timer? _autoStop;
  bool _finished = false;

  KalaSathiVoiceInput get _voice => widget.voiceInput ?? KalaSathiVoiceInput.device;

  KalaSathiSpeaker? _speakerInstance;
  KalaSathiSpeaker get _speaker =>
      _speakerInstance ??= widget.speaker ?? FlutterTtsKalaSathiSpeaker();

  // Cached so the language can still be saved after the screen is gone.
  late AppState _appState;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _appState = Provider.of<AppState>(context, listen: false);
  }

  @override
  void dispose() {
    _autoStop?.cancel();
    if (_phase == _Phase.listening) _voice.cancelRecording();
    _speakerInstance?.stop();
    super.dispose();
  }

  Future<void> _onMicTap() async {
    switch (_phase) {
      case _Phase.idle:
        await _startListening();
      case _Phase.listening:
        await _stopAndCheck();
      case _Phase.starting:
      case _Phase.confirming:
        return;
    }
  }

  Future<void> _startListening() async {
    // Another screen owns the shared recorder — never take it over.
    if (_voice.isRecording()) {
      setState(() => _problem = _micErrorHi);
      return;
    }

    setState(() {
      _phase = _Phase.starting;
      _problem = null;
    });

    bool started;
    try {
      started = await _voice.startRecording();
    } catch (e) {
      debugPrint('[HindiOnboarding] startRecording failed: $e');
      await _voice.cancelRecording();
      if (mounted) {
        setState(() {
          _phase = _Phase.idle;
          _problem = _micErrorHi;
        });
      }
      return;
    }

    if (!mounted) {
      if (started) await _voice.cancelRecording();
      return;
    }

    if (!started) {
      setState(() {
        _phase = _Phase.idle;
        _problem = _micPermissionHi;
      });
      return;
    }

    setState(() => _phase = _Phase.listening);
    _autoStop = Timer(HindiOnboardingScreen.maxListening, _stopAndCheck);
  }

  Future<void> _stopAndCheck() async {
    if (_phase != _Phase.listening) return;
    _autoStop?.cancel();
    setState(() => _phase = _Phase.starting);

    bool heardSpeech;
    try {
      final audio = await _voice.stopRecording();
      // Only the loudness of the recording is checked, on the device; the
      // audio itself is dropped right here.
      heardSpeech = audio != null && kalaSathiHasSpeech(audio);
    } catch (e) {
      debugPrint('[HindiOnboarding] stopRecording failed: $e');
      heardSpeech = false;
    }

    if (!mounted) return;

    if (!heardSpeech) {
      setState(() {
        _phase = _Phase.idle;
        _problem = _nothingHeardHi;
      });
      return;
    }

    setState(() => _phase = _Phase.confirming);
    await _confirmInHindi();
    await _finish();
  }

  /// Speaks the confirmation. Any failure or timeout only means the artisan
  /// doesn't hear it — onboarding always continues.
  Future<void> _confirmInHindi() async {
    try {
      await _speaker
          .speak(HindiOnboardingScreen.confirmationHi)
          .timeout(HindiOnboardingScreen.speechTimeout);
    } on TimeoutException {
      debugPrint('[HindiOnboarding] confirmation speech timed out');
      await _speaker.stop();
    } catch (e) {
      debugPrint('[HindiOnboarding] confirmation speech failed: $e');
    }
  }

  /// Saves Hindi + completion; [FirstLaunchGate] then replaces this screen
  /// with the authentication screen. completeVoiceOnboarding() never throws.
  Future<void> _finish() async {
    if (_finished) return;
    _finished = true;
    await _appState.completeVoiceOnboarding();
  }

  Future<void> _continueWithoutSpeaking() async {
    if (_phase == _Phase.listening) {
      _autoStop?.cancel();
      await _voice.cancelRecording();
    }
    await _finish();
  }

  @override
  Widget build(BuildContext context) {
    final listening = _phase == _Phase.listening;
    final confirming = _phase == _Phase.confirming;
    // The screen is the microphone alone — no heading or instructions. Text
    // appears only after a problem (mic unavailable / nothing heard), with
    // the way forward, so nobody can get stuck here.
    final problem = (listening || confirming) ? null : _problem;

    return Scaffold(
      body: DecorativeBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
            // Full width: DecorativeBackground's Stack gives its child loose
            // constraints, so without this the Column shrinks to the mic's
            // width and sits at the left edge.
            child: SizedBox(
              width: double.infinity,
              child: Column(
              children: [
                const Spacer(),
                Semantics(
                  label: _micSemanticsHi,
                  button: true,
                  child: GestureDetector(
                    key: const Key('onboarding-mic'),
                    onTap: _onMicTap,
                    child: ActiveVoiceRipple(
                      isActive: listening,
                      ringColor: AppTheme.terracotta,
                      minRadius: 60,
                      maxRadius: 120,
                      ringCount: 3,
                      child: Container(
                        width: 120,
                        height: 120,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            colors: confirming
                                ? const [AppTheme.forestGreen, AppTheme.forestGreenDark]
                                : const [Color(0xFFE08D45), AppTheme.terracotta],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.terracotta.withValues(alpha: 0.4),
                              blurRadius: 20,
                              spreadRadius: 2,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child: Icon(
                          confirming
                              ? Icons.check_rounded
                              : listening
                                  ? Icons.mic
                                  : Icons.mic_none,
                          size: 56,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                if (problem != null) ...[
                  const SizedBox(height: 40),
                  Text(
                    problem,
                    key: const Key('onboarding-status'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                      color: AppTheme.terracotta,
                      height: 1.4,
                    ),
                  ),
                ],
                if (confirming) ...[
                  const SizedBox(height: 40),
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: AppTheme.forestGreen,
                    ),
                  ),
                ],
                const Spacer(),
                if (_problem != null && !confirming)
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: OutlinedButton(
                      onPressed: _continueWithoutSpeaking,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.forestGreen,
                        side: const BorderSide(color: AppTheme.forestGreen, width: 1.3),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(25),
                        ),
                      ),
                      child: const Text(
                        HindiOnboardingScreen.continueWithoutSpeakingHi,
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
