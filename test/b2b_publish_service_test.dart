import 'package:artisanx/models/b2b_listing_model.dart';
import 'package:artisanx/services/b2b_publish_service.dart';
import 'package:flutter_test/flutter_test.dart';

const _draft = B2BListingDraft(
  availableQty: 200,
  minOrderQty: 25,
  productionDays: 15,
  bulkPrice: 270,
  unitCost: 200,
);

B2BListing _stored({double bulk = 270, double? cost = 200, int qty = 200}) => B2BListing(
      id: 1,
      productId: 41,
      isActive: true,
      availableQty: qty,
      minOrderQty: 25,
      productionDays: 15,
      bulkPrice: bulk,
      unitCostSnapshot: cost,
    );

/// Scripted fake of the B2B create/fetch API that records every call.
class _FakeApi {
  final List<B2BListingApiResponse> createResponses;
  final B2BListing? fetchResult;
  final List<int> createdFor = [];
  final List<int> fetchedFor = [];

  _FakeApi(this.createResponses, {this.fetchResult});

  Future<B2BListingApiResponse> create({required int productId, required B2BListingDraft draft}) async {
    createdFor.add(productId);
    return createResponses.removeAt(0);
  }

  Future<B2BListing?> fetch(int productId) async {
    fetchedFor.add(productId);
    return fetchResult;
  }

  Future<B2BPublishResult> publish(int productId) =>
      B2BPublishService.createForProduct(productId, _draft, create: create, fetch: fetch);
}

void main() {
  test('draft JSON matches the Stage 2 contract (money as 2-decimal strings)', () {
    expect(_draft.toJson(), {
      'available_qty': 200,
      'min_order_qty': 25,
      'production_days': 15,
      'bulk_price': '270.00',
      'unit_cost_snapshot': '200.00',
    });
    const noCost = B2BListingDraft(availableQty: 200, minOrderQty: 25, productionDays: 15, bulkPrice: 300);
    expect(noCost.toJson()['unit_cost_snapshot'], isNull);
  });

  test('B2B ON: listing created once for the published product id', () async {
    final api = _FakeApi([B2BListingApiResponse(B2BListingApiStatus.created, listing: _stored())]);
    final result = await api.publish(41);
    expect(result.outcome, B2BPublishOutcome.created);
    expect(result.succeeded, isTrue);
    expect(api.createdFor, [41]);
    expect(api.fetchedFor, isEmpty);
  });

  test('server rejection is reported, not retried', () async {
    final api = _FakeApi([
      const B2BListingApiResponse(B2BListingApiStatus.invalid, errors: ['bulk_price_above_retail']),
    ]);
    final result = await api.publish(41);
    expect(result.outcome, B2BPublishOutcome.invalid);
    expect(result.succeeded, isFalse);
    expect(result.canRetry, isFalse);
    expect(result.errors, ['bulk_price_above_retail']);
  });

  test('transient failure then retry: only the B2B call repeats, same product id', () async {
    for (final status in [
      B2BListingApiStatus.network,
      B2BListingApiStatus.server,
      B2BListingApiStatus.unauthorized,
    ]) {
      final api = _FakeApi([
        B2BListingApiResponse(status),
        B2BListingApiResponse(B2BListingApiStatus.created, listing: _stored()),
      ]);
      final first = await api.publish(41);
      expect(first.outcome, B2BPublishOutcome.failed, reason: '$status');
      expect(first.canRetry, isTrue);

      final retried = await api.publish(41);
      expect(retried.succeeded, isTrue);
      expect(api.createdFor, [41, 41]);
    }
  });

  test('409 with our exact values = earlier attempt succeeded (no failure, nothing new)', () async {
    final api = _FakeApi(
      [const B2BListingApiResponse(B2BListingApiStatus.alreadyExists)],
      fetchResult: _stored(),
    );
    final result = await api.publish(41);
    expect(result.outcome, B2BPublishOutcome.alreadySaved);
    expect(result.succeeded, isTrue);
    expect(api.fetchedFor, [41]);
  });

  test('409 with different values = conflict, existing listing left alone', () async {
    final api = _FakeApi(
      [const B2BListingApiResponse(B2BListingApiStatus.alreadyExists)],
      fetchResult: _stored(bulk: 250),
    );
    final result = await api.publish(41);
    expect(result.outcome, B2BPublishOutcome.conflict);
    expect(result.succeeded, isFalse);
    expect(result.canRetry, isFalse);
  });

  test('409 that cannot be read back stays retryable', () async {
    final api = _FakeApi([const B2BListingApiResponse(B2BListingApiStatus.alreadyExists)]);
    final result = await api.publish(41);
    expect(result.outcome, B2BPublishOutcome.failed);
    expect(result.canRetry, isTrue);
  });

  test('matches() compares every persisted value, tolerating money rounding', () {
    expect(_stored().matches(_draft), isTrue);
    expect(_stored(bulk: 270.001).matches(_draft), isTrue);
    expect(_stored(qty: 199).matches(_draft), isFalse);
    expect(_stored(cost: null).matches(_draft), isFalse);
    const noCost = B2BListingDraft(availableQty: 200, minOrderQty: 25, productionDays: 15, bulkPrice: 270);
    expect(_stored(cost: null).matches(noCost), isTrue);
  });

  test('B2BListing.fromJson parses the Stage 2 response (money as strings)', () {
    final listing = B2BListing.fromJson({
      'id': 7,
      'product_id': 41,
      'is_active': true,
      'available_qty': 200,
      'min_order_qty': 25,
      'production_days': 15,
      'bulk_price': '270.00',
      'unit_cost_snapshot': null,
      'created_at': '2026-09-30T00:00:00Z',
      'updated_at': '2026-09-30T00:00:00Z',
    });
    expect(listing.productId, 41);
    expect(listing.bulkPrice, 270);
    expect(listing.unitCostSnapshot, isNull);
  });
}
