import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/product_model.dart';
import '../services/api_service.dart';

/// What the customer search area should show.
enum ProductSearchStatus {
  /// No query: the normal catalogue is shown, no search request is made.
  idle,

  /// Waiting for the debounce or the backend.
  loading,
  success,

  /// The backend returned no products.
  empty,
  error,
}

typedef ProductSearcher = Future<List<ProductModel>> Function(String query);

/// Customer search state, kept separate from AppState's catalogue.
///
/// - Debounced: one request after the customer pauses typing, not one per
///   keystroke.
/// - Latest query wins: every request carries a generation number; a
///   response for an older query (or one arriving after [dispose]) is
///   dropped, so "blue" can never overwrite the results for "blue vase".
/// - The query is sent exactly as typed — no price parsing, translation or
///   filtering here; the backend does all of that.
class ProductSearchController extends ChangeNotifier {
  ProductSearchController({
    ProductSearcher? search,
    this.debounce = const Duration(milliseconds: 400),
  }) : _search = search ?? ApiService.searchProducts;

  final ProductSearcher _search;
  final Duration debounce;

  Timer? _timer;
  int _generation = 0;
  bool _disposed = false;

  ProductSearchStatus _status = ProductSearchStatus.idle;
  String _query = '';
  List<ProductModel> _results = const [];

  ProductSearchStatus get status => _status;

  /// The (trimmed) query the current state belongs to.
  String get query => _query;

  /// Results of the latest completed search (kept visible while a newer
  /// query loads).
  List<ProductModel> get results => _results;

  /// True while the customer is searching (any non-empty query).
  bool get isActive => _status != ProductSearchStatus.idle;

  /// Call on every text change. Empty/whitespace returns to the catalogue.
  void onQueryChanged(String text) {
    final query = text.trim();
    _timer?.cancel();
    if (query.isEmpty) {
      clear();
      return;
    }
    if (query == _query && _status != ProductSearchStatus.error) {
      return; // e.g. only trailing spaces changed
    }
    _query = query;
    _generation++; // any in-flight response is now stale
    _setStatus(ProductSearchStatus.loading);
    _timer = Timer(debounce, () => _run(query));
  }

  /// Search right away (keyboard "search" action), skipping the debounce.
  void submit(String text) {
    final query = text.trim();
    _timer?.cancel();
    if (query.isEmpty) {
      clear();
      return;
    }
    _query = query;
    _run(query);
  }

  /// Re-run the current query after an error.
  void retry() {
    if (_query.isNotEmpty) submit(_query);
  }

  /// Back to the normal catalogue.
  void clear() {
    _timer?.cancel();
    _generation++;
    _query = '';
    _results = const [];
    _setStatus(ProductSearchStatus.idle);
  }

  Future<void> _run(String query) async {
    final generation = ++_generation;
    _setStatus(ProductSearchStatus.loading);
    try {
      final products = await _search(query);
      if (_disposed || generation != _generation) return; // stale
      _results = products;
      _setStatus(products.isEmpty ? ProductSearchStatus.empty : ProductSearchStatus.success);
    } catch (e) {
      if (_disposed || generation != _generation) return; // stale
      debugPrint('Product search failed: $e');
      _results = const [];
      _setStatus(ProductSearchStatus.error);
    }
  }

  void _setStatus(ProductSearchStatus status) {
    if (_disposed) return;
    _status = status;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
