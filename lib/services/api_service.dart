import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb, debugPrint;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;

import '../models/b2b_listing_model.dart';
import '../models/b2b_voice_turn_model.dart';
import '../models/kalasathi_turn_model.dart';
import '../models/product_model.dart';
import '../models/search_metadata.dart';
import '../models/order_model.dart';
import '../models/user_model.dart';

class ApiService {
  /// Set at build time with `--dart-define=USE_ADB_REVERSE=true` when
  /// running on a physical Android device with `adb reverse tcp:8000
  /// tcp:8000` active, so the app talks to 127.0.0.1 instead of the
  /// emulator-only 10.0.2.2 alias. Defaults to false, which preserves the
  /// existing emulator behavior untouched.
  static const bool _useAdbReverse =
      bool.fromEnvironment('USE_ADB_REVERSE', defaultValue: false);

  /// Base origin for the KalaSetu FastAPI backend.
  ///
  /// The Android emulator cannot reach the host machine via 127.0.0.1 — that
  /// address resolves to the emulator device itself, not the host running
  /// the dev server. Android's special alias for the host loopback is
  /// 10.0.2.2. Every other platform (iOS simulator, desktop, web) keeps
  /// using 127.0.0.1 as before.
  ///
  /// A physical Android device has no such alias: with `adb reverse
  /// tcp:8000 tcp:8000`, the device's own 127.0.0.1:8000 is what forwards
  /// to the host, so it needs 127.0.0.1 instead of 10.0.2.2.
  static String get serverOrigin {
    if (!kIsWeb && Platform.isAndroid) {
      if (_useAdbReverse) {
        return 'http://127.0.0.1:8000';
      }
      return 'http://10.0.2.2:8000';
    }
    return 'http://127.0.0.1:8000';
  }

  static String get baseUrl => '$serverOrigin/api';

  static String? authToken;

  // ============================================================
  // HELPERS
  // ============================================================

  /// Converts relative media URLs such as /uploads/image.jpg
  /// into absolute backend URLs.
  static String resolveImageUrl(String? url) {
    if (url == null || url.isEmpty) {
      return 'https://images.unsplash.com/photo-1610701596007-11502861dcfa?w=800&q=80';
    }

    if (url.startsWith('http://') || url.startsWith('https://')) {
      return url;
    }

    if (url.startsWith('/')) {
      return '$serverOrigin$url';
    }

    return '$serverOrigin/$url';
  }

