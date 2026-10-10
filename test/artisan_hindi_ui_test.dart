// Stage 6: the artisan UI follows AppState.artisanLanguage (English/Hindi);
// the customer marketplace and shared widgets without artisan strings stay
// English. Backend is faked; screens are the real ones.
import 'dart:convert';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/models/order_model.dart';
import 'package:artisanx/models/pricing_explanation_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/common/kalasathi_assistant_screen.dart';
import 'package:artisanx/screens/customer/customer_home_screen.dart';
import 'package:artisanx/services/camera_picker_service.dart';
import 'package:artisanx/widgets/accessible_speaker_button.dart';
import 'package:artisanx/widgets/craft_floating_buttons.dart';
import 'package:artisanx/widgets/custom_navbar.dart';
import 'package:artisanx/widgets/pricing_explanation_view.dart';
import 'package:artisanx/widgets/status_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kalasathi_test_support.dart'
    show FakeAsker, FakeVoiceInput, InstantSpeaker, micIdle, micRecording, ok;

/// One delivered order for the dashboard's list; every other list is empty.
MockClient _backend() => MockClient((request) async {
      if (request.url.path.endsWith('/orders/')) {
        return http.Response(
          jsonEncode([
            {
              'id': 1,
              'order_code': '#AX2001',
              'product_name': 'Blue Clay Bowl',
              'total_price': 650,
              'status': 'delivered',
            },
          ]),
          200,
        );
      }
      if (request.url.path.endsWith('/products/')) return http.Response('[]', 200);
      return http.Response('unavailable', 503);
    });

AppState _appState(ArtisanLanguage language) =>
    http.runWithClient(() => AppState(initialArtisanLanguage: language), _backend);

Future<void> _pump(WidgetTester tester, AppState appState, Widget home) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: home),
  ));
  await tester.pump();
  await tester.pump();
}

