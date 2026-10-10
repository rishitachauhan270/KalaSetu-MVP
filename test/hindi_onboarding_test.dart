// Hindi voice onboarding: the first screen of the app on EVERY launch,
// before authentication and role selection. Afterwards (same session) the
// authentication screen is Hindi; the artisan side stays Hindi, the
// customer marketplace English. The mic, the TTS engine and the backend are faked; the app,
// screens and routing are the real ones.
import 'dart:convert';
import 'dart:typed_data';

import 'package:artisanx/config/demo_config.dart';
import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/auth_strings.dart';
import 'package:artisanx/main.dart';
import 'package:artisanx/main.dart' as app show main;
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/auth/welcome_auth_screen.dart';
import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/screens/onboarding/hindi_onboarding_screen.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:artisanx/services/artisan_language_store.dart';
import 'package:artisanx/services/kalasathi_speech_service.dart';
import 'package:artisanx/services/voice_onboarding_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kalasathi_test_support.dart'
    show ControlledSpeaker, FakeVoiceInput, InstantSpeaker, speechWav;

const _confirmation = 'आपका ऐप अब हिंदी में अनुकूलित है।';
const _continueWithoutSpeaking = 'बिना बोले आगे बढ़ें';

/// Backend stand-in recording every request. Login answers with a user of
/// [role]; product/order lists are empty; anything else is unavailable.
class _Backend {
  _Backend({this.role = 'artisan'});

  final String role;
  final List<String> requests = [];

