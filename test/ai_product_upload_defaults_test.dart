// "Create with AI" starts with a genuinely empty form, and the existing
// voice flow (mic -> BHASHINI ASR -> catalogue -> pricing Q&A) still fills
// it. The mic, TTS engine and backend are faked; the screen is the real one.
import 'dart:convert';
import 'dart:io';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_narration.dart';
import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/ai_product_upload_screen.dart';
import 'package:artisanx/screens/artisan/publish_success_screen.dart';
import 'package:artisanx/theme/app_theme.dart';
import 'package:artisanx/services/api_service.dart';
import 'package:artisanx/services/voice_capture_service.dart';
import 'package:artisanx/widgets/narration_highlight.dart';
import 'package:artisanx/widgets/narration_speaker_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:record_platform_interface/record_platform_interface.dart';

import 'kalasathi_test_support.dart' show speechWav;

/// Microphone stand-in: every recording "contains" voice-level audio.
class _FakeRecorder extends RecordPlatform {
  String? _path;

  @override
  Future<void> create(String recorderId) async {}

  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();

  @override
  Future<bool> hasPermission(String recorderId) async => true;

  @override
  Future<void> start(String recorderId, RecordConfig config, {required String path}) async {
    _path = path;
  }

  @override
  Future<String?> stop(String recorderId) async {
    final path = _path;
    if (path == null) return null;
    File(path).writeAsBytesSync(speechWav());
    _path = null;
    return path;
  }

  @override
  Future<void> cancel(String recorderId) async => _path = null;

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  Future<bool> isRecording(String recorderId) async => _path != null;

  @override
  Future<bool> isPaused(String recorderId) async => false;

  @override
  Future<void> pause(String recorderId) async {}

  @override
  Future<void> resume(String recorderId) async {}

  @override
  Future<Amplitude> getAmplitude(String recorderId) async => Amplitude(current: -20, max: -10);

  @override
  Future<bool> isEncoderSupported(String recorderId, AudioEncoder encoder) async => true;

  @override
  Future<List<InputDevice>> listInputDevices(String recorderId) async => [];

  @override
  Future<Stream<Uint8List>> startStream(String recorderId, RecordConfig config) async =>
      const Stream.empty();
}

/// Backend stand-in: answers photo uploads, ASR and catalogue calls (the
/// latter two from queues) and records every catalogue request body;
/// anything else (image enhancer, product list...) gets an empty/failed
/// response, as when the service is down.
class _FakeBackend {
  static const uploadedPhotoPath = '/uploads/products/camera_photo.jpg';

  final List<String> transcripts = [];
  final List<Map<String, dynamic>> catalogResponses = [];
  final List<Map<String, dynamic>> catalogRequests = [];
  final List<String> allRequests = [];
  int uploadedBytes = 0;

  /// POST /products/ (product creation): null = unavailable (503, as
  /// before), true = created, false = server error.
  bool? createSucceeds;

  MockClient get client => MockClient((request) async {
        final path = request.url.path;
        allRequests.add('${request.method} $path');
        if (request.method == 'POST' && path.endsWith('/products/') && createSucceeds != null) {
          if (!createSucceeds!) return http.Response('server error', 500);
          return _json({
            'id': 77,
            'name': 'Blue clay bowl',
            'description': 'Handmade blue clay bowl.',
            'price': '1100.00',
            'category': 'Pottery',
            'stock': 15,
            'seller_id': 1,
            'seller_name': 'Rishita',
            'image_url': uploadedPhotoPath,
            'made_in': 'Rajasthan',
          });
        }
        if (path.endsWith('/media/upload')) {
          uploadedBytes = request.bodyBytes.length;
          return _json({'url': uploadedPhotoPath});
        }
        if (path.endsWith('/ai/bhashini/asr')) {
          return _json({'status': 'success', 'transcript': transcripts.removeAt(0)});
        }
        if (path.endsWith('/ai/generate-catalog')) {
          catalogRequests.add(jsonDecode(request.body) as Map<String, dynamic>);
          return _json(catalogResponses.removeAt(0));
        }
        if (path.endsWith('/products') || path.endsWith('/orders')) {
          return _json([]);
        }
        return http.Response('unavailable', 503);
      });

  static http.Response _json(Object body) => http.Response(
        jsonEncode(body),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}

const _ttsChannel = MethodChannel('flutter_tts');
const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');
const _imagePickerChannel = MethodChannel('plugins.flutter.io/image_picker');

const _stockBowlUrl = 'https://images.unsplash.com/photo-1610701596007-11502861dcfa?w=800&q=80';

Future<void> _pumpScreen(
  WidgetTester tester, {
  ArtisanLanguage language = ArtisanLanguage.en,
}) async {
  // 540dp wide (720dp for Hindi): the test font draws every glyph — and
  // every Devanagari vowel sign — as a full em square, so the
  // "AI-generated details" header + badge row needs more room than with
  // real fonts on a ~390dp phone.
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = language == ArtisanLanguage.hi ? 1.5 : 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>(
    create: (_) => AppState(initialArtisanLanguage: language),
    child: const MaterialApp(home: AiProductUploadScreen()),
  ));
  await tester.pump();
}

/// Lets real file I/O (the recorder's WAV file) and the resulting async
/// chain finish. The screen has endless glow animations: never pumpAndSettle.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Lets snackbars and request timeouts expire so no timer outlives the test.
Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

TextField _fieldWithHint(WidgetTester tester, String hint) => tester.widget<TextField>(
      find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == hint),
    );