  /// Checks whether the backend is reachable.
  static Future<bool> checkBackendHealth() async {
    try {
      final response = await http
          .get(Uri.parse('$baseUrl/health'))
          .timeout(const Duration(milliseconds: 2500));

      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  // ============================================================
  // 1. AUTHENTICATION & SMS OTP
  // ============================================================

  /// Requests an OTP from the backend.
  ///
  /// There is NO offline/mock OTP fallback.
  static Future<Map<String, dynamic>> requestOtp(String phone) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/auth/request-otp'),
            headers: {
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'phone': phone,
            }),
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      throw Exception(
        'Backend OTP request failed: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to connect to backend: $e',
      );
    }
  }

  /// Logs in using phone number and OTP.
  ///
  /// IMPORTANT:
  /// The backend is the source of truth for the user's role.
  ///
  /// Flutter does NOT send a role here.
  ///
  /// Backend response should contain something like:
  ///
  /// {
  ///   "access_token": "...",
  ///   "user": {
  ///     "id": 1,
  ///     "name": "Asha Devi",
  ///     "phone": "...",
  ///     "role": "artisan"
  ///   }
  /// }
  ///
  /// UserModel.fromJson() converts the backend role into
  /// UserRoleType.artisan or UserRoleType.customer.
  ///
  /// There is NO mock-user fallback.
  static Future<UserModel> loginWithOtp({
    required String phone,
    required String otp,
    required String role,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/auth/login'),
            headers: {
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'phone': phone,
              'otp': otp,
              'role': role,
            }),
          )
          .timeout(const Duration(milliseconds: 3500));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        final token = data['access_token'];

        if (token != null) {
          authToken = token.toString();
        }

        if (data['user'] != null) {
          return UserModel.fromJson(
            Map<String, dynamic>.from(data['user']),
          );
        }

        throw Exception(
          'Backend returned no user.',
        );
      }

      throw Exception(
        'Login failed: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to login: $e',
      );
    }
  }

  // ============================================================
  // 2. PRODUCT CATALOG
  // ============================================================

  /// Fetches all craft products from the backend database.
  ///
  /// Backend failure throws an exception.
  /// It does NOT return mock products.
  /// One product as customers see it (`GET /api/products/{id}`, including
  /// its public `b2b` listing), or null on any failure.
  static Future<ProductModel?> fetchProductById(int id) async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/products/$id'),
            headers: {
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(milliseconds: 3000));
      if (response.statusCode != 200) return null;
      final product = ProductModel.fromJson(
        Map<String, dynamic>.from(jsonDecode(response.body)),
      );
      return product.copyWith(imageUrl: resolveImageUrl(product.imageUrl));
    } catch (e) {
      debugPrint('[ApiService] fetchProductById($id) failed: $e');
      return null;
    }
  }

  static Future<List<ProductModel>> fetchProducts() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/products/'),
            headers: {
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);

        return list.map((json) {
          final product = ProductModel.fromJson(
            Map<String, dynamic>.from(json),
          );

          return product.copyWith(
            imageUrl: resolveImageUrl(product.imageUrl),
          );
        }).toList();
      }

      throw Exception(
        'Failed to fetch products: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to fetch products: $e',
      );
    }
  }

  /// Longest query the search endpoint accepts (longer -> HTTP 422).
  static const int maxSearchQueryLength = 200;

  /// Customer search: `GET /api/products/search?q=<query>`.
  ///
  /// The query is sent exactly as typed (Hindi, "under ₹500", ...) — price
  /// parsing and meaning are the backend's job. Returns the same products
  /// as [fetchProducts], ranked by the backend. Throws on failure.
  /// [client] is for tests.
  static Future<List<ProductModel>> searchProducts(
    String query, {
    http.Client? client,
  }) async {
    final uri = Uri.parse('$baseUrl/products/search')
        .replace(queryParameters: {'q': query});
    final headers = {
      if (authToken != null) 'Authorization': 'Bearer $authToken',
    };
    try {
      // A semantic search waits on a Gemini query embedding (the backend
      // gives up after 8 s and falls back to keyword search).
      final response = await (client?.get(uri, headers: headers) ??
              http.get(uri, headers: headers))
          .timeout(const Duration(milliseconds: 12000));

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(utf8.decode(response.bodyBytes));

        return list.map((json) {
          final product = ProductModel.fromJson(
            Map<String, dynamic>.from(json),
          );

          return product.copyWith(
            imageUrl: resolveImageUrl(product.imageUrl),
          );
        }).toList();
      }

      throw Exception(
        'Search failed: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to search products: $e',
      );
    }
  }

  /// The `POST /api/products/` request body for [product]. `material` is
  /// the English material to store (null = not stated, never defaulted).
  /// `tags` are the hashtags/SEO keywords; [searchMetadata] (origin,
  /// features) is stored privately for search and never shown to customers.
  static Map<String, dynamic> productCreateBody(
    ProductModel product, {
    Map<String, dynamic>? searchMetadata,
  }) =>
      {
        'name': product.name,
        'description': product.description,
        'price': product.price,
        'category': product.category,
        'stock': product.stock,
        'state': product.state,
        'material': product.material,
        'tags': SearchMetadata.normalizeList(product.tags),
        'search_metadata': searchMetadata,
      };

  /// Creates and publishes a new product.
  ///
  /// Backend failure throws an exception.
  /// It does NOT pretend that the product was created.
  static Future<ProductModel> createProduct(
    ProductModel product, {
    Map<String, dynamic>? searchMetadata,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/products/'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode(productCreateBody(product, searchMetadata: searchMetadata)),
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200 ||
          response.statusCode == 201) {
        final data = jsonDecode(response.body);

        final created = ProductModel.fromJson(
          Map<String, dynamic>.from(data),
        );

        return created.copyWith(
          imageUrl: product.imageUrl,
        );
      }

      throw Exception(
        'Failed to create product: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to create product: $e',
      );
    }
  }

  /// Persists an already-generated image (e.g. the Stage 2B marketplace
  /// image referenced by a product's `imageUrl` right after publishing) to
  /// a newly created product, using the existing product-media upload
  /// endpoint (`POST /products/{id}/media`) — the same one that creates a
  /// real `ProductMedia` row, so `Product.image_url` resolves to it on any
  /// fresh fetch. Never regenerates or reprocesses the image: it re-reads
  /// the exact existing bytes from `imageUrl` and re-uploads them as-is.
  ///
  /// Returns the new product-media URL on success, or null on any failure
  /// (network, auth, backend error) — callers must not treat a null
  /// result as "persisted".
  static Future<String?> uploadExistingImageToProduct({
    required int productId,
    required String imageUrl,
  }) async {
    try {
      final resolvedUrl = resolveImageUrl(imageUrl);

      final imageResponse = await http
          .get(Uri.parse(resolvedUrl))
          .timeout(const Duration(milliseconds: 15000));

      if (imageResponse.statusCode != 200) {
        return null;
      }

      final uri = Uri.parse('$baseUrl/products/$productId/media');
      final request = http.MultipartRequest('POST', uri);

      request.files.add(
        http.MultipartFile.fromBytes(
          'files',
          imageResponse.bodyBytes,
          filename: 'product_photo.jpg',
          contentType: MediaType('image', 'jpeg'),
        ),
      );

      if (authToken != null) {
        request.headers['Authorization'] = 'Bearer $authToken';
      }

      final streamedResponse = await request.send().timeout(
            const Duration(milliseconds: 30000),
          );

      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        final files = data['files'];
        if (files is List && files.isNotEmpty) {
          return files.first['url']?.toString();
        }
      }

      debugPrint(
        '[ApiService] uploadExistingImageToProduct failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] uploadExistingImageToProduct failed: $e');
      return null;
    }
  }

  // ============================================================
  // 3. MEDIA & CAMERA UPLOAD
  // ============================================================

  /// Uploads a camera-captured image/file to the backend.
  ///
  /// If bytes are supplied, those bytes are uploaded.
  ///
  /// If no bytes are supplied, a tiny placeholder JPEG payload is
  /// used because this method historically supported simulated
  /// uploads. This does NOT pretend the backend upload succeeded:
  /// the backend must still return HTTP 200.
  static Future<String?> uploadSimulatedImage({
    required String filename,
    List<int>? bytes,
  }) async {
    try {
      final uri = Uri.parse('$baseUrl/media/upload');

      final request = http.MultipartRequest(
        'POST',
        uri,
      );

      final imageBytes = bytes ??
          [
            255,
            216,
            255,
            224,
            0,
            16,
            74,
            70,
            73,
            70,
          ];

      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          imageBytes,
          filename: filename,
        ),
      );

      if (authToken != null) {
        request.headers['Authorization'] =
            'Bearer $authToken';
      }

      final streamedResponse = await request.send().timeout(
            const Duration(milliseconds: 4000),
          );

      final response =
          await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['url'];
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  // ============================================================
  // 4. AI & VISION SERVICES
  // ============================================================

  /// Runs Google Cloud Vision + Gemini listing generation.
  static Future<Map<String, dynamic>?> digitizeProductWithAi({
    String? imageUrl,
    String? voiceTranscript,
    String? categoryHint,
    String? artisanName,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/digitize-product'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'image_url': imageUrl,
              'voice_transcript': voiceTranscript,
              'category_hint': categoryHint,
              'artisan_name': artisanName,
            }),
          )
          .timeout(const Duration(milliseconds: 5000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  /// Expands basic artisan-provided product/material notes — typed and/or
  /// spoken (multilingual voice, already transcribed) and/or an attached
  /// enhanced product photo — into a complete structured catalogue listing:
  /// product name, description, materials, craft type, features, SEO
  /// keywords, English + Hindi descriptions, and a Dynamic Pricing
  /// Assistant suggested price. May also return `needs_more_info` +
  /// `follow_up_question` when essential pricing info (cost) is missing.
  ///
  /// Returns the decoded JSON map on success, or null on failure.
  static Future<Map<String, dynamic>?> generateProductCatalog({
    required String category,
    required String basicInfo,
    String? craftType,
    double? estimatedCost,
    String? artisanName,
    String? voiceTranscript,
    String? voiceLanguage,
    String? enhancedImageFilename,
    bool voiceOnly = false,
    // Which pricing field the artisan's most recent voice answer is
    // expected to be answering ("raw_material_cost" / "labour_time_hours" /
    // "other_cost"), as returned by the PREVIOUS call's `expecting_field`.
    // Lets the backend disambiguate a bare "पचास रुपये" as the answer to
    // the question it just asked, instead of re-guessing from scratch
    // whether it's a new standalone selling-price statement.
    String? expectingField,
    // Cost facts already established earlier in this same voice pricing
    // conversation — echoed straight back from a previous response's
    // raw_material_cost/labour_time_hours/other_cost. Once known, the
    // backend carries these forward in Python rather than re-deriving them
    // from the whole transcript again (observed to be unreliable turn to
    // turn), so the Q&A can never skip a still-missing question.
    double? knownMaterialCost,
    double? knownLabourTimeHours,
    double? knownOtherCost,
    // The most recent AI market estimate (a previous groq_ai response's
    // market_price_min/max): used by the backend only if the AI is
    // unavailable on this turn, so the final price still has a market range.
    double? knownMarketPriceMin,
    double? knownMarketPriceMax,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/generate-catalog'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'category': category,
              'basic_info': basicInfo,
              'craft_type': craftType,
              'estimated_cost': estimatedCost,
              'artisan_name': artisanName,
              'voice_transcript': voiceTranscript,
              'voice_language': voiceLanguage,
              'enhanced_image_filename': enhancedImageFilename,
              'voice_only': voiceOnly,
              'expecting_field': expectingField,
              'known_material_cost': knownMaterialCost,
              'known_labour_time_hours': knownLabourTimeHours,
              'known_other_cost': knownOtherCost,
              'known_market_price_min': knownMarketPriceMin,
              'known_market_price_max': knownMarketPriceMax,
            }),
          )
          .timeout(const Duration(milliseconds: 30000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      debugPrint(
        '[ApiService] generateProductCatalog failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] generateProductCatalog failed: $e');
      return null;
    }
  }

  // ============================================================
  // 4B-2. B2B / BULK-SELLING VOICE SETUP TURN
  // ============================================================

  /// Sends ONE B2B voice answer to the backend's stateless, deterministic
  /// B2B state machine (`POST /api/ai/b2b-voice-turn`). [answer] is only
  /// this turn's transcript — never the catalogue/pricing transcript — and
  /// null asks for the current question without answering it. The known
  /// values are the ones the previous response returned.
  ///
  /// [retailPrice] / [unitCost] are only for the bulk-price PREVIEW (the
  /// product isn't published yet); nothing is saved by this call.
  ///
  /// Never throws: a rejected answer is still a successful outcome (see
  /// [B2BVoiceTurnResult.answerRejected]); a failed request is reported as
  /// a [B2BVoiceTurnFailure].
  static Future<B2BVoiceTurnOutcome> b2bVoiceTurn({
    String? answer,
    String? expectingField,
    int? knownAvailableQty,
    int? knownProductionDays,
    int? knownMinOrderQty,
    double? retailPrice,
    double? unitCost,
  }) async {
    // The backend accepts at most 2 decimal places; a raw Dart double (e.g.
    // 0.1 + 0.2) can have more, so money is always sent as a fixed string.
    String? money(double? value) =>
        (value == null || value < 0) ? null : value.toStringAsFixed(2);

    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/b2b-voice-turn'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'answer': answer,
              'expecting_field': expectingField,
              'known_available_qty': knownAvailableQty,
              'known_production_days': knownProductionDays,
              'known_min_order_qty': knownMinOrderQty,
              'retail_price': money(retailPrice),
              'unit_cost': money(unitCost),
            }),
          )
          .timeout(const Duration(milliseconds: 15000));

      if (response.statusCode == 200) {
        return B2BVoiceTurnOutcome.success(
          B2BVoiceTurnResult.fromJson(
            Map<String, dynamic>.from(jsonDecode(response.body)),
          ),
        );
      }

      debugPrint(
        '[ApiService] b2bVoiceTurn failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );

      switch (response.statusCode) {
        case 401:
          return const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.unauthorized);
        case 403:
          return const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.forbidden);
        case 404:
          return const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.notFound);
        default:
          return const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.server);
      }
    } catch (e) {
      debugPrint('[ApiService] b2bVoiceTurn failed: $e');
      return const B2BVoiceTurnOutcome.failed(B2BVoiceTurnFailure.network);
    }
  }

  // ============================================================
  // 4B-3. B2B LISTING (owner-only CRUD)
  // ============================================================

  static B2BListingApiStatus _b2bFailureStatus(int statusCode) {
    switch (statusCode) {
      case 400:
      case 422:
        return B2BListingApiStatus.invalid;
      case 401:
        return B2BListingApiStatus.unauthorized;
      case 403:
        return B2BListingApiStatus.forbidden;
      case 404:
        return B2BListingApiStatus.notFound;
      case 409:
        return B2BListingApiStatus.alreadyExists;
      default:
        return B2BListingApiStatus.server;
    }
  }

  /// Creates the B2B listing for an ALREADY-CREATED product
  /// (`POST /api/products/{productId}/b2b`). Only ever touches the B2B
  /// listing — never creates or changes the product itself, so it is safe
  /// to retry for the same [productId]. The server validates everything
  /// against the product's real Product.price. Never throws.
  static Future<B2BListingApiResponse> createB2bListing({
    required int productId,
    required B2BListingDraft draft,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/products/$productId/b2b'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode(draft.toJson()),
          )
          .timeout(const Duration(milliseconds: 10000));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return B2BListingApiResponse(
          B2BListingApiStatus.created,
          listing: B2BListing.fromJson(
            Map<String, dynamic>.from(jsonDecode(response.body)),
          ),
        );
      }

      debugPrint(
        '[ApiService] createB2bListing failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );

      final errors = <String>[];
      try {
        final detail = jsonDecode(response.body)['detail'];
        if (detail is Map && detail['errors'] is List) {
          for (final e in detail['errors'] as List) {
            if (e is Map && e['error'] != null) errors.add(e['error'].toString());
          }
        }
      } catch (_) {
        // Non-JSON error body — the status code alone is enough.
      }

      return B2BListingApiResponse(
        _b2bFailureStatus(response.statusCode),
        errors: errors,
      );
    } catch (e) {
      debugPrint('[ApiService] createB2bListing failed: $e');
      return const B2BListingApiResponse(B2BListingApiStatus.network);
    }
  }

  /// Reads the owner's B2B listing for [productId]
  /// (`GET /api/products/{productId}/b2b`), or null if it can't be read.
  static Future<B2BListing?> fetchB2bListing(int productId) async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/products/$productId/b2b'),
            headers: {
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(milliseconds: 10000));

      if (response.statusCode == 200) {
        return B2BListing.fromJson(
          Map<String, dynamic>.from(jsonDecode(response.body)),
        );
      }
      debugPrint(
        '[ApiService] fetchB2bListing failed: HTTP ${response.statusCode}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] fetchB2bListing failed: $e');
      return null;
    }
  }

  // ============================================================
  // 4C. BHASHINI MULTILINGUAL SPEECH-TO-TEXT
  // ============================================================

  /// Sends recorded microphone audio (base64-encoded WAV) to the backend's
  /// existing Bhashini ASR endpoint for multilingual speech-to-text.
  ///
  /// When [language] is omitted (the default), the backend first runs real
  /// BHASHINI audio language detection and uses that detected language for
  /// ASR — the artisan is never required to pre-select a language. Passing
  /// [language] explicitly skips detection and forces that language.
  ///
  /// Returns the response map (with `transcript` and, when auto-detected,
  /// `detected_language`) on success, or null on failure.
  static Future<Map<String, dynamic>?> bhashiniSpeechToText({
    required String audioBase64,
    String? language,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/bhashini/asr'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'audio_base64': audioBase64,
              'language': language,
            }),
          )
          .timeout(const Duration(milliseconds: 20000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      debugPrint(
        '[ApiService] bhashiniSpeechToText failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] bhashiniSpeechToText failed: $e');
      return null;
    }
  }

  /// Translates text via the existing BHASHINI translation endpoint (real
  /// NMT, no fake/canned fallback on the backend). Used specifically to
  /// translate the AI-generated Hindi product title to English at publish
  /// time, while the artisan-facing Hindi catalogue itself is untouched.
  ///
  /// Returns the translated text on success, or null on ANY failure
  /// (network, credentials, empty result) — callers must fall back to the
  /// original text rather than blocking publishing on a translation error.
  static Future<String?> bhashiniTranslate({
    required String text,
    String sourceLanguage = 'hi',
    String targetLanguage = 'en',
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/bhashini/translate'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'text': text,
              'source_language': sourceLanguage,
              'target_language': targetLanguage,
            }),
          )
          .timeout(const Duration(milliseconds: 8000));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == 'success') {
          final translated = data['translated_text']?.toString().trim();
          if (translated != null && translated.isNotEmpty) {
            return translated;
          }
        }
      }

      debugPrint(
        '[ApiService] bhashiniTranslate did not return a translation: '
        'HTTP ${response.statusCode} ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] bhashiniTranslate failed: $e');
      return null;
    }
  }

  /// Asks the KalaSathi chatbot.
  static Future<String> askKalaSathi(String query) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/ai/chat'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'query': query,
            }),
          )
          .timeout(const Duration(milliseconds: 4000));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        return data['reply'] ?? '';
      }

      return '';
    } catch (_) {
      return '';
    }
  }

  /// How many recent KalaSathi messages are sent back each turn (the backend
  /// enforces the same window).
  static const int kalaSathiHistoryMessages = 6;

  /// One stateless KalaSathi voice-assistant turn:
  /// `POST /api/ai/kalasathi/turn` with the artisan's Hindi [messageHi] and
  /// the most recent [history] (owned by the caller, never stored).
  ///
  /// Never throws and never invents an answer: anything other than a
  /// complete successful reply is a [KalaSathiTurnOutcome.failed] with an
  /// honest message. [client] is for tests.
  static Future<KalaSathiTurnOutcome> kalaSathiTurn({
    required String messageHi,
    List<KalaSathiMessage> history = const [],
    http.Client? client,
  }) async {
    final uri = Uri.parse('$baseUrl/ai/kalasathi/turn');
    final headers = {
      'Content-Type': 'application/json',
      if (authToken != null) 'Authorization': 'Bearer $authToken',
    };
    final recent = history.length > kalaSathiHistoryMessages
        ? history.sublist(history.length - kalaSathiHistoryMessages)
        : history;
    final body = jsonEncode({
      'message_hi': messageHi,
      'history': recent.map((m) => m.toHistoryJson()).toList(),
    });

    try {
      // The backend's Groq call can take up to 20 s, plus one retry on a
      // transient Groq 5xx.
      final response = await (client?.post(uri, headers: headers, body: body) ??
              http.post(uri, headers: headers, body: body))
          .timeout(const Duration(seconds: 45));

      if (response.statusCode != 200) {
        debugPrint(
          '[ApiService] kalaSathiTurn failed: HTTP ${response.statusCode}',
        );
        return const KalaSathiTurnOutcome.failed(
          'KalaSathi could not answer right now. Please try again.',
        );
      }

      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (data is! Map) {
        throw const FormatException('KalaSathi response is not an object');
      }
      final json = Map<String, dynamic>.from(data);

      if (json['status'] == 'error') {
        final message = json['message'];
        return KalaSathiTurnOutcome.failed(
          (message is String && message.trim().isNotEmpty)
              ? message.trim()
              : 'KalaSathi could not answer right now. Please try again.',
        );
      }

      return KalaSathiTurnOutcome.success(KalaSathiTurnResult.fromJson(json));
    } on FormatException catch (e) {
      debugPrint('[ApiService] kalaSathiTurn malformed response: $e');
      return const KalaSathiTurnOutcome.failed(
        'KalaSathi sent an unexpected answer. Please try again.',
      );
    } catch (e) {
      debugPrint('[ApiService] kalaSathiTurn failed: $e');
      return const KalaSathiTurnOutcome.failed(
        'Unable to reach KalaSathi. Please check your connection and try again.',
      );
    }
  }

  // ============================================================
  // 4B. AI PRODUCT IMAGE ENHANCER
  // ============================================================

  /// Sends a product photo to the backend AI image enhancer.
  ///
  /// The backend removes the messy background, places the product on a
  /// clean white background, improves brightness/contrast/sharpness,
  /// crops/centers the subject, and resizes it to a 1080x1080
  /// e-commerce-ready image. Returns the response map (with
  /// `enhanced_url`) on success, or null on failure.
  static Future<Map<String, dynamic>?> enhanceProductImage({
    required String imageUrl,
    // STAGE 2: Photo Intelligence — optional, purely descriptive context
    // (Stage 1's catalogue title / a known origin, when available). Every
    // pre-existing caller omits these, so behavior for them is unchanged.
    String? title,
    String? origin,
    // When set, this call is a lightweight metadata-only refresh of an
    // image already enhanced earlier — see enhance-image's backend docs.
    String? enhancedImageFilename,
  }) async {
    try {
      final resolvedUrl = resolveImageUrl(imageUrl);

      // Fetch the current preview image bytes so the backend receives
      // the actual photo, regardless of whether it lives on our own
      // /uploads storage or an external URL.
      final imageResponse = await http
          .get(Uri.parse(resolvedUrl))
          .timeout(const Duration(milliseconds: 15000));

      if (imageResponse.statusCode != 200) {
        debugPrint(
          '[ApiService] enhanceProductImage: failed to fetch source image '
          '$resolvedUrl (HTTP ${imageResponse.statusCode})',
        );
        return null;
      }

      final uri = Uri.parse('$baseUrl/ai/enhance-image');

      final request = http.MultipartRequest('POST', uri);

      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          imageResponse.bodyBytes,
          filename: 'product_photo.jpg',
        ),
      );

      if (title != null && title.trim().isNotEmpty) {
        request.fields['title'] = title.trim();
      }
      if (origin != null && origin.trim().isNotEmpty) {
        request.fields['origin'] = origin.trim();
      }
      if (enhancedImageFilename != null && enhancedImageFilename.isNotEmpty) {
        request.fields['enhanced_image_filename'] = enhancedImageFilename;
      }

      if (authToken != null) {
        request.headers['Authorization'] = 'Bearer $authToken';
      }

      final streamedResponse = await request.send().timeout(
            const Duration(milliseconds: 60000),
          );

      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      debugPrint(
        '[ApiService] enhanceProductImage failed: '
        'HTTP ${response.statusCode} ${response.body}',
      );
      return null;
    } catch (e) {
      debugPrint('[ApiService] enhanceProductImage failed: $e');
      return null;
    }
  }

  // ============================================================
  // 5. RAZORPAY PAYMENT GATEWAY
  // ============================================================

  /// Creates a Razorpay payment order.
  static Future<Map<String, dynamic>?> createRazorpayOrder({
    required double amount,
    int? orderId,
    String? productName,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/payments/create-order'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'amount': amount,
              'order_id': orderId,
              'product_name': productName,
            }),
          )
          .timeout(const Duration(milliseconds: 4000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  /// Verifies Razorpay cryptographic signature.
  ///
  /// Returns false if verification fails.
  /// It NEVER assumes that payment succeeded.
  static Future<bool> verifyRazorpayPayment({
    required String razorpayOrderId,
    required String razorpayPaymentId,
    required String razorpaySignature,
    int? orderId,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/payments/verify'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'razorpay_order_id': razorpayOrderId,
              'razorpay_payment_id': razorpayPaymentId,
              'razorpay_signature': razorpaySignature,
              'order_id': orderId,
            }),
          )
          .timeout(const Duration(milliseconds: 4000));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);

        return data['status'] == 'success';
      }

      return false;
    } catch (_) {
      return false;
    }
  }

  // ============================================================
  // 6. ORDERS
  // ============================================================

  /// Fetches orders from the backend.
  ///
  /// Backend failure throws an exception.
  /// It does NOT return mock orders.
  static Future<List<OrderModel>> fetchOrders() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/orders/'),
            headers: {
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200) {
        final List<dynamic> list = jsonDecode(response.body);

        return list
            .map(
              (json) => OrderModel.fromJson(
                Map<String, dynamic>.from(json),
              ),
            )
            .toList();
      }

      throw Exception(
        'Failed to fetch orders: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to fetch orders: $e',
      );
    }
  }

  /// Creates an order in the backend.
  ///
  /// Backend failure throws an exception.
  /// It does NOT create a fake local order.
  static Future<OrderModel> createOrder({
    required int userId,
    required int productId,
    required int quantity,
    required double totalPrice,
    required String productName,
    required String artisanName,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/orders/'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'product_id': productId,
              'quantity': quantity,
              'user_id': userId,
            }),
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200 ||
          response.statusCode == 201) {
        final data = jsonDecode(response.body);

        return OrderModel.fromJson(
          Map<String, dynamic>.from(data),
        );
      }

      throw Exception(
        'Failed to create order: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to create order: $e',
      );
    }
  }

  // ============================================================
  // 7. ARTISAN PROFILE
  // ============================================================

  /// Updates artisan profile avatar.
  static Future<bool> updateArtisanAvatar(
    String imageUrl,
  ) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/artisan/profile/avatar'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'image_url': imageUrl,
            }),
          )
          .timeout(const Duration(milliseconds: 3000));

      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Fetches live artisan workshop analytics.
  static Future<Map<String, dynamic>?> fetchArtisanStats() async {
    try {
      final response = await http
          .get(
            Uri.parse('$baseUrl/artisan/stats'),
            headers: {
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
          )
          .timeout(const Duration(milliseconds: 3000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      return null;
    } catch (_) {
      return null;
    }
  }

  // ============================================================
  // 8. ARTISAN PEHCHAN VERIFICATION
  // ============================================================

  /// Verifies Artisan Pehchan ID / Aadhaar document.
  ///
  /// Backend failure throws an exception.
  /// It does NOT automatically mark the artisan as verified.
  static Future<Map<String, dynamic>> verifyPehchanId({
    String? documentUrl,
    String? pehchanId,
    String? artisanName,
    String? phone,
  }) async {
    try {
      final response = await http
          .post(
            Uri.parse('$baseUrl/artisan/verify-pehchan'),
            headers: {
              'Content-Type': 'application/json',
              if (authToken != null)
                'Authorization': 'Bearer $authToken',
            },
            body: jsonEncode({
              'document_url': documentUrl,
              'pehchan_id': pehchanId,
              'artisan_name': artisanName,
              'phone': phone,
            }),
          )
          .timeout(const Duration(milliseconds: 4000));

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }

      throw Exception(
        'Verification failed: HTTP ${response.statusCode}',
      );
    } catch (e) {
      throw Exception(
        'Unable to verify artisan: $e',
      );
    }
  }
}