// Geotag UI demo: "📍 Add my location" on Create with AI fills the fixed
// "Jaipur, Rajasthan" (no GPS, no permission, no API call); a product
// published with it shows "📍 Crafted in Jaipur, Rajasthan" on the customer
// product page — and nothing extra for any other product.
import 'dart:convert';
import 'dart:io';

import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/l10n/artisan_strings.dart';
import 'package:artisanx/models/product_model.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/ai_product_upload_screen.dart';
import 'package:artisanx/l10n/artisan_narration.dart';
import 'package:artisanx/screens/customer/product_details_screen.dart';
import 'package:artisanx/widgets/narration_highlight.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _crafted = '📍 Crafted in Jaipur, Rajasthan';
const _createdId = 77;

/// Answers the photo upload and product creation; everything else
/// (enhancer, translation, product list...) is "down", as in the other tests.
class _FakeBackend {
  final List<String> requests = [];

  MockClient get client => MockClient((request) async {
        final path = request.url.path;
        requests.add('${request.method} $path');
        if (path.endsWith('/media/upload')) {
          return _json({'url': '/uploads/products/camera_photo.jpg'});
        }
        if (request.method == 'POST' && path.endsWith('/products/')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return _json({...body, 'id': _createdId, 'seller_id': 1, 'image_url': ''}, status: 201);
        }
        if (path.endsWith('/products/') || path.endsWith('/orders/')) return _json([]);
        return http.Response('unavailable', 503);
      });

  static http.Response _json(Object body, {int status = 200}) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
}

const _ttsChannel = MethodChannel('flutter_tts');
const _pathChannel = MethodChannel('plugins.flutter.io/path_provider');
const _imagePickerChannel = MethodChannel('plugins.flutter.io/image_picker');

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

Future<void> _pumpCreate(WidgetTester tester, AppState appState, {bool hindi = false}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = hindi ? 1.5 : 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: const MaterialApp(home: AiProductUploadScreen()),
  ));
  await tester.pump();
}

Future<void> _pumpDetails(WidgetTester tester, AppState appState, ProductModel product) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: MaterialApp(home: ProductDetailsScreen(product: product)),
  ));
  await tester.pump();
}

ProductModel _product(int id) => ProductModel.fromJson({
      'id': id, 'name': 'Blue Vase', 'description': 'Handmade', 'price': '770', 'stock': 5,
      'seller_name': 'Asha', 'image_url': '', 'made_in': 'Jaipur',
    });

