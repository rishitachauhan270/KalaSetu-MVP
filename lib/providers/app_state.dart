import 'package:flutter/material.dart';

import '../l10n/artisan_language.dart';
import '../models/user_model.dart';
import '../models/product_model.dart';
import '../models/order_model.dart';
import '../models/cart_item_model.dart';
import '../services/api_service.dart';
import '../services/artisan_language_store.dart';
import '../services/voice_onboarding_store.dart';

class AppState extends ChangeNotifier {
  // ============================================================
  // AUTHENTICATION & ROLE
  // ============================================================

  // IMPORTANT:
  // No role is assumed before login.
  //
  // The backend is the source of truth for the user's role.
  UserRoleType? _currentRole;

  UserModel? _currentUser;
  bool _isLoggedIn = false;

  // ============================================================
  // VOICE ASSISTANT
  // ============================================================

  bool _isVoiceAssistantActive = false;

  // ============================================================
  // PRODUCTS
  // ============================================================

  List<ProductModel> _products = [];

  bool _isLoadingProducts = false;
  String? _productsError;

  String _selectedCategory = 'All';
  String _searchQuery = '';

  // ============================================================
  // ORDERS
  // ============================================================

  List<OrderModel> _orders = [];

  bool _isLoadingOrders = false;
  String? _ordersError;

  // ============================================================
  // AUTHENTICATION ERROR
  // ============================================================

  String? _authError;

  // ============================================================
  // CART
  // ============================================================

  final List<CartItemModel> _cart = [];

  // ============================================================
  // GEOTAG (UI DEMO ONLY)
  // ============================================================
  // The location an artisan added on Create with AI ("📍 Add my location"),
  // per published product id. In memory only for this app run — never sent
  // to the backend or stored, no GPS. Kept across logout so the customer
  // side of the demo (same device) can show it.

  static const String demoArtisanLocation = 'Jaipur, Rajasthan';

  final Map<int, String> _demoCraftedIn = {};

  /// The demo location for [productId], or null when none was added.
  String? demoCraftedIn(int productId) => _demoCraftedIn[productId];

  void setDemoCraftedIn(int productId, String location) {
    _demoCraftedIn[productId] = location;
    notifyListeners();
  }

  // ============================================================
  // LIKES & WISHLIST
  // ============================================================

  final Set<int> _likedProductIds = {101};

  // ============================================================
  // ARTISAN UI LANGUAGE
  // ============================================================

  // Language chosen at first launch, for the artisan (workshop) UI and the
  // pre-login auth screen — never the customer marketplace, and never
  // MaterialApp's locale. English until explicitly changed; a device
  // preference kept across logouts and restarts.
  final ArtisanLanguageStore _languageStore;

  ArtisanLanguage _artisanLanguage;

  // ============================================================
  // FIRST-LAUNCH VOICE ONBOARDING
  // ============================================================

  // Whether the Hindi voice onboarding is done in THIS run of the app (a
  // separate fact from the language). It starts false on every launch, so
  // the voice screen always opens first; logout keeps it (no voice screen
  // again until the next launch). Completion is also saved on the device,
  // but only as diagnostic information — it never skips the voice screen.
  final VoiceOnboardingStore _onboardingStore;

  bool _voiceOnboardingCompleted;

  // ============================================================
  // GETTERS
  // ============================================================

  /// The role returned by the backend.
  ///
  /// This is null before a user logs in.
  UserRoleType? get currentRole => _currentRole;

  UserModel? get currentUser => _currentUser;

  bool get isLoggedIn => _isLoggedIn;

  /// True only when the backend-authenticated user is an artisan.
  bool get isArtisan => _currentRole == UserRoleType.artisan;

  /// True only when the backend-authenticated user is a customer.
  bool get isCustomer => _currentRole == UserRoleType.customer;

  bool get isVoiceAssistantActive => _isVoiceAssistantActive;

  List<ProductModel> get allProducts => _products;

  bool get isLoadingProducts => _isLoadingProducts;

  String? get productsError => _productsError;

  List<OrderModel> get orders => _orders;

  bool get isLoadingOrders => _isLoadingOrders;