/// Route transitions / sheets (the screens' glow animations never settle).
Future<void> _wait(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Lets snackbars and request timeouts expire so no timer outlives the test.
Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

/// While [body] opens the camera sheet: its quick-sample thumbnails load
/// stock photos the test HTTP stack answers with 400 — expected, ignored.
Future<void> _ignoringSamplePhotos(Future<void> Function() body) async {
  final reportError = FlutterError.onError;
  FlutterError.onError = (details) {
    final error = details.exception;
    if (error is NetworkImageLoadException && error.uri.host == 'images.unsplash.com') return;
    reportError?.call(details);
  };
  try {
    await body();
  } finally {
    FlutterError.onError = reportError;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the tables', () {
    test('en is English, hi is Hindi', () {
      const en = ArtisanStrings.en;
      const hi = ArtisanStrings.hi;
      expect(en.dashboardTitle, 'My Workshop');
      expect(hi.dashboardTitle, 'मेरी कार्यशाला');
      expect(hi.dashboardHeadline, 'आपकी कला बढ़ रही है!!');
      expect(hi.navDashboard, 'डैशबोर्ड');
      expect(hi.speakProductDetails, 'उत्पाद की जानकारी बोलें');
      expect(hi.suggestedPriceLabel, 'सुझाया गया दाम');
      expect(hi.noOrdersFound, 'कोई ऑर्डर नहीं मिला।');
    });

    test('dynamic values are kept as they are', () {
      const hi = ArtisanStrings.hi;
      expect(hi.dashboardGreeting('Asha Devi'), 'नमस्ते, Asha Devi');
      expect(hi.dashboardOrdersNotification(3), contains('3'));
      expect(hi.heardTranscript('नीला कटोरा'), 'सुना: "नीला कटोरा"');
      expect(hi.craftNowLive('Blue Clay Bowl'), startsWith('Blue Clay Bowl '));
      expect(hi.priceChangedFromSuggested('₹710'), contains('₹710'));
      expect(hi.cameraCaptureFailed('E42'), contains('E42'));
      expect(hi.listeningIn('हिन्दी'), startsWith('हिन्दी '));
    });

    test('pricing basis: the same cases as English, in Hindi', () {
      const hi = ArtisanStrings.hi;
      for (final basis in ['fair_price', 'market_mid', 'market_capped', 'artisan_stated']) {
        expect(hi.pricingBasis(basis), isNotNull, reason: basis);
        expect(hi.pricingBasis(basis), isNot(ArtisanStrings.en.pricingBasis(basis)));
      }
      expect(hi.pricingBasis('fair_price', marginPercent: 20), contains('20%'));
      expect(hi.pricingBasis('fair_price', marginPercent: 12.5), contains('12.5%'));
      expect(hi.pricingBasis(null), isNull);
      expect(hi.pricingBasis('something_new'), isNull);
    });

    test('category values only get a display label', () {
      const hi = ArtisanStrings.hi;
      expect(hi.categoryLabel('Pottery'), 'मिट्टी के बर्तन');
      expect(hi.categoryLabel('Baskets'), 'टोकरियाँ');
      expect(hi.categoryLabel('Unknown craft'), 'Unknown craft');
      expect(ArtisanStrings.en.categoryLabel('Pottery'), 'Pottery');
    });
  });

  group('ArtisanStrings.of(context)', () {
    Future<ArtisanStrings> resolve(WidgetTester tester, {AppState? appState, bool listen = true}) async {
      late ArtisanStrings resolved;
      final app = MaterialApp(home: Builder(builder: (context) {
        resolved = ArtisanStrings.of(context, listen: listen);
        return const SizedBox();
      }));
      await tester.pumpWidget(appState == null
          ? app
          : ChangeNotifierProvider<AppState>.value(value: appState, child: app));
      return resolved;
    }

    testWidgets('English for English', (tester) async {
      expect(await resolve(tester, appState: _appState(ArtisanLanguage.en)), same(ArtisanStrings.en));
    });

    testWidgets('Hindi for Hindi (listening or not)', (tester) async {
      expect(await resolve(tester, appState: _appState(ArtisanLanguage.hi)), same(ArtisanStrings.hi));
      expect(await resolve(tester, appState: _appState(ArtisanLanguage.hi), listen: false),
          same(ArtisanStrings.hi));
    });

    testWidgets('English without an AppState above', (tester) async {
      expect(await resolve(tester), same(ArtisanStrings.en));
      expect(await resolve(tester, listen: false), same(ArtisanStrings.en));
    });
  });

  group('artisan dashboard', () {
    testWidgets('renders Hindi and follows language changes both ways', (tester) async {
      await http.runWithClient(() async {
        final appState = _appState(ArtisanLanguage.en);
        await _pump(tester, appState, const ArtisanDashboardScreen());
        expect(find.text('My Workshop'), findsOneWidget);
        expect(find.text('Delivered'), findsOneWidget);

        await appState.setArtisanLanguage(ArtisanLanguage.hi);
        await tester.pump();
        expect(find.text('मेरी कार्यशाला'), findsOneWidget);
        // The greeting and headline were removed from मेरी कार्यशाला.
        expect(find.text('आपकी कला बढ़ रही है!!'), findsNothing);
        expect(find.text('नमस्ते, कारीगर'), findsNothing);
        for (final label in ['कुल उत्पाद', 'कमाई', 'नया उत्पाद जोड़ें', 'सभी देखें']) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        // Collapsed bar + the rolled-up section header.
        expect(find.text('हाल के ऑर्डर'), findsWidgets);
        // No bottom navigation bar on मेरी कार्यशाला any more.
        for (final label in ['डैशबोर्ड', 'उत्पाद', 'जोड़ें', 'प्रोफ़ाइल']) {
          expect(find.text(label), findsNothing, reason: label);
        }
        expect(find.byType(CustomBottomNavBar), findsNothing);
        expect(find.text('ऑर्डर'), findsOneWidget); // the metric card only
        expect(find.text('पहुँच गया'), findsOneWidget); // status badge
        expect(find.text('कलासाथी AI'), findsOneWidget); // floating button
        // Order data stays as the backend sent it.
        expect(find.text('Blue Clay Bowl'), findsOneWidget);
        // The order code / total line is no longer shown on order cards.
        expect(find.text('#AX2001 • ₹650'), findsNothing);
        expect(find.text('My Workshop'), findsNothing);

        await appState.setArtisanLanguage(ArtisanLanguage.en);
        await tester.pump();
        expect(find.text('My Workshop'), findsOneWidget);
        expect(find.text('Dashboard'), findsNothing); // no bottom navigation bar
        expect(find.text('मेरी कार्यशाला'), findsNothing);
        await _drainTimers(tester);
      }, _backend);
    });

    testWidgets('profile sheet and its photo sheet are Hindi', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, _appState(ArtisanLanguage.hi), const ArtisanDashboardScreen());

        // The header avatar opens the profile sheet (no bottom bar any more).
        await tester.tap(find.byKey(const Key('dashboard-profile-avatar')));
        await _wait(tester);
        for (final label in ['कारीगर की कार्यशाला', 'प्रोफ़ाइल फ़ोटो बदलें', 'ग्राहक बाज़ार खोलें', 'लॉग आउट']) {
          expect(find.text(label), findsOneWidget, reason: label);
        }

        await _ignoringSamplePhotos(() async {
          await tester.tap(find.text('प्रोफ़ाइल फ़ोटो बदलें'));
          await _wait(tester);
          expect(find.text('प्रोफ़ाइल फ़ोटो बदलें'), findsOneWidget); // sheet title
          expect(find.text('कैमरे से फ़ोटो लें'), findsOneWidget);
          expect(find.text('गैलरी / फ़ाइलों से चुनें'), findsOneWidget);
          expect(find.text('मूँज की टोकरी'), findsOneWidget);
          expect(find.text('Take Photo with Camera'), findsNothing);
          await tester.tapAt(const Offset(10, 10)); // close the sheet
          await _wait(tester);
        });
        await _drainTimers(tester);
      }, _backend);
    });

    testWidgets('the KalaSathi screen opened from it has Hindi labels', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, _appState(ArtisanLanguage.hi), const ArtisanDashboardScreen());
        await tester.tap(find.text('कलासाथी AI'));
        await _wait(tester);
        expect(find.byType(KalaSathiAssistantScreen), findsOneWidget);
        expect(find.text('कलासाथी'), findsOneWidget);
        expect(find.text('माइक दबाएँ और अपनी भाषा में बोलें'), findsOneWidget);
        expect(find.text(ArtisanStrings.hi.kalaSathiGreeting), findsOneWidget);
        await _drainTimers(tester);
      }, _backend);
    });
  });

  testWidgets('KalaSathi with Hindi labels: the conversation itself is unchanged', (tester) async {
    final voice = FakeVoiceInput()..nextTranscript = 'मिट्टी के बर्तन कैसे पैक करूँ?';
    final asker = FakeAsker((_) => ok('नाज़ुक बर्तनों को बबल रैप में लपेटिए।'));
    final speaker = InstantSpeaker();
    await http.runWithClient(() async {
      await _pump(
        tester,
        _appState(ArtisanLanguage.hi),
        KalaSathiAssistantScreen(
          strings: ArtisanStrings.hi,
          askKalaSathi: asker.call,
          speaker: speaker,
          voiceInput: voice.input,
        ),
      );
      await tester.tap(micIdle);
      await tester.pump();
      expect(find.text('भाषिणी से आपकी आवाज़ सुन रहे हैं...'), findsOneWidget);
      await tester.tap(micRecording);
      await tester.pump();
      await tester.pump();

      // The Hindi transcript goes to KalaSathi as-is; its Hindi reply is
      // shown and spoken unchanged.
      expect(voice.asrAudio, hasLength(1));
      expect(asker.messages, ['मिट्टी के बर्तन कैसे पैक करूँ?']);
      expect(find.text('नाज़ुक बर्तनों को बबल रैप में लपेटिए।'), findsOneWidget);
      expect(speaker.spoken, ['नाज़ुक बर्तनों को बबल रैप में लपेटिए।']);
      await _drainTimers(tester);
    }, _backend);
  });

  group('customer side with Hindi saved', () {
    testWidgets('the marketplace, its navigation and its KalaSathi stay English', (tester) async {
      await http.runWithClient(() async {
        await _pump(tester, _appState(ArtisanLanguage.hi), const CustomerHomeScreen());
        expect(find.text('Featured today'), findsOneWidget);
        for (final label in ['Home', 'Search', 'Cart', 'Orders', 'Profile']) {
          expect(find.text(label), findsOneWidget, reason: label);
        }
        expect(find.text('KalaSathi AI'), findsOneWidget);
        expect(find.text('Voice Assistant'), findsOneWidget);
        expect(find.text('कलासाथी AI'), findsNothing);

        await tester.tap(find.text('KalaSathi AI'));
        await _wait(tester);
        expect(find.text('KalaSathi'), findsOneWidget);
        expect(find.text('Tap mic to speak in any Indian language'), findsOneWidget);
        expect(find.text('कलासाथी'), findsNothing);
        await _drainTimers(tester);
      }, _backend);
    });
  });

  group('shared widgets use Hindi only when given the Hindi strings', () {
    Future<void> pumpShared(WidgetTester tester, Widget child) =>
        _pump(tester, _appState(ArtisanLanguage.hi), Scaffold(body: child));

    testWidgets('CustomBottomNavBar', (tester) async {
      await pumpShared(tester, CustomBottomNavBar(currentIndex: 0, onTap: (_) {}, isArtisan: true));
      expect(find.text('Dashboard'), findsOneWidget);
      await pumpShared(tester,
          CustomBottomNavBar(currentIndex: 0, onTap: (_) {}, isArtisan: true, strings: ArtisanStrings.hi));
      expect(find.text('डैशबोर्ड'), findsOneWidget);
      await pumpShared(tester,
          CustomBottomNavBar(currentIndex: 0, onTap: (_) {}, strings: ArtisanStrings.hi)); // customer items
      expect(find.text('Home'), findsOneWidget);
    });

    testWidgets('CraftFloatingButtons', (tester) async {
      await http.runWithClient(() async {
        await pumpShared(tester, const CraftFloatingButtons());
        expect(find.text('KalaSathi AI'), findsOneWidget);
        await pumpShared(tester, const CraftFloatingButtons(strings: ArtisanStrings.hi));
        expect(find.text('कलासाथी AI'), findsOneWidget);
      }, _backend);
    });

    testWidgets('StatusBadge', (tester) async {
      await pumpShared(tester, const StatusBadge(status: OrderStatus.readyToShip));
      expect(find.text('Ready to ship'), findsOneWidget);
      await pumpShared(tester, const StatusBadge(status: OrderStatus.readyToShip, strings: ArtisanStrings.hi));
      expect(find.text('भेजने के लिए तैयार'), findsOneWidget);
    });

    testWidgets('PricingExplanationView', (tester) async {
      final explanation = PricingExplanation.fromCatalogResponse(
        {'pricing_basis': 'market_mid', 'suggested_price': 800},
      );
      await pumpShared(tester, PricingExplanationView(explanation: explanation));
      expect(find.text('Based on the estimated market range'), findsOneWidget);
      await pumpShared(tester, PricingExplanationView(explanation: explanation, strings: ArtisanStrings.hi));
      expect(find.text('बाज़ार के अनुमानित दाम के आधार पर'), findsOneWidget);
    });

    testWidgets('AccessibleSpeakerButton', (tester) async {
      await pumpShared(tester, const AccessibleSpeakerButton(textToRead: 'नमस्ते'));
      await tester.tap(find.byType(AccessibleSpeakerButton));
      await tester.pump();
      expect(find.text('Bhashini Text-to-Speech (Hindi/English)'), findsOneWidget);

      await pumpShared(tester, AccessibleSpeakerButton(
        textToRead: 'नमस्ते',
        snackBarTitle: ArtisanStrings.hi.speakerSnackBarTitle,
      ));
      await tester.tap(find.byType(AccessibleSpeakerButton));
      await tester.pump();
      expect(find.text('भाषिणी आवाज़ (हिंदी/अंग्रेज़ी)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('CameraPickerService', (tester) async {
      Future<void> open({ArtisanStrings? strings}) async {
        await pumpShared(tester, Builder(builder: (context) {
          return TextButton(
            onPressed: () => CameraPickerService.pickOrCaptureImage(context, strings: strings),
            child: const Text('open'),
          );
        }));
        await tester.tap(find.text('open'));
        await _wait(tester);
      }

      await _ignoringSamplePhotos(() async {
        await open();
        expect(find.text('Take Photo with Camera'), findsOneWidget);
        await tester.tapAt(const Offset(10, 10)); // close the sheet
        await _wait(tester);
        await open(strings: ArtisanStrings.hi);
        expect(find.text('कैमरे से फ़ोटो लें'), findsOneWidget);
      });
    });
  });
}
