import 'package:artisanx/models/b2b_voice_turn_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('B2BVoiceTurnResult.fromJson', () {
    test('needs_more_info turn (real backend shape)', () {
      final r = B2BVoiceTurnResult.fromJson({
        'status': 'needs_more_info',
        'parsed_ok': true,
        'validation_ok': true,
        'available_qty': 200,
        'production_days': null,
        'min_order_qty': null,
        'expecting_field': 'production_days',
        'needs_more_info': true,
        'follow_up_question': 'इतने पीस तैयार करने में कितने दिन लगेंगे?',
        'bulk_price': null,
        'price_warnings': <String>[],
      });
      expect(r.isComplete, isFalse);
      expect(r.answerRejected, isFalse);
      expect(r.availableQty, 200);
      expect(r.expectingField, B2BField.productionDays);
      expect(r.followUpQuestion, 'इतने पीस तैयार करने में कितने दिन लगेंगे?');
      expect(r.bulkPrice, isNull);
    });

    test('complete turn parses money sent as JSON strings', () {
      final r = B2BVoiceTurnResult.fromJson({
        'status': 'complete',
        'available_qty': 200,
        'production_days': 15,
        'min_order_qty': 25,
        'expecting_field': null,
        'needs_more_info': false,
        'follow_up_question': null,
        'bulk_price': '270',
        'price_floor': '200',
        'price_ceiling': '300.00',
        'unit_cost_known': true,
        'price_warnings': ['x'],
      });
      expect(r.isComplete, isTrue);
      expect(r.bulkPrice, 270);
      expect(r.priceFloor, 200);
      expect(r.priceCeiling, 300);
      expect(r.unitCostKnown, isTrue);
      expect(r.priceWarnings, ['x']);
    });

    test('rejected answers keep known values and expose the Hindi message', () {
      for (final status in ['parse_failed', 'validation_failed']) {
        final r = B2BVoiceTurnResult.fromJson({
          'status': status,
          'available_qty': 200,
          'expecting_field': 'production_days',
          'needs_more_info': true,
          'error': 'no_number',
          'error_message': 'माफ़ कीजिए, संख्या समझ नहीं आई।',
        });
        expect(r.answerRejected, isTrue, reason: status);
        expect(r.availableQty, 200);
        expect(r.expectingField, B2BField.productionDays);
        expect(r.errorMessage, 'माफ़ कीजिए, संख्या समझ नहीं आई।');
      }
    });

    test('missing/empty fields are null, never invented', () {
      final r = B2BVoiceTurnResult.fromJson({'needs_more_info': true, 'follow_up_question': ''});
      expect(r.status, 'needs_more_info');
      expect(r.followUpQuestion, isNull);
      expect(r.availableQty, isNull);
      expect(r.bulkPrice, isNull);
      expect(r.priceWarnings, isEmpty);
    });
  });

  test('outcome distinguishes a result from a failed request', () {
    const failed = B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.network);
    expect(failed.isSuccess, isFalse);
    expect(failed.result, isNull);
    final ok = B2BVoiceTurnOutcome.success(
      B2BVoiceTurnResult.fromJson({'status': 'complete', 'needs_more_info': false}),
    );
    expect(ok.isSuccess, isTrue);
  });
}