  MockClient get client => MockClient((request) async {
        final path = request.url.path;
        requests.add(path);
        if (path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'access_token': 'test-token',
              'user': {'id': 7, 'name': 'Asha', 'phone': '+91 98765 43210', 'role': role},
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (path.endsWith('/products/') || path.endsWith('/orders/')) {
          return http.Response('[]', 200);
        }
        return http.Response('unavailable', 503);
      });

  /// Requests that could carry speech or text to the AI/speech services.
  Iterable<String> get aiRequests => requests.where((p) => p.contains('/ai/'));
}

/// A recording that is pure silence (header of [speechWav], data zeroed).
Uint8List _silentWav() => speechWav()..fillRange(44, speechWav().length, 0);

KalaSathiVoiceInput _voice({
  Future<bool> Function()? start,
  Future<Uint8List?> Function()? stop,
}) {
  var recording = false;
  return KalaSathiVoiceInput(
    isRecording: () => recording,
    startRecording: start ??
        () async {
          recording = true;
          return true;
        },
    stopRecording: stop ??
        () async {
          recording = false;
          return speechWav();
        },
    cancelRecording: () async => recording = false,
    transcribe: (_) async => throw StateError('onboarding must never transcribe'),
  );
}

Finder get _onboarding => find.byType(HindiOnboardingScreen);
Finder get _auth => find.byType(WelcomeAuthScreen);
Finder get _dashboard => find.byType(ArtisanDashboardScreen);
Finder get _marketplace => find.byType(CustomerHomeScreen);
Finder get _mic => find.byKey(const Key('onboarding-mic'));
Finder get _fallback => find.text(_continueWithoutSpeaking);

/// Any text at all on the onboarding screen (it should be the mic alone).
Finder get _onboardingText => find.descendant(of: _onboarding, matching: find.byType(Text));

Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

/// What a (re)launch reads before the first frame — exactly as main() does:
/// only the language (the voice step is never skipped from saved state).
Future<AppState> _launch() async {
  final language = await const SharedPreferencesArtisanLanguageStore().load();
  return AppState(initialArtisanLanguage: language);
}

/// The real app. 540dp is the phone (non-desktop) layout; the test font
/// draws every glyph — and every Devanagari vowel sign — as a full em
/// square, so text is slightly smaller to keep the auth screen's rows from
/// overflowing in the test only.
Future<void> _pumpApp(
  WidgetTester tester,
  AppState appState, {
  KalaSathiVoiceInput? voice,
  KalaSathiSpeaker? speaker,
  Size size = const Size(1080, 2340),
  double pixelRatio = 2.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = pixelRatio;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 0.8;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: KalaSetuApp(onboardingVoiceInput: voice, onboardingSpeaker: speaker),
  ));
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Lets screens swap / routes transition (never pumpAndSettle: the screens
/// have endless glow animations).
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Lets snackbars and request timeouts expire so no timer outlives the test.
Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

/// Speaks into the onboarding mic (tap, "speak", tap) and lets it finish.
Future<void> _speak(WidgetTester tester) async {
  await _tap(tester, _mic);
  await _tap(tester, _mic);
  await _settle(tester);
}

/// Every piece of visible text on the auth screen containing a Latin word
/// (other than "OTP", which stays OTP in Hindi too).
List<String> _englishOnAuthScreen(WidgetTester tester) {
  final latinWord = RegExp(r'[A-Za-z]{2,}');
  return tester
      .widgetList<Text>(find.descendant(of: _auth, matching: find.byType(Text)))
      .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
      .where((text) => latinWord.allMatches(text).any((m) => m.group(0) != 'OTP' && m.group(0) != 'ID'))
      .toList();
}

void _expectHindiAuth(WidgetTester tester) {
  expect(_auth, findsOneWidget);
  for (final label in [
    'पहचान ID / आधार कार्ड',
    'मोबाइल नंबर',
    'वन-टाइम पासवर्ड',
    'OTP भेजें',
    'सुरक्षित रूप से जारी रखें',
    'कारीगर',
    'ग्राहक',
    'आप किस रूप में जुड़ रहे हैं?',
  ]) {
    expect(find.text(label), findsOneWidget, reason: label);
  }
  // The ID box is only its header and a camera icon; no top branding.
  expect(find.byKey(const Key('pehchan-scan-camera')), findsOneWidget);
  for (final removed in [
    'कलासेतु',
    'हाथों से बना, दिलों तक पहुँचा।',
    'ज़रूरी',
    'कैमरे से पहचान आईडी स्कैन करने के लिए दबाएँ',
  ]) {
    expect(find.text(removed), findsNothing, reason: removed);
  }
  expect(find.textContaining('भारत सरकार का पहचान कारीगर कार्ड अपलोड करें'), findsNothing);
  expect(_englishOnAuthScreen(tester), isEmpty);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(() {
    ApiService.authToken = null;
    TestWidgetsFlutterBinding.instance.platformDispatcher.clearDefaultRouteNameTestValue();
  });

  group('launch', () {
    testWidgets('the very first screen is the voice onboarding — nothing else', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pumpApp(tester, await _launch());

        expect(_onboarding, findsOneWidget);
        // Only the microphone: no heading, subtitle or instruction.
        expect(_mic, findsOneWidget);
        expect(find.byIcon(Icons.mic_none), findsOneWidget);
        expect(find.text('अपनी भाषा में बोलकर शुरुआत करें'), findsNothing);
        expect(find.text('माइक दबाएँ और कुछ भी बोलें'), findsNothing);
        expect(_onboardingText, findsNothing);
        // No auth screen, role selection or login form anywhere.
        expect(_auth, findsNothing);
        for (final text in ['Continue securely', 'सुरक्षित रूप से जारी रखें', 'ARTISAN', 'CUSTOMER', 'कारीगर', 'ग्राहक']) {
          expect(find.text(text), findsNothing, reason: text);
        }
        expect(find.byType(TextField), findsNothing);
        expect(_fallback, findsNothing); // only after a problem
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('a direct /artisan launch still gets the onboarding first', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        tester.platformDispatcher.defaultRouteNameTestValue = '/artisan';
        await _pumpApp(tester, await _launch());
        expect(_onboarding, findsOneWidget);
        expect(_dashboard, findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('desktop: the shell and its buttons are not shown behind it', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pumpApp(tester, await _launch(), size: const Size(2600, 1000), pixelRatio: 1.0);
        expect(_onboarding, findsOneWidget);
        expect(find.text('Artisan Workshop'), findsNothing);
        expect(find.text('Customer Store'), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });
  });

  group('speaking', () {
    testWidgets('speech -> exact Hindi confirmation -> Hindi + completion saved -> Hindi auth',
        (tester) async {
      final backend = _Backend();
      final voice = FakeVoiceInput();
      final speaker = InstantSpeaker();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: voice.input, speaker: speaker);

        await _tap(tester, _mic);
        expect(voice.recording, isTrue);
        expect(find.byIcon(Icons.mic), findsOneWidget); // listening state
        expect(_onboardingText, findsNothing);
        await _tap(tester, _mic);
        await _settle(tester);

        expect(voice.recording, isFalse);
        expect(speaker.spoken, [_confirmation]);
        // The audio never left the device: no ASR, no AI/speech request.
        expect(voice.asrAudio, isEmpty);
        expect(backend.aiRequests, isEmpty);

        expect(appState.artisanLanguage, ArtisanLanguage.hi);
        expect(appState.voiceOnboardingCompleted, isTrue);
        expect((await _prefs).getString(SharedPreferencesArtisanLanguageStore.key), 'hi');
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isTrue);

        expect(_onboarding, findsNothing);
        _expectHindiAuth(tester);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('the mic stays horizontally centred: idle, listening and confirming', (tester) async {
      final backend = _Backend();
      final speaker = ControlledSpeaker();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(), speaker: speaker);
        final screenCentre = tester.view.physicalSize.width / tester.view.devicePixelRatio / 2;
        void expectCentred(String state) => expect(
              tester.getCenter(_mic).dx,
              moreOrLessEquals(screenCentre, epsilon: 0.5),
              reason: state,
            );

        expectCentred('idle');
        await _tap(tester, _mic);
        expect(find.byIcon(Icons.mic), findsOneWidget);
        expectCentred('listening');
        await _tap(tester, _mic);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expectCentred('confirming');

        speaker.finishAll();
        await _settle(tester);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('the confirmation shows while spoken; completion only afterwards', (tester) async {
      final backend = _Backend();
      final speaker = ControlledSpeaker();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(), speaker: speaker);
        await _tap(tester, _mic);
        await _tap(tester, _mic);

        // Spoken exactly — but not written on the screen.
        expect(speaker.spoken, [_confirmation]);
        expect(find.text(_confirmation), findsNothing);
        expect(_onboardingText, findsNothing);
        expect(find.byIcon(Icons.check_rounded), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);
        expect(appState.voiceOnboardingCompleted, isFalse);
        expect(_auth, findsNothing);

        speaker.finishAll();
        await _settle(tester);
        expect(appState.voiceOnboardingCompleted, isTrue);
        expect(_auth, findsOneWidget);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('recording stops by itself after a while', (tester) async {
      final backend = _Backend();
      final speaker = InstantSpeaker();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(), speaker: speaker);
        await _tap(tester, _mic);
        await tester.pump(HindiOnboardingScreen.maxListening);
        await _settle(tester);
        expect(speaker.spoken, [_confirmation]);
        expect(appState.voiceOnboardingCompleted, isTrue);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('a failed confirmation still saves and continues to Hindi auth', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(), speaker: ControlledSpeaker()..failNext = true);
        await _speak(tester);
        expect(appState.artisanLanguage, ArtisanLanguage.hi);
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isTrue);
        _expectHindiAuth(tester);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('a confirmation that never finishes times out and continues', (tester) async {
      final backend = _Backend();
      final speaker = ControlledSpeaker(); // never finished by the test
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(), speaker: speaker);
        await _tap(tester, _mic);
        await _tap(tester, _mic);
        expect(appState.voiceOnboardingCompleted, isFalse);

        await tester.pump(HindiOnboardingScreen.speechTimeout);
        await _settle(tester);
        expect(speaker.stopCalls, greaterThan(0));
        expect(appState.voiceOnboardingCompleted, isTrue);
        expect(_auth, findsOneWidget);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('silence does not complete it: Hindi retry message + fallback', (tester) async {
      final backend = _Backend();
      final speaker = InstantSpeaker();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(stop: () async => _silentWav()), speaker: speaker);
        await _speak(tester);

        expect(find.text('कुछ सुनाई नहीं दिया। माइक दबाकर फिर से बोलें।'), findsOneWidget);
        expect(_fallback, findsOneWidget);
        expect(speaker.spoken, isEmpty);
        expect(appState.voiceOnboardingCompleted, isFalse);
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isNull);
        expect(_onboarding, findsOneWidget);
        expect(_auth, findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });
  });

  group('when the mic cannot be used', () {
    testWidgets('permission denied -> Hindi fallback -> Hindi saved -> Hindi auth', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        final appState = await _launch();
        await _pumpApp(tester, appState, voice: _voice(start: () async => false), speaker: InstantSpeaker());
        await _tap(tester, _mic);
        expect(find.text('माइक की अनुमति नहीं मिली।'), findsOneWidget);
        expect(_fallback, findsOneWidget);

        await _tap(tester, _fallback);
        await _settle(tester);
        expect(appState.artisanLanguage, ArtisanLanguage.hi);
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isTrue);
        _expectHindiAuth(tester);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('a mic error shows the Hindi fallback', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pumpApp(
          tester,
          await _launch(),
          voice: _voice(start: () async => throw StateError('no recorder on this platform')),
          speaker: InstantSpeaker(),
        );
        await _tap(tester, _mic);
        expect(find.text('माइक शुरू नहीं हो सका।'), findsOneWidget);
        expect(_fallback, findsOneWidget);
        await _drainTimers(tester);
      }, () => backend.client);
    });
  });

  group('after the voice step', () {
    /// A session whose voice step is done (Hindi saved, as after it).
    Future<AppState> onboardedDevice() async {
      SharedPreferences.setMockInitialValues({
        SharedPreferencesArtisanLanguageStore.key: 'hi',
        SharedPreferencesVoiceOnboardingStore.key: true,
      });
      return AppState(
        initialArtisanLanguage: await const SharedPreferencesArtisanLanguageStore().load(),
        initialVoiceOnboardingCompleted: true,
      );
    }

    Future<void> login(WidgetTester tester, {required bool asCustomer}) async {
      if (asCustomer) await _tap(tester, find.text('ग्राहक'));
      // The phone and OTP fields start empty: type them as a user would.
      await tester.enterText(find.byType(TextField).at(0), '98765 43210');
      await tester.enterText(find.byType(TextField).at(1), '123456');
      await _tap(tester, find.text('सुरक्षित रूप से जारी रखें'));
      await tester.pump(const Duration(seconds: 1)); // route transition
    }

    testWidgets('every launch opens on the mic again; Hindi stays saved', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        // First launch: complete it -> Hindi auth in the same session.
        final speaker = InstantSpeaker();
        await _pumpApp(tester, await _launch(), voice: _voice(), speaker: speaker);
        await _speak(tester);
        _expectHindiAuth(tester);
        await tester.pumpWidget(const SizedBox());

        // Second launch, from what was saved (completion flag included).
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isTrue);
        final relaunched = await _launch();
        expect(relaunched.artisanLanguage, ArtisanLanguage.hi);
        expect(relaunched.voiceOnboardingCompleted, isFalse);
        await _pumpApp(tester, relaunched, voice: _voice(), speaker: speaker);
        expect(_onboarding, findsOneWidget);
        expect(_auth, findsNothing);

        // Completing it again -> Hindi auth again, same session.
        await _speak(tester);
        expect(speaker.spoken, [_confirmation, _confirmation]);
        expect(_onboarding, findsNothing);
        _expectHindiAuth(tester);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('Hindi auth messages; the ID camera icon opens the camera directly', (tester) async {
      final backend = _Backend();
      // The demo number normally comes from demo_config.json; a placeholder here.
      DemoConfig.aadhaarPhoneOverride = '9000000001';
      addTearDown(() => DemoConfig.aadhaarPhoneOverride = null);
      // The device camera: records the request; the user backs out (no photo).
      const picker = MethodChannel('plugins.flutter.io/image_picker');
      final pickerCalls = <MethodCall>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(picker, (call) async {
        pickerCalls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

      await http.runWithClient(() async {
        await _pumpApp(tester, await onboardedDevice());

        await tester.enterText(find.byType(TextField).first, '');
        await _tap(tester, find.text('OTP भेजें'));
        expect(find.text('कृपया अपना मोबाइल नंबर लिखें'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('pehchan-scan-camera')));
        await tester.pump(const Duration(milliseconds: 500));

        // Straight to the device camera (source 0 = camera)...
        expect(pickerCalls.map((c) => c.method), ['pickImage']);
        expect((pickerCalls.single.arguments as Map)['source'], 0);
        // ...with no camera / files / samples choice sheet in between.
        for (final label in [
          'कारीगर पहचान आईडी स्कैन करें',
          'कैमरे से दस्तावेज़ स्कैन करें',
          'फ़ाइलों से आईडी कार्ड चुनें',
          'Scan Document with Camera',
        ]) {
          expect(find.text(label), findsNothing, reason: label);
        }
        // Backing out of the camera changes nothing.
        expect(find.byIcon(Icons.camera_alt_outlined), findsOneWidget);
        expect(find.textContaining('कैमरे से स्कैन नहीं हो सका'), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('artisan login -> Hindi dashboard; logout -> Hindi auth, no onboarding', (tester) async {
      final backend = _Backend(role: 'artisan');
      await http.runWithClient(() async {
        final appState = await onboardedDevice();
        await _pumpApp(tester, appState);
        await login(tester, asCustomer: false);

        expect(_dashboard, findsOneWidget);
        expect(find.text('मेरी कार्यशाला'), findsOneWidget);

        await _tap(tester, find.byKey(const Key('dashboard-profile-avatar'))); // header avatar opens the profile sheet
        await tester.pump(const Duration(seconds: 1));
        await _tap(tester, find.text('लॉग आउट'));
        await tester.pump(const Duration(seconds: 1));

        expect(_onboarding, findsNothing);
        _expectHindiAuth(tester);
        expect(appState.voiceOnboardingCompleted, isTrue);
        expect((await _prefs).getBool(SharedPreferencesVoiceOnboardingStore.key), isTrue);
        expect((await _prefs).getString(SharedPreferencesArtisanLanguageStore.key), 'hi');
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('customer login -> the marketplace stays English', (tester) async {
      final backend = _Backend(role: 'customer');
      await http.runWithClient(() async {
        await _pumpApp(tester, await onboardedDevice());
        await login(tester, asCustomer: true);

        expect(_marketplace, findsOneWidget);
        expect(find.text('Featured today'), findsOneWidget);
        for (final label in ['Home', 'Search', 'Cart', 'Orders', 'Profile', 'KalaSathi AI']) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(find.text('कलासाथी AI'), findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    testWidgets('/artisan opens the (Hindi) workshop directly; /customer stays English',
        (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        await _pumpApp(tester, await onboardedDevice());
        final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);

        navigator.pushNamed('/artisan');
        await tester.pump(); // a pushed route's first frame is offstage
        await tester.pump(const Duration(seconds: 1));
        expect(_dashboard, findsOneWidget);
        expect(find.text('मेरी कार्यशाला'), findsOneWidget);
        expect(_onboarding, findsNothing);

        navigator.pushNamed('/customer');
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(_marketplace, findsOneWidget);
        expect(find.text('Featured today'), findsOneWidget);
        await _drainTimers(tester);
      }, () => backend.client);
    });
  });

  group('state', () {
    test('completeVoiceOnboarding: Hindi saved; done for this run; logout keeps both', () async {
      final appState = http.runWithClient(
        () => AppState(),
        () => MockClient((_) async => http.Response('[]', 200)),
      );
      expect(appState.voiceOnboardingCompleted, isFalse);

      await appState.completeVoiceOnboarding();
      appState.logout();

      // Same run: logout goes back to auth, not to the mic.
      expect(appState.voiceOnboardingCompleted, isTrue);
      expect(appState.artisanLanguage, ArtisanLanguage.hi);
      // Next launch: Hindi kept, the mic comes first again.
      final relaunched = await _launch();
      expect(relaunched.artisanLanguage, ArtisanLanguage.hi);
      expect(relaunched.voiceOnboardingCompleted, isFalse);
    });

    testWidgets('the real main(): a saved completion flag still opens on the mic', (tester) async {
      SharedPreferences.setMockInitialValues({
        SharedPreferencesArtisanLanguageStore.key: 'hi',
        SharedPreferencesVoiceOnboardingStore.key: true,
      });
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await app.main();
      await tester.pump();

      expect(_onboarding, findsOneWidget);
      expect(_auth, findsNothing);
      final appState = Provider.of<AppState>(tester.element(_onboarding), listen: false);
      expect(appState.artisanLanguage, ArtisanLanguage.hi); // language still loaded
      expect(appState.voiceOnboardingCompleted, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 31));
    });

    testWidgets('a saved completion flag never skips the mic', (tester) async {
      final backend = _Backend();
      await http.runWithClient(() async {
        SharedPreferences.setMockInitialValues({
          SharedPreferencesArtisanLanguageStore.key: 'hi',
          SharedPreferencesVoiceOnboardingStore.key: true,
        });
        await _pumpApp(tester, await _launch());
        expect(_onboarding, findsOneWidget);
        expect(_auth, findsNothing);
        await _drainTimers(tester);
      }, () => backend.client);
    });

    test('a corrupt completion flag counts as not completed', () async {
      SharedPreferences.setMockInitialValues({SharedPreferencesVoiceOnboardingStore.key: 'yes'});
      expect(await const SharedPreferencesVoiceOnboardingStore().loadCompleted(), isFalse);
    });

    testWidgets('AuthStrings follow the language; English without AppState', (tester) async {
      Future<AuthStrings> resolve(AppState? appState) async {
        late AuthStrings resolved;
        final app = MaterialApp(home: Builder(builder: (context) {
          resolved = AuthStrings.of(context);
          return const SizedBox();
        }));
        await tester.pumpWidget(
            appState == null ? app : ChangeNotifierProvider<AppState>.value(value: appState, child: app));
        return resolved;
      }

      AppState state(ArtisanLanguage language) => http.runWithClient(
            () => AppState(initialArtisanLanguage: language),
            () => MockClient((_) async => http.Response('[]', 200)),
          );
      expect(await resolve(state(ArtisanLanguage.en)), same(AuthStrings.en));
      expect(await resolve(state(ArtisanLanguage.hi)), same(AuthStrings.hi));
      expect(await resolve(null), same(AuthStrings.en));
      expect(AuthStrings.en.continueSecurely, 'Continue securely');
    });
  });
}