  String? get ordersError => _ordersError;

  String? get authError => _authError;

  String get selectedCategory => _selectedCategory;

  String get searchQuery => _searchQuery;

  List<CartItemModel> get cart => _cart;

  int get cartItemCount =>
      _cart.fold(0, (sum, item) => sum + item.quantity);

  double get cartSubtotal =>
      _cart.fold(0.0, (sum, item) => sum + item.totalPrice);

  double get cartTotal => cartSubtotal;

  ArtisanLanguage get artisanLanguage => _artisanLanguage;

  bool get voiceOnboardingCompleted => _voiceOnboardingCompleted;

  // ============================================================
  // INITIALIZATION
  // ============================================================

  /// [initialArtisanLanguage] is the already-saved language (main() reads
  /// it before the first frame). [initialVoiceOnboardingCompleted] is for
  /// tests (a session whose voice step is already done); main() never sets
  /// it. The stores are for tests; they default to shared preferences.
  AppState({
    ArtisanLanguage initialArtisanLanguage = ArtisanLanguage.fallback,
    bool initialVoiceOnboardingCompleted = false,
    ArtisanLanguageStore? languageStore,
    VoiceOnboardingStore? onboardingStore,
  })  : _artisanLanguage = initialArtisanLanguage,
        _voiceOnboardingCompleted = initialVoiceOnboardingCompleted,
        _languageStore =
            languageStore ?? const SharedPreferencesArtisanLanguageStore(),
        _onboardingStore =
            onboardingStore ?? const SharedPreferencesVoiceOnboardingStore() {
    _initApp();
  }

  Future<void> _initApp() async {
    // IMPORTANT:
    // Do NOT create a default artisan/customer user.
    // Do NOT load mock products/orders.
    //
    // The backend is the source of truth.

    await refreshAll();
  }

  // ============================================================
  // BACKEND REFRESH
  // ============================================================

  Future<void> refreshAll() async {
    await Future.wait([
      fetchProductsFromBackend(),
      fetchOrdersFromBackend(),
    ]);
  }

  // ============================================================
  // VOICE ASSISTANT
  // ============================================================

  void setVoiceAssistantActive(bool active) {
    if (_isVoiceAssistantActive != active) {
      _isVoiceAssistantActive = active;
      notifyListeners();
    }
  }

  void toggleVoiceAssistant() {
    _isVoiceAssistantActive = !_isVoiceAssistantActive;
    notifyListeners();
  }

  // ============================================================
  // AUTHENTICATION
  // ============================================================

  /// Logs the user in using phone + OTP + selected role.
  ///
  /// The selected role is sent to the backend as either:
  /// "artisan" or "customer".
  Future<bool> loginWithOtp(
    String phone,
    String otp,
    UserRoleType role,
  ) async {
    _authError = null;

    notifyListeners();

    try {
      // Send the selected role to the backend.
      final user = await ApiService.loginWithOtp(
        phone: phone,
        otp: otp,
        role: role == UserRoleType.artisan
            ? 'artisan'
            : 'customer',
      );

      // ========================================================
      // BACKEND IS THE SOURCE OF TRUTH
      // ========================================================

      _currentUser = user;

      // UserModel.fromJson() has already converted:
      //
      // "artisan"  -> UserRoleType.artisan
      // "customer" -> UserRoleType.customer
      //
      // Therefore we simply use the role returned by the backend.
      _currentRole = user.role;

      _isLoggedIn = true;

      _authError = null;

      notifyListeners();

      // Now that we have the authenticated user, refresh
      // backend data.
      await refreshAll();

      return true;
    } catch (e) {
      // Login failed.
      //
      // Do not leave a previous role/user active.
      _isLoggedIn = false;
      _currentUser = null;
      _currentRole = null;

      _authError = e.toString();

      notifyListeners();

      return false;
    }
  }

  // ============================================================
  // LOGOUT
  // ============================================================

