// Login screen Aadhaar demo scan: the camera icon takes a photo that stays on
// the device, shows a short "Scanning Aadhaar..." overlay, then fills the
// demo phone number and the random OTP from the existing /auth/request-otp.
// Login itself still happens only through the existing Continue button.

import 'dart:convert';
import 'dart:io';

import 'package:artisanx/config/demo_config.dart';
import 'package:artisanx/l10n/artisan_language.dart';
import 'package:artisanx/providers/app_state.dart';
import 'package:artisanx/screens/artisan/artisan_dashboard_screen.dart';
import 'package:artisanx/screens/auth/welcome_auth_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

const _imagePickerChannel = MethodChannel('plugins.flutter.io/image_picker');

/// A valid 1x1 PNG, the "Aadhaar photo" the fake camera returns.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Backend stand-in recording every request. request-otp answers with the
/// next of [otps] as `debug_otp` (like the console fallback); login answers
/// with an artisan; product/order lists are empty.
class _Backend {
  _Backend({this.otpDown = false});

  static const otps = ['483721', '905164'];
  final bool otpDown;
  final List<http.Request> requests = [];
  int _otpIndex = 0;

  /// Everything except AppState's own startup product/order reads.
  List<http.Request> get screenRequests => requests
      .where((r) => !(r.method == 'GET' &&
          (r.url.path.endsWith('/products/') || r.url.path.endsWith('/orders/'))))
      .toList();

  Iterable<String> get paths => screenRequests.map((r) => r.url.path);

  MockClient get client => MockClient((request) async {
        requests.add(request);
        final path = request.url.path;
        if (path.endsWith('/auth/request-otp')) {
          if (otpDown) return http.Response('unavailable', 503);
          final phone = (jsonDecode(request.body) as Map)['phone'];
          return http.Response(
            jsonEncode({
              'message': 'OTP generated',
              'phone': phone,
              'debug_otp': otps[_otpIndex++ % otps.length],
              'sms_sent': false,
              'provider': 'console_fallback',
            }),
            200,
          );
        }
        if (path.endsWith('/auth/login')) {
          return http.Response(
            jsonEncode({
              'access_token': 'test-token',
              'user': {'id': 7, 'name': 'Asha', 'phone': '+91 9000000001', 'role': 'artisan'},
            }),
            200,
          );
        }
        if (path.endsWith('/products/') || path.endsWith('/orders/')) {
          return http.Response('[]', 200);
        }
        return http.Response('unavailable', 503);
      });
}

late Directory _tempDir;
late List<MethodCall> _pickerCalls;
late List<String> _photoPaths;

/// What the fake camera does: null = the user backs out.
bool _cameraTakesPhoto = true;

TextField _field(WidgetTester tester, int index) =>
    tester.widget<TextField>(find.byType(TextField).at(index));
String _phone(WidgetTester tester) => _field(tester, 0).controller!.text;
String _otp(WidgetTester tester) => _field(tester, 1).controller!.text;

Finder get _camera => find.byKey(const Key('pehchan-scan-camera'));
Finder get _overlay => find.byKey(const Key('aadhaar-scan-overlay'));

Future<void> _pumpLogin(
  WidgetTester tester,
  _Backend backend, {
  ArtisanLanguage language = ArtisanLanguage.en,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  final appState = http.runWithClient(
    () => AppState(initialArtisanLanguage: language),
    () => backend.client,
  );
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
    value: appState,
    child: const MaterialApp(home: WelcomeAuthScreen()),
  ));
  await tester.pump();
  await tester.pump();
}

/// Taps the camera icon and lets the real photo file read finish, stopping
/// as soon as the scan overlay is up (little fake time passes).
Future<void> _tapCameraUntilScanning(WidgetTester tester) async {
  await tester.ensureVisible(_camera);
  await tester.pump();
  await tester.tap(_camera);
  for (var i = 0; i < 50 && _overlay.evaluate().isEmpty; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump();
  }
}

/// A full scan: camera, overlay, and the 1.6 s scan running out.
Future<void> _scan(WidgetTester tester) async {
  await _tapCameraUntilScanning(tester);
  expect(_overlay, findsOneWidget);
  await tester.pump(const Duration(milliseconds: 1700));
  await tester.pump();
}

/// Lets snackbars and request timeouts expire so no timer outlives the test.
Future<void> _drainTimers(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 31));
}