/// The product-name field (it has no hint text): the one the narration
/// highlights as the title.
TextField _titleField(WidgetTester tester) => tester.widget<TextField>(find.descendant(
      of: find.byWidgetPredicate((w) => w is NarrationHighlightTarget && w.id == NarrationTargets.title),
      matching: find.byType(TextField),
    ));

String _title(WidgetTester t) => _titleField(t).controller!.text;
String _description(WidgetTester t) => _fieldWithHint(t, 'Enter craft description...').controller!.text;
String _materials(WidgetTester t) => _fieldWithHint(t, 'e.g. Terracotta Clay & Indigo Glaze').controller!.text;

Finder get _priceField =>
    find.byWidgetPredicate((w) => w is TextField && w.keyboardType == TextInputType.number);

String _price(WidgetTester t) => t.widget<TextField>(_priceField).controller!.text;

String? _category(WidgetTester t) =>
    t.widget<DropdownButton<String>>(find.byType(DropdownButton<String>)).value;

/// The real photo path: image area -> (faked) device camera directly, with
/// no choice sheet -> upload to the backend.
Future<void> _takePhoto(WidgetTester tester, {ArtisanStrings s = ArtisanStrings.en}) async {
  // The camera sheet's quick-sample thumbnails load stock photos that the
  // test HTTP stack always answers with 400 — expected here, not a failure.
  final reportError = FlutterError.onError;
  FlutterError.onError = (details) {
    final error = details.exception;
    if (error is NetworkImageLoadException && error.uri.host == 'images.unsplash.com') return;
    reportError?.call(details);
  };
  try {
    // The photo area opens the (faked) device camera directly: no choice sheet.
    await tester.tap(find.byKey(const Key('upload-empty-camera')));
    await tester.pump();
    expect(find.text(s.cameraTakePhoto), findsNothing);
    await _settle(tester);
  } finally {
    FlutterError.onError = reportError;
  }
}

Finder get _networkImages => find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage);

List<String> _networkImageUrls(WidgetTester tester) => tester
    .widgetList<Image>(_networkImages)
    .map((image) => (image.image as NetworkImage).url)
    .toList();

/// The real "Speak product details" mic: tap to record, tap to stop.
Future<void> _speak(WidgetTester tester, {ArtisanStrings s = ArtisanStrings.en}) async {
  await tester.tap(find.text(s.speakProductDetails));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(find.text(s.micListeningTapToStop));
  await _settle(tester);
}

const _followUpQuestion = 'इसे बनाने में कच्चे माल की लागत कितनी आई?';

Map<String, dynamic> _firstTurn({String category = 'Pottery'}) => {
      'source': 'groq_ai',
      'product_name': 'नीला मिट्टी का कटोरा',
      'description': 'हाथ से बना नीले रंग का मिट्टी का कटोरा।',
      'materials': 'मिट्टी',
      'features': ['हाथ से बना'],
      'keywords': ['#मिट्टी', '#कटोरा'],
      'category': category,
      'needs_more_info': true,
      'follow_up_question': _followUpQuestion,
      'expecting_field': 'raw_material_cost',
      'suggested_price': null,
    };

Map<String, dynamic> _pricingComplete() => {
      'source': 'groq_ai',
      'product_name': 'नीला मिट्टी का कटोरा',
      'description': 'हाथ से बना नीले रंग का मिट्टी का कटोरा।',
      'materials': 'मिट्टी',
      'features': ['हाथ से बना'],
      'keywords': ['#मिट्टी', '#कटोरा'],
      'category': 'Pottery',
      'needs_more_info': false,
      'follow_up_question': null,
      'expecting_field': null,
      'raw_material_cost': 300,
      'labour_time_hours': 4,
      'labour_cost': 400,
      'other_cost': 50,
      'market_price_min': 900,
      'market_price_max': 1400,
      'suggested_price': 1100,
      'total_cost': 750,
      'fair_price': 900,
      'margin_percent': 20,
      'pricing_basis': 'fair_price',
      'price_warnings': [],
    };

