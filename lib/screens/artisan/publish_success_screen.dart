import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/artisan_narration.dart';
import '../../l10n/artisan_strings.dart';
import '../../services/kalasathi_speech_service.dart';
import '../../theme/app_theme.dart';

/// Full-screen green "published" confirmation shown after a product was
/// published successfully. No buttons: as soon as it is on screen it speaks
/// [ArtisanNarration.publishSuccess] and, [displayDuration] later, closes
/// itself (the caller then returns to मेरी कार्यशाला). Finishing the speech
/// early never closes it early; the back button is ignored meanwhile.
class PublishSuccessScreen extends StatefulWidget {
  const PublishSuccessScreen({
    super.key,
    this.speaker,
    this.displayDuration = defaultDisplayDuration,
  });

  static const Duration defaultDisplayDuration = Duration(seconds: 5);

  /// For tests; defaults to the device's flutter_tts (Hindi).
  final KalaSathiSpeaker? speaker;

  final Duration displayDuration;

  /// A fading full-screen route for this screen.
  static Route<void> route({KalaSathiSpeaker? speaker}) => PageRouteBuilder<void>(
        pageBuilder: (context, animation, secondaryAnimation) =>
            PublishSuccessScreen(speaker: speaker),
        transitionsBuilder: (context, animation, secondaryAnimation, child) =>
            FadeTransition(opacity: animation, child: child),
      );

  @override
  State<PublishSuccessScreen> createState() => _PublishSuccessScreenState();
}

class _PublishSuccessScreenState extends State<PublishSuccessScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  late final Animation<double> _checkScale =
      CurvedAnimation(parent: _entrance, curve: Curves.elasticOut);
  late final Animation<double> _fade = CurvedAnimation(
    parent: _entrance,
    curve: const Interval(0.0, 0.5, curve: Curves.easeOut),
  );

  KalaSathiSpeaker? _speakerInstance;
  Timer? _closeTimer;

  @override
  void initState() {
    super.initState();
    _entrance.forward();
    // Once the screen is actually on screen: speak and start the countdown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _closeTimer = Timer(widget.displayDuration, _close);
      _speak();
    });
  }

  Future<void> _speak() async {
    final speaker = _speakerInstance =
        widget.speaker ?? FlutterTtsKalaSathiSpeaker();
    try {
      await speaker.speak(ArtisanNarration.publishSuccess);
    } catch (e) {
      debugPrint('[PublishSuccessScreen] narration failed: $e');
    }
  }

  void _close() {
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _speakerInstance?.stop();
    _entrance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = ArtisanStrings.of(context);

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: AppTheme.forestGreen,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ScaleTransition(
                    scale: _checkScale,
                    child: Container(
                      key: const Key('publish-success-check'),
                      width: 132,
                      height: 132,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.18),
                        border: Border.all(color: Colors.white, width: 4),
                      ),
                      child: const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 88,
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  FadeTransition(
                    opacity: _fade,
                    child: Text(
                      strings.publishSuccessMessage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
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
