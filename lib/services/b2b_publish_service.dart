import '../models/b2b_listing_model.dart';
import 'api_service.dart';

typedef CreateB2bListingFn = Future<B2BListingApiResponse> Function({
  required int productId,
  required B2BListingDraft draft,
});
typedef FetchB2bListingFn = Future<B2BListing?> Function(int productId);

enum B2BPublishOutcome {
  /// The listing was saved now.
  created,

  /// A listing with exactly these values already existed (an earlier
  /// attempt succeeded but its response was lost) — nothing new created.
  alreadySaved,

  /// A DIFFERENT listing already exists for this product — left untouched.
  conflict,

  /// The server rejected the values (e.g. bulk price above Product.price).
  invalid,

  /// Network/server/auth problem — safe to retry for the same product.
  failed,
}

class B2BPublishResult {
  final B2BPublishOutcome outcome;
  final B2BListing? listing;
  final List<String> errors;

  const B2BPublishResult(this.outcome, {this.listing, this.errors = const []});

  bool get succeeded =>
      outcome == B2BPublishOutcome.created || outcome == B2BPublishOutcome.alreadySaved;

  /// Only transient failures are worth retrying with the same values.
  bool get canRetry => outcome == B2BPublishOutcome.failed;
}

/// Attaches an optional B2B listing to a product that has ALREADY been
/// published. This is the only B2B step of publishing: it never creates,
/// re-creates or modifies the product (or its price/stock), so retrying it
/// for the same product id can never create a duplicate product.
class B2BPublishService {
  static Future<B2BPublishResult> createForProduct(
    int productId,
    B2BListingDraft draft, {
    CreateB2bListingFn create = ApiService.createB2bListing,
    FetchB2bListingFn fetch = ApiService.fetchB2bListing,
  }) async {
    final response = await create(productId: productId, draft: draft);

    switch (response.status) {
      case B2BListingApiStatus.created:
        return B2BPublishResult(B2BPublishOutcome.created, listing: response.listing);

      case B2BListingApiStatus.alreadyExists:
        // The server already has a listing for this product. If it is
        // exactly ours, an earlier attempt succeeded — that is success, not
        // an error, and nothing is created twice. Otherwise leave it alone.
        final existing = await fetch(productId);
        if (existing == null) {
          return const B2BPublishResult(B2BPublishOutcome.failed);
        }
        return existing.matches(draft)
            ? B2BPublishResult(B2BPublishOutcome.alreadySaved, listing: existing)
            : B2BPublishResult(B2BPublishOutcome.conflict, listing: existing);

      case B2BListingApiStatus.invalid:
        return B2BPublishResult(B2BPublishOutcome.invalid, errors: response.errors);

      case B2BListingApiStatus.unauthorized:
      case B2BListingApiStatus.forbidden:
      case B2BListingApiStatus.notFound:
      case B2BListingApiStatus.network:
      case B2BListingApiStatus.server:
        return const B2BPublishResult(B2BPublishOutcome.failed);
    }
  }
}
