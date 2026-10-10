// The artisan UI language preference — state in AppState, saved on the
// device (shared preferences), English by default, kept across logout and
// restarts. It switches the artisan UI, never the customer side.
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/main.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/services/artisan_language_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _key = SharedPreferencesArtisanLanguageStore.key;

/// The backend: an empty catalogue/order list for every request.
MockClient _emptyBackend() => MockClient((_) async => http.Response(jsonEncode([]), 200));

/// A fresh app session (as after a restart or a new login on this device),
/// reading the saved language the same way main() does.
Future<AppState> _newSession() async {
  final saved = await const SharedPreferencesArtisanLanguageStore().load();
  return http.runWithClient(() => AppState(initialArtisanLanguage: saved), _emptyBackend);
}

AppState _appState({ArtisanLanguageStore? store}) =>
    http.runWithClient(() => AppState(languageStore: store), _emptyBackend);

Future<String?> _savedCode() async => (await SharedPreferences.getInstance()).getString(_key);

/// A store that can't read or save (e.g. platform storage unavailable).
class _BrokenStore implements ArtisanLanguageStore {
  @override
  Future<ArtisanLanguage> load() async => throw StateError('storage unavailable');

  @override
  Future<void> save(ArtisanLanguage language) async => throw StateError('storage unavailable');
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ArtisanLanguage.fromCode', () {
    test('knows en and hi', () {
      expect(ArtisanLanguage.fromCode('en'), ArtisanLanguage.en);
      expect(ArtisanLanguage.fromCode('hi'), ArtisanLanguage.hi);
    });

    test('anything else is English', () {
      for (final code in [null, '', 'HI', 'hi-IN', 'hindi', 'fr', ' hi']) {
        expect(ArtisanLanguage.fromCode(code), ArtisanLanguage.en, reason: '$code');
      }
    });
  });

  group('saved preference', () {
    test('is English when nothing has been saved', () async {
      expect(await const SharedPreferencesArtisanLanguageStore().load(), ArtisanLanguage.en);

      final appState = _appState();
      expect(appState.artisanLanguage, ArtisanLanguage.en);
      await appState.loadArtisanLanguage();
      expect(appState.artisanLanguage, ArtisanLanguage.en);
    });

    test('setting Hindi updates the state at once and saves it', () async {
      final appState = _appState();
      var notified = 0;
      appState.addListener(() => notified++);

      await appState.setArtisanLanguage(ArtisanLanguage.hi);

      expect(appState.artisanLanguage, ArtisanLanguage.hi);
      expect(notified, 1);
      expect(await _savedCode(), 'hi');
    });

    test('a new session (restart) starts in the saved Hindi', () async {
      await _appState().setArtisanLanguage(ArtisanLanguage.hi);

      expect((await _newSession()).artisanLanguage, ArtisanLanguage.hi);

      final reloaded = _appState();
      await reloaded.loadArtisanLanguage();
      expect(reloaded.artisanLanguage, ArtisanLanguage.hi);
    });

    test('switching back to English is saved too', () async {
      final appState = _appState();
      await appState.setArtisanLanguage(ArtisanLanguage.hi);
      await appState.setArtisanLanguage(ArtisanLanguage.en);

      expect(appState.artisanLanguage, ArtisanLanguage.en);
      expect(await _savedCode(), 'en');
      expect((await _newSession()).artisanLanguage, ArtisanLanguage.en);
    });

    test('logging out keeps it, for this and the next session', () async {
      final appState = _appState();
      await appState.setArtisanLanguage(ArtisanLanguage.hi);

      appState.logout();

      expect(appState.artisanLanguage, ArtisanLanguage.hi);
      expect(await _savedCode(), 'hi');
      expect((await _newSession()).artisanLanguage, ArtisanLanguage.hi);
    });

    test('an unknown saved value falls back to English', () async {
      SharedPreferences.setMockInitialValues({_key: 'fr'});
      expect((await _newSession()).artisanLanguage, ArtisanLanguage.en);
    });

    test('a corrupt saved value (wrong type) falls back to English', () async {
      SharedPreferences.setMockInitialValues({_key: 42});
      expect((await _newSession()).artisanLanguage, ArtisanLanguage.en);

      final appState = _appState();
      await appState.loadArtisanLanguage();
      expect(appState.artisanLanguage, ArtisanLanguage.en);
    });

    test('unreadable/unsavable storage never throws', () async {
      final appState = _appState(store: _BrokenStore());

      await appState.loadArtisanLanguage();
      expect(appState.artisanLanguage, ArtisanLanguage.en);

      // The choice still applies for this session.
      await appState.setArtisanLanguage(ArtisanLanguage.hi);
      expect(appState.artisanLanguage, ArtisanLanguage.hi);
    });
  });

  group('with Hindi saved', () {
    Future<void> pumpWithHindi(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final appState = _appState()..setArtisanLanguage(ArtisanLanguage.hi);
      expect(appState.artisanLanguage, ArtisanLanguage.hi);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(value: appState, child: home));
      await tester.pump();
    }

    testWidgets('ArtisanStrings.of(context) is the Hindi table', (tester) async {
      late ArtisanStrings resolved;
      await pumpWithHindi(
        tester,
        MaterialApp(home: Builder(builder: (context) {
          resolved = ArtisanStrings.of(context);
          return const SizedBox();
        })),
      );
      expect(resolved, same(ArtisanStrings.hi));
    });

    testWidgets('the artisan dashboard is Hindi', (tester) async {
      await http.runWithClient(() async {
        await pumpWithHindi(tester, const MaterialApp(home: ArtisanDashboardScreen()));
        expect(find.text('मेरी कार्यशाला'), findsOneWidget);
        expect(find.text('नया उत्पाद जोड़ें'), findsOneWidget);
        expect(find.text('डैशबोर्ड'), findsNothing); // no bottom navigation bar
        expect(find.text('My Workshop'), findsNothing);
      }, _emptyBackend);
    });

    testWidgets('the customer marketplace is unaffected', (tester) async {
      await http.runWithClient(() async {
        await pumpWithHindi(tester, const MaterialApp(home: CustomerHomeScreen()));
        expect(find.text('Featured today'), findsOneWidget);
        for (final label in ['Home', 'Search', 'Cart', 'Orders', 'Profile']) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('KalaSathi AI'), findsOneWidget);
      }, _emptyBackend);
    });

    testWidgets("the app's MaterialApp locale does not follow it", (tester) async {
      // The test font draws every glyph as a full em square, which makes the
      // welcome screen's ID-card header row a few pixels too wide at phone
      // width (wider views switch to the desktop phone frame). Slightly
      // smaller text avoids that; only the locale and text are checked here.
      tester.platformDispatcher.textScaleFactorTestValue = 0.8;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      // A device that finished the first-launch onboarding (so the app opens
      // on the auth screen), with Hindi saved.
      final appState = http.runWithClient(
        () => AppState(
          initialArtisanLanguage: ArtisanLanguage.hi,
          initialVoiceOnboardingCompleted: true,
        ),
        _emptyBackend,
      );
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
        value: appState,
        child: const KalaSetuApp(),
      ));
      await tester.pump();

      expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).locale, isNull);
      final appLocale = Localizations.localeOf(tester.element(find.byType(Scaffold).first));
      expect(appLocale.languageCode, 'en');
      // Only the auth screen's own text follows the chosen language.
      expect(find.text('सुरक्षित रूप से जारी रखें'), findsOneWidget);
    });
  });
}