void main() {
  late Directory tempDir;
  late List<MethodCall> ttsCalls;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('kalasetu_upload_test');
    ttsCalls = [];
    RecordPlatform.instance = _FakeRecorder();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_ttsChannel, (call) async {
      ttsCalls.add(call);
      return 1;
    });
    messenger.setMockMethodCallHandler(_pathChannel, (call) async => tempDir.path);
    // The device camera "takes" a small JPEG and returns its file path.
    messenger.setMockMethodCallHandler(_imagePickerChannel, (call) async {
      if (call.method != 'pickImage') return null;
      final photo = File('${tempDir.path}/camera_photo.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 0xFF, 0xD9]);
      return photo.path;
    });
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_ttsChannel, null);
    messenger.setMockMethodCallHandler(_pathChannel, null);
    messenger.setMockMethodCallHandler(_imagePickerChannel, null);
    tempDir.deleteSync(recursive: true);
  });

  testWidgets('the form opens with no example product data', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);

      expect(_title(tester), isEmpty);
      expect(_description(tester), isEmpty);
      expect(_materials(tester), isEmpty);
      expect(_price(tester), isEmpty);
      expect(_category(tester), isNull);
      expect(find.text('Select category'), findsOneWidget);
      for (final example in ['Indigo Glaze Serving Bowl', '1499', 'Pottery']) {
        expect(find.text(example), findsNothing, reason: '"$example" must not be prefilled');
      }
      // No listing yet -> no "Publish on other platforms" card.
      expect(find.byKey(const Key('marketplace-publish-card')), findsNothing);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('the image area opens empty: a camera icon only, no stock photo', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);

      expect(_networkImages, findsNothing);
      expect(_networkImageUrls(tester), isNot(contains(_stockBowlUrl)));
      expect(find.byKey(const Key('upload-empty-camera')), findsOneWidget);
      expect(find.byKey(const Key('upload-change-photo')), findsNothing);
      expect(find.text('Change photo or video'), findsNothing);
      expect(find.text('Upload photo or video'), findsNothing);
      // No before/after enhancer comparison without a photo either.
      expect(find.text('AI Image Enhancer result'), findsNothing);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('without a photo, publishing and speaking are blocked', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      final requestsAtOpen = backend.allRequests.length;

      final publish = find.text('Review & Publish');
      await tester.ensureVisible(publish);
      await tester.pump();
      await tester.tap(publish);
      await tester.pump();
      expect(find.text('Please add a product photo first.'), findsOneWidget);

      // The voice flow already required a photo; with no stock image it
      // now genuinely waits for one instead of enhancing the stock bowl.
      await tester.ensureVisible(find.text('Speak product details'));
      await tester.pump();
      await tester.tap(find.text('Speak product details'));
      await tester.pump();
      expect(find.text('Listening... tap to stop'), findsNothing);

      // Nothing was uploaded, enhanced, transcribed or published.
      expect(backend.allRequests.length, requestsAtOpen);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('capturing a real photo uploads it and shows it', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);

      expect(backend.allRequests, contains('POST /api/media/upload'));
      expect(backend.uploadedBytes, greaterThan(0));
      expect(
        _networkImageUrls(tester),
        [ApiService.resolveImageUrl(_FakeBackend.uploadedPhotoPath)],
      );
      expect(find.byKey(const Key('upload-empty-camera')), findsNothing);
      expect(find.byKey(const Key('upload-change-photo')), findsOneWidget);
      expect(find.text('Change photo or video'), findsNothing);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('voice fills the empty form, then the pricing Q&A fills the price', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([_firstTurn(), _pricingComplete()]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);

      // Turn 1: product details.
      await _speak(tester);

      // No hidden "Pottery" category/craft hints reach the AI any more;
      // the Hindi voice request itself is unchanged.
      final first = backend.catalogRequests.first;
      expect(first['category'], '');
      expect(first['craft_type'], isNull);
      expect(first['voice_transcript'], 'यह नीला मिट्टी का कटोरा है');
      expect(first['voice_language'], 'hi');
      expect(first['voice_only'], isTrue);

      expect(_title(tester), 'नीला मिट्टी का कटोरा');
      expect(_description(tester), 'हाथ से बना नीले रंग का मिट्टी का कटोरा।');
      expect(_materials(tester), 'मिट्टी');
      expect(_category(tester), 'Pottery');
      expect(find.text('#मिट्टी'), findsOneWidget);

      // Pricing is still mid-Q&A: the follow-up is shown, spoken in Hindi,
      // and the price box waits instead of showing any value.
      expect(find.text(_followUpQuestion), findsOneWidget);
      expect(
        ttsCalls.where((c) => c.method == 'speak').map((c) => c.arguments),
        contains(_followUpQuestion),
      );
      expect(ttsCalls.any((c) => c.method == 'setLanguage' && c.arguments == 'hi-IN'), isTrue);
      expect(_priceField, findsNothing);

      // Turn 2: the screen re-armed the mic for the answer automatically.
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      final second = backend.catalogRequests[1];
      expect(second['expecting_field'], 'raw_material_cost');
      expect(second['category'], 'Pottery');
      expect(second['voice_transcript'], 'यह नीला मिट्टी का कटोरा है. तीन सौ रुपये');

      expect(find.text(_followUpQuestion), findsNothing);
      expect(_price(tester), '1100');
      expect(find.text('₹300'), findsOneWidget); // material cost
      expect(find.text('₹750'), findsOneWidget); // backend total cost
      // बाज़ार दाम is the fixed range, never the AI's (900–1400) estimate.
      expect(find.text('₹300 – ₹600'), findsOneWidget); // market range
      expect(find.text('₹900 – ₹1400'), findsNothing);
      expect(find.text('₹350'), findsOneWidget); // margin = 1100 - 750
      // The "cost + 20% skill margin" line is no longer shown.
      expect(find.text('Based on your cost + 20% skill margin'), findsNothing);

      // Editing the price still updates the margin live.
      await tester.enterText(_priceField, '1200');
      await tester.pump();
      expect(find.text('₹450'), findsOneWidget);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  // ------------------------------------------------------------------
  // Regression: the final other-cost question while the AI is rate-limited.
  // The backend reads "शून्य" itself (answer_accepted) — the app must move on,
  // not show "AI busy" and re-ask the same question forever.
  // ------------------------------------------------------------------

  const otherCostQuestion = 'इसके अलावा कोई और खर्च हुआ है? अगर नहीं, तो शून्य बताएं।';

  Map<String, dynamic> askingOtherCost() => {
        ..._firstTurn(),
        'follow_up_question': otherCostQuestion,
        'expecting_field': 'other_cost',
        'raw_material_cost': 300,
        'labour_time_hours': 4,
      };

  // Snackbars queue ("Heard: ..." comes first): watch them play out.
  Future<bool> busyMessageShown(WidgetTester tester) async {
    for (var i = 0; i < 16; i++) {
      if (find.text(ArtisanStrings.en.aiBusyAnswerAgain).evaluate().isNotEmpty) return true;
      await tester.pump(const Duration(milliseconds: 500));
    }
    return false;
  }

  // What the backend now returns when Groq is rate-limited but the answer was
  // parsed: no catalogue text (the route fills a placeholder title), only
  // the pricing state.
  Map<String, dynamic> unavailable({
    required bool answerAccepted,
    required bool needsMoreInfo,
    String? expectingField,
    String? question,
    Object? otherCost,
  }) =>
      {
        'source': 'unavailable',
        'answer_accepted': answerAccepted,
        'product_name': 'Handcrafted Product',
        'description': '',
        'materials': '',
        'features': <String>[],
        'keywords': <String>[],
        'category': 'Pottery',
        'needs_more_info': needsMoreInfo,
        'follow_up_question': question,
        'expecting_field': expectingField,
        'raw_material_cost': 300,
        'labour_time_hours': 4,
        'labour_cost': 400,
        'other_cost': otherCost,
        'suggested_price': needsMoreInfo ? null : 840,
        'total_cost': needsMoreInfo ? null : 700,
        'fair_price': needsMoreInfo ? null : 840,
        'margin_percent': 20,
        'pricing_basis': needsMoreInfo ? null : 'fair_price',
        'price_warnings': needsMoreInfo ? <String>[] : ['market_unavailable'],
      };

  testWidgets('other-cost "शून्य" while the AI is busy: accepted, pricing completes, no re-ask',
      (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'शून्य'])
      ..catalogResponses.addAll([
        askingOtherCost(),
        unavailable(answerAccepted: true, needsMoreInfo: false, otherCost: 0),
      ]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      expect(find.text(otherCostQuestion), findsOneWidget);
      // Clear earlier snackbars so a busy message could not hide behind them.
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
      await tester.pump(const Duration(seconds: 1));

      // The mic re-armed for the answer; the artisan says "शून्य".
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      // The answer was sent for the other-cost question with the known costs.
      final answer = backend.catalogRequests[1];
      expect(answer['expecting_field'], 'other_cost');
      expect(answer['voice_transcript'], 'यह नीला मिट्टी का कटोरा है. शून्य');
      expect(backend.catalogRequests, hasLength(2)); // asked once — no retry loop

      // Accepted: no "AI busy", the question is gone, pricing is filled.
      expect(await busyMessageShown(tester), isFalse);
      expect(find.text(otherCostQuestion), findsNothing);
      expect(_price(tester), '840');
      expect(find.text('₹0'), findsOneWidget); // other cost
      expect(find.text('₹700'), findsOneWidget); // total cost
      // The real catalogue from the earlier turn is untouched (no placeholder
      // title, no "AI unavailable" content warning).
      expect(_title(tester), 'नीला मिट्टी का कटोरा');
      expect(_description(tester), 'हाथ से बना नीले रंग का मिट्टी का कटोरा।');
      expect(find.text(ArtisanStrings.en.voiceFallbackWarning), findsNothing);
      // Not listening again, and the busy/processing state is cleared.
      expect(find.text('Listening... tap to stop'), findsNothing);
      expect(find.text(ArtisanStrings.en.speakProductDetails), findsOneWidget);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('the earlier AI market range is sent back and shown when the final turn is busy',
      (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'शून्य'])
      ..catalogResponses.addAll([
        // An AI turn with its market estimate (mid-conversation).
        {...askingOtherCost(), 'market_price_min': 900, 'market_price_max': 1400},
        // Rate-limited final turn: the backend priced with the carried range.
        {
          ...unavailable(answerAccepted: true, needsMoreInfo: false, otherCost: 0),
          'market_price_min': 900,
          'market_price_max': 1400,
          'price_warnings': <String>[],
        },
      ]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      // First request: no estimate known yet.
      expect(backend.catalogRequests[0]['known_market_price_min'], isNull);
      expect(backend.catalogRequests[0]['known_market_price_max'], isNull);

      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      // The AI's range travels with the known costs on the final turn...
      final last = backend.catalogRequests[1];
      expect(last['known_material_cost'], 300);
      expect(last['known_market_price_min'], 900);
      expect(last['known_market_price_max'], 1400);
      // ...while the बाज़ार दाम box still shows only the fixed range.
      expect(find.text('₹300 – ₹600'), findsOneWidget);
      expect(find.text('₹900 – ₹1400'), findsNothing);
      expect(find.text('₹0'), findsOneWidget); // other cost
      expect(_price(tester), '840');
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('no AI market range on any turn: nothing is invented or sent', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'पता नहीं', 'शून्य'])
      ..catalogResponses.addAll([
        askingOtherCost(), // no market_price_min/max
        // A fallback reply's range (if any) is never remembered as an AI estimate.
        {
          ...unavailable(answerAccepted: false, needsMoreInfo: true,
              expectingField: 'other_cost', question: otherCostQuestion),
          'market_price_min': 111,
          'market_price_max': 222,
        },
        unavailable(answerAccepted: true, needsMoreInfo: false, otherCost: 0),
      ]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);
      await tester.tap(find.text('Listening... tap to stop')); // answers again
      await _settle(tester);
      for (final request in backend.catalogRequests) {
        expect(request['known_market_price_min'], isNull);
        expect(request['known_market_price_max'], isNull);
      }
      expect(backend.catalogRequests, hasLength(3));
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('an amount accepted while the AI is busy moves on to the next question',
      (tester) async {
    const labourQuestion = 'इस उत्पाद को बनाने में कितना समय लगा? कृपया घंटे में बताएं।';
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'पांच सौ रुपये', 'चार घंटे'])
      ..catalogResponses.addAll([
        _firstTurn(),
        {
          ...unavailable(
            answerAccepted: true,
            needsMoreInfo: true,
            expectingField: 'labour_time_hours',
            question: labourQuestion,
          ),
          'raw_material_cost': 500,
          'labour_time_hours': null,
          'labour_cost': null,
        },
        _pricingComplete(),
      ]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      expect(await busyMessageShown(tester), isFalse);
      expect(find.text(_followUpQuestion), findsNothing); // material question answered
      expect(find.text(labourQuestion), findsOneWidget); // next question asked
      expect(find.text('Listening... tap to stop'), findsOneWidget); // listening for it
      expect(_title(tester), 'नीला मिट्टी का कटोरा');
      expect(backend.catalogRequests[1]['expecting_field'], 'raw_material_cost');

      // Answering the next question sends the accepted ₹500 along as known.
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);
      final next = backend.catalogRequests[2];
      expect(next['expecting_field'], 'labour_time_hours');
      expect(next['known_material_cost'], 500);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('an answer the backend could not read while the AI is busy is still re-asked',
      (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'पता नहीं', 'शून्य'])
      ..catalogResponses.addAll([
        askingOtherCost(),
        unavailable(
          answerAccepted: false,
          needsMoreInfo: true,
          expectingField: 'other_cost',
          question: otherCostQuestion,
        ),
        unavailable(answerAccepted: true, needsMoreInfo: false, otherCost: 0),
      ]);

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      // Earlier snackbars ("Heard: ...") would queue ahead of the busy one.
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      // Existing behaviour, unchanged: "AI busy", the same question again.
      expect(backend.catalogRequests, hasLength(2));
      expect(find.text('Listening... tap to stop'), findsOneWidget);
      expect(await busyMessageShown(tester), isTrue);
      expect(find.text(otherCostQuestion), findsOneWidget);
      expect(_title(tester), 'नीला मिट्टी का कटोरा');

      // Answering again ("शून्य", now readable) completes pricing.
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);
      expect(backend.catalogRequests, hasLength(3));
      expect(find.text(otherCostQuestion), findsNothing);
      expect(_price(tester), '840');
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('in Hindi: Hindi labels, while AI content, values and pricing are unchanged',
      (tester) async {
    const hi = ArtisanStrings.hi;
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([_firstTurn(), _pricingComplete()]);

    await http.runWithClient(() async {
      await _pumpScreen(tester, language: ArtisanLanguage.hi);

      // The surrounding UI is Hindi.
      // The page title and the "AI-generated details" heading were removed.
      expect(find.text('AI से बनाएँ'), findsNothing);
      expect(find.text('AI द्वारा बनाई गई जानकारी'), findsNothing);
      for (final label in [
        'उत्पाद की जानकारी बोलें',
        'उत्पाद का नाम',
        'विवरण',
        'सामग्री',
        'श्रेणी',
        'श्रेणी चुनें',
        'सुझाया गया दाम',
        'देखें और प्रकाशित करें',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(find.text('Speak product details'), findsNothing);
      expect(find.text('Product title'), findsNothing);

      await _takePhoto(tester, s: hi);
      await _speak(tester, s: hi);

      // The Hindi voice request is unchanged; categories stay backend values.
      final first = backend.catalogRequests.first;
      expect(first['voice_language'], 'hi');
      expect(first['voice_only'], isTrue);
      expect(first['category'], '');

      // AI-generated Hindi fields are shown exactly as returned.
      expect(_titleField(tester).controller!.text, 'नीला मिट्टी का कटोरा');
      expect(_fieldWithHint(tester, hi.descriptionHint).controller!.text,
          'हाथ से बना नीले रंग का मिट्टी का कटोरा।');
      expect(_fieldWithHint(tester, hi.materialsHint).controller!.text, 'मिट्टी');
      expect(find.text('#मिट्टी'), findsOneWidget);
      // The AI's (Hindi) follow-up question is untouched.
      expect(find.text(_followUpQuestion), findsOneWidget);
      // Listing not complete yet (pricing question pending): no platforms card.
      expect(find.byKey(const Key('marketplace-publish-card')), findsNothing);

      // Category: the value stays "Pottery"; only its label is Hindi.
      expect(_category(tester), 'Pottery');
      expect(find.text('मिट्टी के बर्तन'), findsOneWidget);
      expect(find.text('Pottery'), findsNothing);

      await tester.tap(find.text(hi.micListeningTapToStop));
      await _settle(tester);
      expect(backend.catalogRequests[1]['category'], 'Pottery');

      // Pricing: the same backend values, with Hindi labels.
      expect(_price(tester), '1100');
      expect(find.text('₹300'), findsOneWidget);
      expect(find.text('₹750'), findsOneWidget);
      expect(find.text('₹300 – ₹600'), findsOneWidget); // fixed बाज़ार दाम
      expect(find.text('₹900 – ₹1400'), findsNothing);
      expect(find.text('₹350'), findsOneWidget);
      // Removed: the "+20%" basis line, the inner AI heading, the margin note.
      expect(find.text('आपकी लागत + 20% हुनर के मुनाफ़े के आधार पर'), findsNothing);
      expect(find.text('बाज़ार दाम (AI का अनुमान)'), findsNothing);
      expect(find.text('हर पीस पर मुनाफ़ा (दाम − आपकी लागत)'), findsNothing);
      expect(find.text('बाज़ार दाम'), findsOneWidget); // the main heading stays
      for (final label in ['आपकी लागत', 'सामान की लागत', 'कुल लागत', 'अनुमानित मुनाफ़ा']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.enterText(_priceField, '1200');
      await tester.pump();
      expect(find.text('₹450'), findsOneWidget);
      // No "price changed" (or any other) explanation under the price.
      expect(find.text('आपने यह दाम बदला है (सुझाया गया: ₹1100)'), findsNothing);

      // B2B is offered exactly as before (its own, already-Hindi card).
      expect(find.text('💼 थोक में बेचें?'), findsOneWidget);
      expect(find.text('हाँ, थोक में बेचें'), findsOneWidget);

      // "Publish करें" platforms card: after the listing exists, after B2B,
      // right before Review & Publish (देखें और प्रकाशित करें).
      final card = find.byKey(const Key('marketplace-publish-card'));
      expect(card, findsOneWidget);
      expect(find.text('Publish करें'), findsOneWidget);
      final cardTop = tester.getTopLeft(card).dy;
      expect(tester.getTopLeft(find.text('💼 थोक में बेचें?')).dy, lessThan(cardTop));
      expect(cardTop, lessThan(tester.getTopLeft(find.text('देखें और प्रकाशित करें')).dy));

      // Selecting is visual only: no request is made.
      final requestsBeforeSelect = backend.allRequests.length;
      await tester.ensureVisible(find.byKey(const Key('marketplace-amazon')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('marketplace-amazon')));
      await tester.pump();
      expect(
        find.descendant(of: find.byKey(const Key('marketplace-amazon')), matching: find.byIcon(Icons.check_circle)),
        findsOneWidget,
      );
      expect(backend.allRequests.length, requestsBeforeSelect);

      // The page speaker now also narrates the platforms card.
      ttsCalls.clear();
      await tester.ensureVisible(find.byType(NarrationSpeakerButton));
      await tester.pump();
      await tester.tap(find.byType(NarrationSpeakerButton));
      await tester.pump();
      await tester.pump();
      final narration = ttsCalls.where((c) => c.method == 'speak').map((c) => c.arguments as String).single;
      expect(narration, contains(ArtisanNarration.marketplaceOptions));
      expect(backend.allRequests.length, requestsBeforeSelect);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('publishing asks for a category when none was chosen', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.add('यह एक सुंदर चीज़ है')
      ..catalogResponses.add({
        ..._pricingComplete(),
        // The backend could not map a category and fell back to ''.
        'category': '',
      });

    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);

      expect(_title(tester), isNotEmpty);
      expect(_price(tester), '1100');
      expect(_category(tester), isNull);

      // Earlier snackbars ("Heard: ...", "Got it!") would queue ahead of it.
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1)); // the current one's exit animation

      final requestsBeforePublish = backend.allRequests.length;
      final publish = find.text('Review & Publish');
      await tester.ensureVisible(publish);
      await tester.pump();
      await tester.tap(publish);
      await tester.pump();

      expect(find.text('Please select a product category.'), findsOneWidget);
      // Stopped before any translation/product-creation request.
      expect(backend.allRequests.length, requestsBeforePublish);

      await _drainTimers(tester);
    }, () => backend.client);
  });

  // ------------------------------------------------- publish success screen

  /// The workshop page the upload screen is opened from (and returns to).
  Future<void> openFromWorkshop(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ChangeNotifierProvider<AppState>(
      create: (_) => AppState(initialArtisanLanguage: ArtisanLanguage.en),
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const AiProductUploadScreen()),
                ),
                child: const Text('WORKSHOP'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('WORKSHOP'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(AiProductUploadScreen), findsOneWidget);
  }

  /// Fills the form (photo + spoken details with a category) and taps
  /// Review & Publish.
  Future<void> fillAndPublish(WidgetTester tester, _FakeBackend backend) async {
    await _takePhoto(tester);
    await _speak(tester);
    expect(_category(tester), isNotNull);
    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final publish = find.text('Review & Publish');
    await tester.ensureVisible(publish);
    await tester.pump();
    ttsCalls.clear();
    await tester.tap(publish);
  }

  Iterable<String> spoken() =>
      ttsCalls.where((c) => c.method == 'speak').map((c) => c.arguments as String);

  testWidgets('successful publish: green success screen, spoken line, back to the workshop after 5 s', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.add('यह नीला मिट्टी का कटोरा है')
      ..catalogResponses.add(_pricingComplete())
      ..createSucceeds = true;
    await http.runWithClient(() async {
      await openFromWorkshop(tester);
      await fillAndPublish(tester, backend);

      // Let the real publish chain (translate, image, create) finish.
      for (var i = 0; i < 60 && find.byType(PublishSuccessScreen).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.byType(PublishSuccessScreen), findsOneWidget);
      expect(backend.allRequests, contains('POST /api/products/'));
      await tester.pump(); // first frame on screen -> narration + countdown start
      await tester.pump(const Duration(milliseconds: 400)); // fade-in done

      // Green, check mark, the short message; no old dialog, no buttons.
      expect(find.text('Product published successfully!'), findsOneWidget);
      expect(find.byKey(const Key('publish-success-check')), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Craft Published!'), findsNothing);
      expect(find.text('Back to Workshop'), findsNothing);
      final onSuccess = find.byType(PublishSuccessScreen);
      for (final button in [ButtonStyleButton, IconButton, InkWell, GestureDetector]) {
        expect(find.descendant(of: onSuccess, matching: find.byType(button)), findsNothing,
            reason: '$button on the success screen');
      }
      final scaffold = tester.widget<Scaffold>(
        find.descendant(of: onSuccess, matching: find.byType(Scaffold)),
      );
      expect(scaffold.backgroundColor, AppTheme.forestGreen);

      // Spoken right away, exactly this (the mocked engine also "finishes"
      // at once — which must not close the screen early).
      expect(spoken().toList(), [ArtisanNarration.publishSuccess]);
      expect(ArtisanNarration.publishSuccess, 'आपका उत्पाद सफलतापूर्वक प्रकाशित हुआ।');

      // The back button does not leave it early.
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 3)); // ~3.4 s on screen
      expect(find.byType(PublishSuccessScreen), findsOneWidget);
      expect(find.text('WORKSHOP'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1400)); // ~4.8 s
      expect(find.byType(PublishSuccessScreen), findsOneWidget);

      // ~5 s: closes itself and returns to the workshop (upload screen gone).
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.byType(PublishSuccessScreen), findsNothing);
      expect(find.byType(AiProductUploadScreen), findsNothing);
      expect(find.text('WORKSHOP'), findsOneWidget);
      expect(spoken().toList(), [ArtisanNarration.publishSuccess], reason: 'nothing else spoken');

      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('failed publish: existing error message, no success screen', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.add('यह नीला मिट्टी का कटोरा है')
      ..catalogResponses.add(_pricingComplete())
      ..createSucceeds = false;
    await http.runWithClient(() async {
      await openFromWorkshop(tester);
      await fillAndPublish(tester, backend);

      for (var i = 0; i < 60 && find.textContaining('Unable to publish the product.').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.textContaining('Unable to publish the product.'), findsOneWidget);
      expect(find.byType(PublishSuccessScreen), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(AiProductUploadScreen), findsOneWidget, reason: 'stays on the form');
      expect(spoken(), isNot(contains(ArtisanNarration.publishSuccess)));

      await _drainTimers(tester);
    }, () => backend.client);
  });

  // ---------------------------------------------- fixed बाज़ार दाम (₹300–₹600)

  /// The बाज़ार दाम box's value, or null while the box is empty.
  String? marketShown(WidgetTester tester) {
    final value = find.byKey(const Key('market-range-value'));
    return value.evaluate().isEmpty ? null : tester.widget<Text>(value).data;
  }

  testWidgets('बाज़ार दाम is empty on the initial screen', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      expect(marketShown(tester), isNull);
      expect(find.text('₹300 – ₹600'), findsNothing);
      expect(find.text('Market Range (AI Estimate)'), findsNothing);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('AI pricing with a different market range and a cost-above-market warning: '
      'बाज़ार दाम stays ₹300 – ₹600, the other fields still follow the backend', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([
        _firstTurn(),
        {
          ..._pricingComplete(),
          'market_price_min': 120,
          'market_price_max': 250,
          'raw_material_cost': 300,
          'total_cost': 750,
          'fair_price': 900,
          'suggested_price': 900,
          'pricing_basis': 'fair_price',
          'price_warnings': ['cost_above_market'],
          'price_warning_message':
              'आपकी लागत ₹750 है, जो AI के अनुमानित बाज़ार दाम (अधिकतम ₹250) से ज़्यादा है। '
              'बाज़ार दाम सिर्फ़ AI का अनुमान है, असली दाम अलग हो सकते हैं।',
        },
      ]);
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      expect(marketShown(tester), isNull); // photo only: still empty

      await _speak(tester); // product details -> the AI asks about the cost
      expect(find.text(_followUpQuestion), findsOneWidget); // conversation kept
      expect(marketShown(tester), isNull); // cost question pending: still empty

      await tester.tap(find.text('Listening... tap to stop')); // the cost answer
      await _settle(tester);

      // The AI's range reached the backend's pricing flow as before...
      expect(backend.catalogRequests[1]['expecting_field'], 'raw_material_cost');
      // ...but the box still shows only the fixed range.
      expect(marketShown(tester), '₹300 – ₹600');
      expect(find.text('₹120 – ₹250'), findsNothing);

      // Other fields: exactly the backend's numbers / the existing formula.
      expect(_price(tester), '900'); // suggested price
      expect(find.text('₹750'), findsOneWidget); // total cost
      expect(find.text('₹150'), findsOneWidget); // margin = 900 - 750

      // Removed: cost+20% line, cost-above-market box, margin note, AI heading.
      expect(find.text('Based on your cost + 20% skill margin'), findsNothing);
      expect(find.textContaining('AI के अनुमानित बाज़ार दाम'), findsNothing);
      expect(find.text('Profit per piece (price − your cost)'), findsNothing);
      expect(find.text('Market Range (AI Estimate)'), findsNothing);

      // Editing the price still recalculates the margin live.
      await tester.enterText(_priceField, '1000');
      await tester.pump();
      expect(find.text('₹250'), findsOneWidget); // 1000 - 750
      expect(marketShown(tester), '₹300 – ₹600');
      await _drainTimers(tester);
    }, () => backend.client);
  });

  // ------------------------------- pricing boxes: values only, no messages

  /// Every Text inside the four pricing boxes (आपकी लागत, बाज़ार दाम,
  /// सुझाया गया दाम, अनुमानित मुनाफ़ा), found by their narration targets.
  List<String> pricingTexts(WidgetTester tester) {
    const ids = {
      NarrationTargets.yourCost,
      NarrationTargets.marketRange,
      NarrationTargets.suggestedPrice,
      NarrationTargets.margin,
    };
    final boxes = find.byWidgetPredicate((w) => w is NarrationHighlightTarget && ids.contains(w.id));
    expect(boxes, findsNWidgets(4));
    return tester
        .widgetList<Text>(find.descendant(of: boxes, matching: find.byType(Text)))
        .map((t) => t.data ?? '')
        .where((t) => t.isNotEmpty)
        .toList();
  }

  /// No explanation / warning wording of any kind.
  void expectNoPricingMessages(WidgetTester tester) {
    for (final fragment in [
      'Based on', 'skill margin', 'market', 'Market Range (AI', 'changed',
      'Profit per piece', 'loss', 'below', 'above',
      'आधार पर', 'बाज़ार अनुमान', 'अनुमानित बाज़ार', 'घाटा', 'बदला', 'हर पीस पर मुनाफ़ा', 'AI का अनुमान',
    ]) {
      expect(find.textContaining(fragment), findsNothing, reason: fragment);
    }
    expect(find.byIcon(Icons.info_outline), findsNothing); // the warning box icon
  }

  testWidgets('pricing boxes show no message before any AI pricing', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      expectNoPricingMessages(tester);
      // Inside the boxes: only the ₹ sign (बाज़ार दाम is still empty).
      expect(pricingTexts(tester).toSet(), {'₹'});
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('after AI pricing with warnings: only the prices, which still calculate', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([
        _firstTurn(),
        {
          ..._pricingComplete(),
          'total_cost': 420,
          'raw_material_cost': 300,
          'labour_cost': 100,
          'other_cost': 20,
          'fair_price': 510,
          'suggested_price': 510,
          'market_price_min': 300,
          'market_price_max': 480,
          'pricing_basis': 'market_capped',
          // The screenshot's warning, plus a market-comparison one.
          'price_warnings': ['fair_price_above_market'],
          'price_warning_message': 'उचित मुनाफ़े के साथ आपका दाम AI के बाज़ार अनुमान से थोड़ा ऊपर है।',
        },
      ]);
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      expect(_price(tester), '510'); // सुझाया गया दाम: only the price
      expect(find.text('₹420'), findsOneWidget); // total cost
      expect(find.text('₹90'), findsOneWidget); // अनुमानित मुनाफ़ा = 510 - 420
      expect(find.text('उचित मुनाफ़े के साथ आपका दाम AI के बाज़ार अनुमान से थोड़ा ऊपर है।'), findsNothing);
      expectNoPricingMessages(tester);
      // Inside the boxes: the cost-row labels and ₹ values only.
      for (final text in pricingTexts(tester)) {
        expect(text == '₹' || text.startsWith('₹') || const {'Material cost', 'Labour cost', 'Other cost', 'Total cost'}.contains(text),
            isTrue, reason: 'unexpected text in a pricing box: $text');
      }

      // Editing the price: profit recalculates, still no message appears.
      await tester.enterText(_priceField, '600');
      await tester.pump();
      expect(find.text('₹180'), findsOneWidget); // 600 - 420
      expectNoPricingMessages(tester);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('a stated price below cost: the loss shows only as the profit value', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([
        _firstTurn(),
        {
          ..._pricingComplete(),
          'total_cost': 750,
          'suggested_price': 500,
          'pricing_basis': 'artisan_stated',
          'price_warnings': ['stated_price_below_cost', 'cost_above_market'],
          'price_warning_message':
              'आपका बताया दाम ₹500 आपकी लागत ₹750 से कम है — इससे घाटा होगा। '
              'आपकी लागत ₹750 है, जो AI के अनुमानित बाज़ार दाम (अधिकतम ₹600) से ज़्यादा है। '
              'बाज़ार दाम सिर्फ़ AI का अनुमान है, असली दाम अलग हो सकते हैं।',
        },
      ]);
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      expect(_price(tester), '500');
      expect(find.text('₹-250'), findsOneWidget); // profit value only
      expectNoPricingMessages(tester);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('बाज़ार दाम stays empty while cost answers are still being collected', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      // Turn 2 answers the material cost but the AI still asks for more.
      ..catalogResponses.addAll([_firstTurn(), askingOtherCost()]);
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);

      expect(find.text(otherCostQuestion), findsOneWidget); // still asking
      expect(marketShown(tester), isNull);
      expect(find.text('₹300 – ₹600'), findsNothing);
      // The mic is re-armed for the next question; the recorder is static,
      // so stop it here rather than leak a live recording into later tests.
      await tester.runAsync(VoiceCaptureService.cancelRecording);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('a new photo (new product) clears the shown बाज़ार दाम again', (tester) async {
    final backend = _FakeBackend()
      ..transcripts.addAll(['यह नीला मिट्टी का कटोरा है', 'तीन सौ रुपये'])
      ..catalogResponses.addAll([_firstTurn(), _pricingComplete()]);
    await http.runWithClient(() async {
      await _pumpScreen(tester);
      await _takePhoto(tester);
      await _speak(tester);
      await tester.tap(find.text('Listening... tap to stop'));
      await _settle(tester);
      expect(marketShown(tester), '₹300 – ₹600'); // conversation complete
      expect(find.text('₹750'), findsOneWidget); // आपकी लागत filled too

      // The artisan starts a new product: a new photo via the photo area.
      final changePhoto = find.byKey(const Key('upload-change-photo'));
      await tester.ensureVisible(changePhoto);
      await tester.pump();
      await tester.tap(changePhoto);
      await tester.pump();
      await _settle(tester);
      expect(marketShown(tester), isNull);
      expect(find.text('₹300 – ₹600'), findsNothing);
      expect(find.text('₹750'), findsNothing); // the cost box cleared with it
      await _drainTimers(tester);
    }, () => backend.client);
  });
}