void main() {
  setUp(() {
    // The demo number normally comes from demo_config.json; a placeholder here.
    DemoConfig.aadhaarPhoneOverride = '9000000001';
    _tempDir = Directory.systemTemp.createTempSync('kalasetu_aadhaar_test');
    _pickerCalls = [];
    _photoPaths = [];
    _cameraTakesPhoto = true;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_imagePickerChannel, (call) async {
      _pickerCalls.add(call);
      if (call.method != 'pickImage' || !_cameraTakesPhoto) return null;
      final photo = File('${_tempDir.path}/aadhaar_${_photoPaths.length}.png')
        ..writeAsBytesSync(_png);
      _photoPaths.add(photo.path);
      return photo.path;
    });
  });

  tearDown(() {
    DemoConfig.aadhaarPhoneOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_imagePickerChannel, null);
    _tempDir.deleteSync(recursive: true);
  });

  testWidgets('the login screen opens with empty phone and OTP fields', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);

      expect(_phone(tester), isEmpty);
      expect(_otp(tester), isEmpty);
      expect(_camera, findsOneWidget);
      expect(_overlay, findsNothing);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('camera -> scanning overlay ~1.6 s -> phone and random OTP filled', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);

      await _tapCameraUntilScanning(tester);

      // Straight to the device camera (source 0 = camera).
      expect(_pickerCalls.map((c) => c.method), ['pickImage']);
      expect((_pickerCalls.single.arguments as Map)['source'], 0);

      // Scanning state with the captured photo; fields not filled yet.
      expect(_overlay, findsOneWidget);
      expect(find.text('Scanning Aadhaar...'), findsOneWidget);
      expect(find.descendant(of: _overlay, matching: find.byType(Image)), findsOneWidget);
      expect(_phone(tester), isEmpty);
      expect(_otp(tester), isEmpty);

      await tester.pump(const Duration(milliseconds: 1000));
      expect(_overlay, findsOneWidget, reason: 'still scanning after 1 s');

      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(_overlay, findsNothing, reason: 'scan over after ~1.6 s');
      expect(find.text('Scanning Aadhaar...'), findsNothing);

      expect(_phone(tester), '9000000001');
      expect(_otp(tester), '483721');
      expect(_otp(tester), matches(RegExp(r'^\d{6}$')));

      // No debug message showing the OTP, no login, no navigation.
      expect(find.textContaining('483721'), findsOneWidget); // the field only
      expect(find.byType(SnackBar), findsNothing);
      expect(find.byType(ArtisanDashboardScreen), findsNothing);
      expect(backend.paths.where((p) => p.endsWith('/auth/login')), isEmpty);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('the photo is never uploaded and its temporary file is removed', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);
      await _scan(tester);

      // Only the existing OTP request, for the demo number; no upload,
      // no Pehchan verification, nothing carrying image bytes.
      expect(backend.paths.toList(), [endsWith('/auth/request-otp')]);
      expect(jsonDecode(backend.screenRequests.single.body), {'phone': '+91 9000000001'});
      expect(backend.paths.where((p) => p.contains('/media/') || p.contains('verify-pehchan')), isEmpty);

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      expect(_photoPaths, hasLength(1));
      expect(File(_photoPaths.single).existsSync(), isFalse);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('every successful scan fills a fresh OTP', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);

      await _scan(tester);
      expect(_otp(tester), '483721');

      await _scan(tester);
      expect(_phone(tester), '9000000001');
      expect(_otp(tester), '905164');
      expect(backend.paths.where((p) => p.endsWith('/auth/request-otp')), hasLength(2));
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('Continue after the scan uses the existing login flow', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);
      await _scan(tester);

      await tester.tap(find.text('Continue securely'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final login = backend.requests.singleWhere((r) => r.url.path.endsWith('/auth/login'));
      expect(jsonDecode(login.body), {
        'phone': '+91 9000000001',
        'otp': '483721',
        'role': 'artisan',
      });
      expect(find.byType(ArtisanDashboardScreen), findsOneWidget);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('backing out of the camera changes nothing', (tester) async {
    final backend = _Backend();
    _cameraTakesPhoto = false;
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);
      await tester.ensureVisible(_camera);
      await tester.tap(_camera);
      await tester.pump(const Duration(milliseconds: 500));

      expect(_pickerCalls.map((c) => c.method), ['pickImage']);
      expect(_overlay, findsNothing);
      expect(_phone(tester), isEmpty);
      expect(_otp(tester), isEmpty);
      expect(backend.screenRequests, isEmpty);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('backend unreachable: phone filled, OTP left empty, error shown', (tester) async {
    final backend = _Backend(otpDown: true);
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);
      await _scan(tester);

      expect(_overlay, findsNothing);
      expect(_phone(tester), '9000000001');
      expect(_otp(tester), isEmpty);
      expect(find.textContaining('Unable to send OTP'), findsOneWidget);
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('manual entry still works: typed number goes to request-otp unchanged', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);

      await tester.enterText(find.byType(TextField).at(0), '98765 43210');
      await tester.tap(find.text('Send OTP'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(jsonDecode(backend.screenRequests.single.body), {'phone': '+91 98765 43210'});
      expect(_otp(tester), '483721'); // existing debug-OTP auto-fill
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('Hindi: the scanning label follows the chosen language', (tester) async {
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend, language: ArtisanLanguage.hi);
      await _tapCameraUntilScanning(tester);

      expect(find.text('आधार स्कैन हो रहा है...'), findsOneWidget);
      expect(find.text('Scanning Aadhaar...'), findsNothing);

      await tester.pump(const Duration(milliseconds: 1700));
      await tester.pump();
      expect(_phone(tester), '9000000001');
      await _drainTimers(tester);
    }, () => backend.client);
  });

  testWidgets('built without demo_config.json: no camera, a clear message, fields stay empty', (tester) async {
    DemoConfig.aadhaarPhoneOverride = '';
    final backend = _Backend();
    await http.runWithClient(() async {
      await _pumpLogin(tester, backend);
      await tester.ensureVisible(_camera);
      await tester.tap(_camera);
      await tester.pump();

      expect(_pickerCalls, isEmpty);
      expect(find.textContaining('Demo phone number not configured'), findsOneWidget);
      expect(_phone(tester), isEmpty);
      expect(_otp(tester), isEmpty);
      expect(backend.screenRequests, isEmpty);
      await _drainTimers(tester);
    }, () => backend.client);
  });
}