  void logout() {
    _isLoggedIn = false;

    _currentUser = null;

    // IMPORTANT:
    // Do not fall back to artisan/customer after logout.
    _currentRole = null;

    ApiService.authToken = null;

    // Clear backend-derived data as well.
    _products = [];
    _orders = [];

    _productsError = null;
    _ordersError = null;
    _authError = null;

    // The language is a device preference, not session data: it is
    // deliberately kept, so the next login is in Hindi. The voice step stays
    // done for this run (logout returns to the auth screen, not the mic).

    notifyListeners();
  }

  // ============================================================
  // PRODUCTS
  // ============================================================

  /// Re-reads ONE product from the backend and replaces the in-memory copy
  /// (e.g. after its B2B listing was attached, which happens after the
  /// product itself was created and stored here). Keeps the existing copy
  /// on any failure — never empties or reloads the whole list.
  Future<void> refreshProduct(int productId) async {
    final fresh = await ApiService.fetchProductById(productId);
    if (fresh == null) return;
    final index = _products.indexWhere((p) => p.id == productId);
    if (index < 0) return;
    _products[index] = fresh;
    notifyListeners();
  }

  Future<void> fetchProductsFromBackend() async {
    _isLoadingProducts = true;
    _productsError = null;

    notifyListeners();

    try {
      final backendProducts = await ApiService.fetchProducts();

      // An empty list from the backend is valid.
      _products = backendProducts;
    } catch (e) {
      // IMPORTANT:
      // Never fall back to MockDataService.
      //
      // If the backend fails, the UI should show an error state.
      _products = [];

      _productsError = e.toString();
    } finally {
      _isLoadingProducts = false;

      notifyListeners();
    }
  }

  // ============================================================
  // ORDERS
  // ============================================================

  Future<void> fetchOrdersFromBackend() async {
    _isLoadingOrders = true;
    _ordersError = null;

    notifyListeners();

    try {
      final backendOrders = await ApiService.fetchOrders();

      // An empty list from the backend is valid.
      _orders = backendOrders;
    } catch (e) {
      // IMPORTANT:
      // Never use mock orders.
      _orders = [];

      _ordersError = e.toString();
    } finally {
      _isLoadingOrders = false;

      notifyListeners();
    }
  }

  // ============================================================
  // CATEGORY & SEARCH
  // ============================================================

  void selectCategory(String category) {
    _selectedCategory = category;

    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;

    notifyListeners();
  }

  /// The category chips' rule; also applied to backend search results.
  bool matchesSelectedCategory(ProductModel p) =>
      _selectedCategory == 'All' ||
      p.category.toLowerCase() == _selectedCategory.toLowerCase();

