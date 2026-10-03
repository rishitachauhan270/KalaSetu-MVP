import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/kalasathi_speech_service.dart';
import '../common/kalasathi_assistant_screen.dart' show KalaSathiVoiceInput;
import 'hindi_onboarding_screen.dart';

/// The app's single entry decision: on every launch, until the voice
/// onboarding is completed in this run ([AppState.voiceOnboardingCompleted]),
/// [HindiOnboardingScreen] is shown INSTEAD of [child] — the whole app
/// (navigator, auth screen, every route, including a deep link such as
/// `/artisan`), so nothing can be reached around it. Completing it rebuilds
/// this gate into [child], which opens on `/` (the authentication screen).
class FirstLaunchGate extends StatelessWidget {
  const FirstLaunchGate({
    super.key,
    required this.child,
    this.voiceInput,
    this.speaker,
  });

  final Widget child;

  /// For tests; passed on to [HindiOnboardingScreen].
  final KalaSathiVoiceInput? voiceInput;

  /// For tests; passed on to [HindiOnboardingScreen].
  final KalaSathiSpeaker? speaker;

  @override
  Widget build(BuildContext context) {
    final completed = context.select<AppState, bool>((s) => s.voiceOnboardingCompleted);

    if (completed) return child;
    return HindiOnboardingScreen(voiceInput: voiceInput, speaker: speaker);
  }
}
