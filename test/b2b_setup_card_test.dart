import 'package:artisanx/models/b2b_voice_turn_model.dart';
import 'package:artisanx/widgets/b2b_setup_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Calls {
  final List<String> log = [];
}

Widget _host(B2BSetupCard card) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: card)),
    );

B2BSetupCard _card(
  _Calls calls, {
  required B2BSetupPhase phase,
  int? available,
  int? days,
  int? moq,
  double? bulk,
  bool? unitCostKnown,
  bool priceStale = false,
  String? question,
  String? answerError,
  String? requestError,
}) {
  return B2BSetupCard(
    phase: phase,
    productName: 'नीली फूलदान',
    availableQty: available,
    productionDays: days,
    minOrderQty: moq,
    bulkPrice: bulk,
    unitCostKnown: unitCostKnown,
    priceStale: priceStale,
    currentQuestion: question,
    answerErrorMessage: answerError,
    requestErrorMessage: requestError,
    summaryToRead: 'summary',
    onEnable: () => calls.log.add('enable'),
    onMicTap: () => calls.log.add('mic'),
    onRetry: () => calls.log.add('retry'),
    onCancel: () => calls.log.add('cancel'),
    onChangeField: (f) => calls.log.add('change:$f'),
    onConfirm: () => calls.log.add('confirm'),
    onEditAgain: () => calls.log.add('edit'),
    onRefreshPrice: () => calls.log.add('refresh'),
    onListenSummary: () => calls.log.add('listen'),
  );
}

void main() {
  testWidgets('offer shows the Hindi prompt and enables B2B', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(calls, phase: B2BSetupPhase.offer)));
    expect(find.text('💼 थोक में बेचें?'), findsOneWidget);
    await tester.tap(find.text('हाँ, थोक में बेचें'));
    expect(calls.log, ['enable']);
  });

  testWidgets('collecting keeps earlier answers visible while re-asking', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.collecting,
      available: 200,
      question: 'इतने पीस तैयार करने में कितने दिन लगेंगे?',
      answerError: 'माफ़ कीजिए, संख्या समझ नहीं आई।',
    )));
    expect(find.text('इतने पीस तैयार करने में कितने दिन लगेंगे?'), findsOneWidget);
    expect(find.text('माफ़ कीजिए, संख्या समझ नहीं आई।'), findsOneWidget);
    expect(find.text('200 पीस'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.tap(find.text('रद्द करें'));
    expect(calls.log, ['mic', 'cancel']);
  });

  testWidgets('request failure offers a retry', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.collecting,
      available: 200,
      question: 'q',
      requestError: 'इंटरनेट या सर्वर से जुड़ नहीं पाए।',
    )));
    await tester.tap(find.text('फिर से कोशिश करें'));
    expect(calls.log, ['retry']);
  });

  testWidgets('preview shows values with source labels and change/confirm', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.preview,
      available: 200,
      days: 15,
      moq: 25,
      bulk: 270,
      unitCostKnown: true,
    )));
    expect(find.text('नीली फूलदान'), findsOneWidget);
    expect(find.text('200 पीस'), findsOneWidget);
    expect(find.text('25 पीस'), findsOneWidget);
    expect(find.text('15 दिन'), findsOneWidget);
    expect(find.text('₹270 / पीस'), findsOneWidget);
    expect(find.text('आपने बताया'), findsNWidgets(3));
    expect(find.text('हिसाब से'), findsOneWidget);

    await tester.tap(find.text('बदलें').first);
    await tester.tap(find.text('ठीक है, पक्का करें'));
    expect(calls.log, ['change:${B2BField.availableQty}', 'confirm']);
  });

  testWidgets('stale or missing bulk price cannot be confirmed', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.preview,
      available: 200,
      days: 15,
      moq: 25,
      bulk: 270,
      priceStale: true,
    )));
    await tester.tap(find.text('ठीक है, पक्का करें'));
    expect(calls.log, isEmpty);
    await tester.tap(find.text('थोक कीमत फिर से निकालें'));
    expect(calls.log, ['refresh']);

    final calls2 = _Calls();
    await tester.pumpWidget(_host(_card(calls2, phase: B2BSetupPhase.preview, available: 200, days: 15, moq: 25)));
    expect(find.text('नहीं निकल सकी'), findsOneWidget);
    await tester.tap(find.text('ठीक है, पक्का करें'));
    expect(calls2.log, isEmpty);
  });

  testWidgets('unknown unit cost is explained, not hidden', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.preview,
      available: 200,
      days: 15,
      moq: 25,
      bulk: 300,
      unitCostKnown: false,
    )));
    expect(find.textContaining('लागत पता नहीं है'), findsOneWidget);
  });

  testWidgets('confirmed state has no confirm button and can be edited', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_host(_card(
      calls,
      phase: B2BSetupPhase.confirmed,
      available: 200,
      days: 15,
      moq: 25,
      bulk: 270,
    )));
    expect(find.text('💼 थोक बिक्री तैयार'), findsOneWidget);
    expect(find.text('ठीक है, पक्का करें'), findsNothing);
    await tester.tap(find.text('बदलें'));
    expect(calls.log, ['edit']);
  });
}