  List<ProductModel> get filteredProducts {
    return _products.where((p) {
      final matchesCategory = matchesSelectedCategory(p);

      final matchesSearch =
          _searchQuery.isEmpty ||
          p.name
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          p.description
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          p.tags.any(
            (t) => t
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()),
          );

      return matchesCategory && matchesSearch;
    }).toList();
  }

  // ============================================================
  // WISHLIST
  // ============================================================

  bool isLiked(int productId) {
    return _likedProductIds.contains(productId);
  }

  void toggleLike(int productId) {
    if (_likedProductIds.contains(productId)) {
      _likedProductIds.remove(productId);
    } else {
      _likedProductIds.add(productId);
    }

    notifyListeners();
  }

  // ============================================================
  // CART
  // ============================================================

  void addToCart(
    ProductModel product, {
    int quantity = 1,
  }) {
    final index =
        _cart.indexWhere((item) => item.product.id == product.id);

    if (index >= 0) {
      _cart[index].quantity += quantity;
    } else {
      _cart.add(
        CartItemModel(
          product: product,
          quantity: quantity,
        ),
      );
    }

    notifyListeners();
  }

  void updateCartQuantity(
    int productId,
    int delta,
  ) {
    final index =
        _cart.indexWhere((item) => item.product.id == productId);

    if (index >= 0) {
      final newQty = _cart[index].quantity + delta;

      if (newQty <= 0) {
        _cart.removeAt(index);
      } else {
        _cart[index].quantity = newQty;
      }

      notifyListeners();
    }
  }

  void removeFromCart(int productId) {
    _cart.removeWhere(
      (item) => item.product.id == productId,
    );

    notifyListeners();
  }

  void clearCart() {
    _cart.clear();

    notifyListeners();
  }

  // ============================================================
  // ORDERS / CHECKOUT
  // ============================================================

  Future<void> checkoutCurrentCart({
    required String paymentMethod,
    required String deliveryAddress,
  }) async {
    for (final item in _cart) {
      final newOrder = await ApiService.createOrder(
        userId: _currentUser?.id ?? 2,
        productId: item.product.id,
        quantity: item.quantity,
        totalPrice: item.totalPrice,
        productName: item.product.name,
        artisanName: item.product.sellerName,
      );

      _orders.insert(0, newOrder);
    }

    clearCart();

    notifyListeners();
  }

  // ============================================================
  // ARTISAN PRODUCT UPLOAD
  // ============================================================

  /// Creates the product (throws on failure) and returns it as stored —
  /// its `id` is the real backend product id (used e.g. to attach an
  /// optional B2B listing afterwards).
  Future<ProductModel> publishProduct(
    ProductModel newProduct, {
    // Internal search-only facts (origin, features) — stored privately.
    Map<String, dynamic>? searchMetadata,
  }) async {
    final created = await ApiService.createProduct(
      newProduct,
      searchMetadata: searchMetadata,
    );

    // Product creation itself never sends an image (see
    // ApiService.createProduct()) — created.imageUrl is only a local
    // copy of what was already generated (e.g. Stage 2B's marketplace
    // image). Persist that exact, already-generated image to the real
    // product record now, via the existing product-media endpoint, so a
    // fresh fetch (this session or any other) returns the real image
    // instead of the category-based default. Never regenerates the image.
    var productToStore = created;
    if (newProduct.imageUrl.isNotEmpty) {
      final persistedUrl = await ApiService.uploadExistingImageToProduct(
        productId: created.id,
        imageUrl: newProduct.imageUrl,
      );
      // On failure, `persistedUrl` is null — do NOT claim persistence;
      // fall back to the same local-only display behavior as before, so
      // publishing itself is never broken by a failed media upload.
      productToStore = created.copyWith(
        imageUrl: persistedUrl ?? newProduct.imageUrl,
      );
    }

    _products.insert(0, productToStore);

    notifyListeners();

    return productToStore;
  }

  // ============================================================
  // ARTISAN UI LANGUAGE
  // ============================================================

  /// Re-reads the saved artisan UI language. Never throws: anything missing
  /// or invalid is English.
  Future<void> loadArtisanLanguage() async {
    ArtisanLanguage saved;
    try {
      saved = await _languageStore.load();
    } catch (e) {
      debugPrint('[AppState] could not load the artisan language: $e');
      saved = ArtisanLanguage.fallback;
    }

    if (saved != _artisanLanguage) {
      _artisanLanguage = saved;
      notifyListeners();
    }
  }

  /// Sets the artisan UI language and saves it on this device. The change
  /// applies immediately even if saving fails (it is then lost on restart).
  Future<void> setArtisanLanguage(ArtisanLanguage language) async {
    if (language != _artisanLanguage) {
      _artisanLanguage = language;
      notifyListeners();
    }

    try {
      await _languageStore.save(language);
    } catch (e) {
      debugPrint('[AppState] could not save the artisan language: $e');
    }
  }

  // ============================================================
  // FIRST-LAUNCH VOICE ONBOARDING
  // ============================================================

  /// Finishes this launch's voice onboarding: Hindi becomes the language
  /// (set first, so the next screen is already Hindi) and the session moves
  /// on to authentication; completion is also recorded on the device (for
  /// diagnostics only). Applies immediately even if saving fails. Never
  /// throws.
  Future<void> completeVoiceOnboarding() async {
    await setArtisanLanguage(ArtisanLanguage.hi);

    if (!_voiceOnboardingCompleted) {
      _voiceOnboardingCompleted = true;
      notifyListeners();
    }

    try {
      await _onboardingStore.saveCompleted();
    } catch (e) {
      debugPrint('[AppState] could not save voice onboarding completion: $e');
    }
  }
}