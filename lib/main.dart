import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme/app_theme.dart';
import 'providers/app_state.dart';
import 'services/artisan_language_store.dart';
import 'services/kalasathi_speech_service.dart';
import 'services/voice_onboarding_store.dart';
import 'screens/auth/welcome_auth_screen.dart';
import 'screens/artisan/artisan_dashboard_screen.dart';
import 'screens/customer/customer_home_screen.dart';
import 'screens/common/kalasathi_assistant_screen.dart';
import 'screens/onboarding/first_launch_gate.dart';
import 'widgets/responsive_shell.dart';

/// Development only: `flutter run --dart-define=RESET_VOICE_ONBOARDING=true`
/// forgets the saved language (and the onboarding's diagnostic flag) on
/// start-up, so the app behaves like a fresh install. Never set in a normal
/// build. (Not needed to see the voice screen: it opens on every launch.)
const bool _resetVoiceOnboarding =
    bool.fromEnvironment('RESET_VOICE_ONBOARDING', defaultValue: false);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (_resetVoiceOnboarding) {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(SharedPreferencesVoiceOnboardingStore.key);
      await prefs.remove(SharedPreferencesArtisanLanguageStore.key);
    } catch (e) {
      debugPrint('[main] could not reset the voice onboarding: $e');
    }
  }

  // Read before the first frame, so the app never starts in the wrong
  // language. (Never throws.) The voice onboarding is deliberately NOT
  // skipped from saved state: every launch opens on it.
  final artisanLanguage =
      await const SharedPreferencesArtisanLanguageStore().load();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => AppState(initialArtisanLanguage: artisanLanguage),
        ),
      ],
      child: const KalaSetuApp(),
    ),
  );
}

class KalaSetuApp extends StatelessWidget {
  const KalaSetuApp({super.key, this.onboardingVoiceInput, this.onboardingSpeaker});

  /// For tests; the first-launch onboarding's microphone and speaker.
  final KalaSathiVoiceInput? onboardingVoiceInput;
  final KalaSathiSpeaker? onboardingSpeaker;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KalaSetu - ArtisanX',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      initialRoute: '/',
      builder: (context, child) {
        // The voice onboarding replaces the whole app on every launch until
        // it is completed in this session (outside the desktop shell, so
        // none of its buttons are visible behind it either).
        return FirstLaunchGate(
          voiceInput: onboardingVoiceInput,
          speaker: onboardingSpeaker,
          child: ResponsiveShell(child: child ?? const SizedBox()),
        );
      },
      routes: {
        '/': (context) => const WelcomeAuthScreen(),
        '/artisan': (context) => const ArtisanDashboardScreen(),
        '/customer': (context) => const CustomerHomeScreen(),
        '/kalasathi': (context) => const KalaSathiAssistantScreen(),
      },
    );
  }
}
