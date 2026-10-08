import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../l10n/artisan_narration.dart';
import '../services/kalasathi_speech_service.dart';
import '../theme/app_theme.dart';
import 'accessible_speaker_button.dart';
import 'narration_highlight.dart';

/// The artisan screens' speaker button: reads the current screen aloud
/// (Hindi) through the app's existing [KalaSathiSpeaker] TTS — nothing is
/// shown on screen. [narration] (or [segments]) is built at tap time, so it
/// always describes what the screen shows right then.
///
/// With [segments], the control each part talks about is highlighted (see
/// NarrationHighlightTarget) while the TTS engine reports speaking that part.
///
/// Tap to start; tap again to stop. It never speaks twice at once, stops when
/// the screen goes away, and never navigates, changes state or calls an API.
class NarrationSpeakerButton extends StatefulWidget {
  const NarrationSpeakerButton({
    super.key,
    this.narration,
    this.segments,
    this.tooltip,
    this.size = 44.0,
    this.glowColor = const Color(0xFFC85A32),
    this.iconColor = AppTheme.terracotta,
    this.enabled = true,
    this.speaker,
  }) : assert((narration == null) != (segments == null),
            'Pass exactly one of narration or segments');

  final String Function()? narration;

  /// The narration split into parts with the controls they talk about;
  /// spoken as [NarrationSegment.join] of them.
  final List<NarrationSegment> Function()? segments;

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

  // Whether this button set the current highlight (so it clears only its own).
  bool _highlighting = false;

  @override
  void dispose() {
    _run++;
    _clearHighlight();
    _speakerInstance?.stop();
    super.dispose();
  }

  void _setHighlight(Set<String> targets) {
    _highlighting = true;
    if (!setEquals(NarrationHighlight.active.value, targets)) {
      NarrationHighlight.active.value = targets;
    }
  }

  void _clearHighlight() {
    final speaker = _speakerInstance;
    if (speaker is ProgressReportingSpeaker) speaker.onWordStart = null;
    if (!_highlighting) return;
    _highlighting = false;
    NarrationHighlight.active.value = const {};
  }

  /// Follows the engine's word offsets through [segments]: the controls of
  /// the segment containing the word being spoken are highlighted.
  void _followSegments(List<NarrationSegment> segments, int run) {
    final speaker = _speaker;
    if (speaker is! ProgressReportingSpeaker) return;

    final ends = <int>[];
    var offset = 0;
    for (final segment in segments) {
      offset += segment.text.length;
      ends.add(offset);
      offset += 1; // the joining space
    }

    speaker.onWordStart = (start) {
      if (!mounted || run != _run) return;
      var index = ends.indexWhere((end) => start < end);
      if (index < 0) index = segments.length - 1;
      _setHighlight(segments[index].targets);
    };
  }

  Future<void> _onTap() async {
    if (_speaking) {
      _run++;
      _clearHighlight();
      setState(() => _speaking = false);
      await _speaker.stop();
      return;
    }
    if (!widget.enabled) return;

    final segments = widget.segments?.call();
    final text = segments != null ? NarrationSegment.join(segments) : widget.narration!();
    final run = ++_run;
    setState(() => _speaking = true);
    if (segments != null) _followSegments(segments, run);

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
    _clearHighlight();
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
