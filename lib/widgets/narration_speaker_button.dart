import 'dart:async';

import 'package:flutter/material.dart';

import '../services/kalasathi_speech_service.dart';
import '../theme/app_theme.dart';
import 'accessible_speaker_button.dart';

/// The artisan screens' speaker button: reads the current screen aloud
/// (Hindi) through the app's existing [KalaSathiSpeaker] TTS — nothing is
/// shown on screen. [narration] is built at tap time, so it always describes
/// what the screen shows right then.
///
/// Tap to start; tap again to stop. It never speaks twice at once, stops when
/// the screen goes away, and never navigates, changes state or calls an API.
class NarrationSpeakerButton extends StatefulWidget {
  const NarrationSpeakerButton({
    super.key,
    required this.narration,
    this.tooltip,
    this.size = 44.0,
    this.glowColor = const Color(0xFFC85A32),
    this.iconColor = AppTheme.terracotta,
    this.enabled = true,
    this.speaker,
  });

  final String Function() narration;
  final String? tooltip;
  final double size;
  final Color glowColor;
  final Color iconColor;

  /// False while the screen itself is using the mic/voice, so the narration
  /// never talks over (or into) it. Stopping still works.
  final bool enabled;

  /// For tests; defaults to the device's flutter_tts (Hindi).
  final KalaSathiSpeaker? speaker;

  @override
  State<NarrationSpeakerButton> createState() => _NarrationSpeakerButtonState();
}

class _NarrationSpeakerButtonState extends State<NarrationSpeakerButton> {
  KalaSathiSpeaker? _speakerInstance;
  KalaSathiSpeaker get _speaker =>
      _speakerInstance ??= widget.speaker ?? FlutterTtsKalaSathiSpeaker();

  bool _speaking = false;

  // Incremented on every start/stop, so a finished older narration never
  // changes the state of a newer one.
  int _run = 0;

  @override
  void dispose() {
    _run++;
    _speakerInstance?.stop();
    super.dispose();
  }

  Future<void> _onTap() async {
    if (_speaking) {
      _run++;
      setState(() => _speaking = false);
      await _speaker.stop();
      return;
    }
    if (!widget.enabled) return;

    final text = widget.narration();
    final run = ++_run;
    setState(() => _speaking = true);

    try {
      // Generous upper bound (~5 Hindi chars/s at the slow speech rate) so
      // an engine that never reports back can't leave it "speaking".
      await _speaker.speak(text).timeout(Duration(seconds: 20 + text.length ~/ 5));
    } on TimeoutException {
      await _speaker.stop();
    } catch (e) {
      debugPrint('[NarrationSpeakerButton] narration failed: $e');
    }

    if (!mounted || run != _run) return;
    setState(() => _speaking = false);
  }

  @override
  Widget build(BuildContext context) {
    return AccessibleSpeakerButton(
      textToRead: '', // spoken via onSpeak, never displayed
      tooltip: widget.tooltip,
      onSpeak: _onTap,
      speaking: _speaking,
      size: widget.size,
      glowColor: widget.glowColor,
      iconColor: widget.iconColor,
    );
  }
}