/// Location and category live in the collapsed "और जानकारी" section:
/// roll it open first (a tap on its bar), unless it already is.
Future<void> _openMoreInfo(WidgetTester tester) async {
  final panel = find.descendant(
    of: find.byKey(const Key('more-info-panel')),
    matching: find.byType(AnimatedCrossFade),
  );
  if (tester.widget<AnimatedCrossFade>(panel).crossFadeState == CrossFadeState.showSecond) return;
  final bar = find.descendant(of: find.byKey(const Key('more-info-panel')), matching: find.byType(InkWell)).first;
  await tester.ensureVisible(bar);
  await tester.pump();
  await tester.tap(bar);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

Future<void> _tapLocation(WidgetTester tester) async {
  await _openMoreInfo(tester);
  final field = find.byKey(const Key('location-field'));
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.tap(field);
  await tester.pump();
}

/// Photo (faked camera, opened directly -> upload), the required fields, then
/// "Review & Publish" — the existing publish flow, unchanged.
Future<void> _fillAndPublish(WidgetTester tester) async {
  final reportError = FlutterError.onError;
  FlutterError.onError = (details) {
    final error = details.exception;
    if (error is NetworkImageLoadException) return; // stock thumbnails / preview in tests
    reportError?.call(details);
  };
  try {
    final camera = find.byKey(const Key('upload-empty-camera'));
    await tester.ensureVisible(camera);
    await tester.pump();
    await tester.tap(camera); // opens the (faked) device camera directly
    await tester.pump();
    await _settle(tester);

    TextField byHint(String hint) => tester.widget<TextField>(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == hint));
    // The product-name field has no hint: find it by its narration target.
    tester.widget<TextField>(find.descendant(
      of: find.byWidgetPredicate((w) => w is NarrationHighlightTarget && w.id == NarrationTargets.title),
      matching: find.byType(TextField),
    )).controller!.text = 'Blue Vase';
    byHint('Enter craft description...').controller!.text = 'Handmade blue vase';
    tester
        .widget<TextField>(find.byWidgetPredicate(
            (w) => w is TextField && w.keyboardType == TextInputType.number))
        .controller!
        .text = '770';

    await _openMoreInfo(tester);
    final dropdown = find.byType(DropdownButton<String>);
    await tester.ensureVisible(dropdown);
    await tester.pump();
    await tester.tap(dropdown);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text(ArtisanStrings.en.categoryLabel('Pottery')).last);
    await tester.pump(const Duration(milliseconds: 500));

    tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).clearSnackBars();
    final publish = find.text('Review & Publish');
    await tester.ensureVisible(publish);
    await tester.pump();
    await tester.tap(publish);
    await _settle(tester);
  } finally {
    FlutterError.onError = reportError;
  }
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('kalasetu_geotag_test');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_ttsChannel, (call) async => 1);
    messenger.setMockMethodCallHandler(_pathChannel, (call) async => tempDir.path);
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

  // ------------------------------------------------------------ artisan side

  testWidgets('Create with AI: location starts empty; the tap fills "Jaipur, Rajasthan"', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      final appState = AppState(initialArtisanLanguage: ArtisanLanguage.en);
      await _pumpCreate(tester, appState);

      expect(find.text('LOCATION'), findsOneWidget);
      expect(find.text('📍 Add my location'), findsOneWidget);
      expect(find.text('Jaipur, Rajasthan'), findsNothing);

      final requestsBefore = backend.requests.length;
      await _tapLocation(tester);

      expect(find.text('Jaipur, Rajasthan'), findsOneWidget);
      expect(find.text('📍 Add my location'), findsNothing);
      expect(backend.requests.length, requestsBefore); // no API call
      // Nothing reaches the customer side until a product is published.
      expect(appState.demoCraftedIn(_createdId), isNull);
      expect(tester.takeException(), isNull);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('Create with AI in Hindi: Hindi button, the same fixed value', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      await _pumpCreate(tester, AppState(initialArtisanLanguage: ArtisanLanguage.hi), hindi: true);
      expect(find.text('स्थान'), findsOneWidget);
      expect(find.text('📍 मेरा स्थान जोड़ें'), findsOneWidget);
      await _tapLocation(tester);
      expect(find.text('Jaipur, Rajasthan'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('publishing with the location tags THAT product for the customer page', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      final appState = AppState(initialArtisanLanguage: ArtisanLanguage.en);
      await _pumpCreate(tester, appState);
      await _tapLocation(tester);
      await _fillAndPublish(tester);

      expect(backend.requests, contains('POST /api/products/'));
      expect(appState.demoCraftedIn(_createdId), 'Jaipur, Rajasthan');
      // The location was never sent to the backend.
      expect(backend.requests.where((r) => r.contains('location')), isEmpty);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('publishing without the location tags nothing', (tester) async {
    final backend = _FakeBackend();
    await http.runWithClient(() async {
      final appState = AppState(initialArtisanLanguage: ArtisanLanguage.en);
      await _pumpCreate(tester, appState);
      await _fillAndPublish(tester);

      expect(backend.requests, contains('POST /api/products/'));
      expect(appState.demoCraftedIn(_createdId), isNull);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  // ----------------------------------------------------------- customer side

  testWidgets('product page: no "Crafted in" line unless the artisan added the location', (tester) async {
    final appState = AppState();
    await _pumpDetails(tester, appState, _product(_createdId));
    expect(find.text(_crafted), findsNothing);
    expect(find.byKey(const Key('crafted-in-location')), findsNothing);

    // Another product's location does not show here.
    appState.setDemoCraftedIn(99, AppState.demoArtisanLocation);
    await tester.pump();
    expect(find.text(_crafted), findsNothing);

    appState.setDemoCraftedIn(_createdId, AppState.demoArtisanLocation);
    await tester.pump();
    expect(find.text(_crafted), findsOneWidget);
    // Right under the artisan line.
    final byLine = tester.getBottomLeft(find.text('By Asha • Master Potter')).dy;
    expect(tester.getTopLeft(find.text(_crafted)).dy, greaterThan(byLine));
    expect(tester.takeException(), isNull);
  });
}
