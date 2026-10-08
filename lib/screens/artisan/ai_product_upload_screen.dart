import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:provider/provider.dart';

import '../../l10n/artisan_narration.dart';
import '../../l10n/artisan_strings.dart';
import '../../theme/app_theme.dart';
import '../../models/b2b_listing_model.dart';
import '../../models/b2b_voice_turn_model.dart';
import '../../models/pricing_explanation_model.dart';
import '../../models/search_metadata.dart';
import '../../models/product_model.dart';
import '../../providers/app_state.dart';
import '../../services/api_service.dart';
import '../../services/b2b_publish_service.dart';
import '../../services/material_translator.dart';
import '../../services/camera_picker_service.dart';
import '../../services/voice_capture_service.dart';
import '../../widgets/decorative_background.dart';
import '../../widgets/craft_floating_buttons.dart';
import '../../widgets/narration_highlight.dart';
import '../../widgets/narration_roll_panel.dart';
import '../../widgets/narration_speaker_button.dart';
import '../../widgets/b2b_setup_card.dart';
import '../../widgets/marketplace_publish_card.dart';
import '../../widgets/pricing_explanation_view.dart';
import 'publish_success_screen.dart';

/// Thrown when the "Speak product details" voice pipeline hits a specific,
/// already-understood failure (no audio captured, speech service
/// unreachable, Bhashini not configured server-side, speech not
/// recognized) — [message] is already a clear, user-facing explanation and
/// should be shown as-is, not passed through generic error-text mapping.
class VoiceRecognitionException implements Exception {
  final String message;

  VoiceRecognitionException(this.message);

  @override
  String toString() => message;
}

class AiProductUploadScreen extends StatefulWidget {
  const AiProductUploadScreen({super.key});

  @override
  State<AiProductUploadScreen> createState() => _AiProductUploadScreenState();
}

class _AiProductUploadScreenState extends State<AiProductUploadScreen> {
  // Title, description and price start EMPTY (previously demo values —
  // "Indigo Glaze Serving Bowl", its description and ₹1499). Only the
  // voice-generated catalogue or the artisan ever fills them.
  final TextEditingController _titleController = TextEditingController();

  final TextEditingController _descController = TextEditingController();

  static const String _initialPriceText = '';

  final TextEditingController _priceController = TextEditingController(
    text: _initialPriceText,
  );

  // ---------------------------------------------------------------------------
  // AI CATALOGUE + PRICING GENERATION FIELDS
  // ---------------------------------------------------------------------------

  // Basic info the artisan types in (input to the AI catalogue generator).
  final TextEditingController _basicInfoController = TextEditingController();

  // Craft/type hint the artisan can optionally provide (also an AI output).
  // Starts EMPTY (previously a hidden "Pottery" default that was sent to the
  // AI as a craft hint for every product); empty is sent as no hint.
  final TextEditingController _craftTypeController = TextEditingController();

  // Optional raw material/labor cost hint for the Dynamic Pricing Assistant.
  final TextEditingController _estimatedCostController =
      TextEditingController();

  // Structured catalogue fields the AI generates (existing form fields these
  // populate: materials, craft/type, features, SEO keywords, Hindi description).
  // Starts EMPTY (previously a demo value, "Terracotta Clay & Indigo
  // Glaze", which got published whenever the AI named no material). Only
  // the AI catalogue or the artisan ever fills it.
  final TextEditingController _materialsController = TextEditingController();

  final TextEditingController _featuresController = TextEditingController();

  // Starts EMPTY (previously demo hashtags, which would have been published
  // as real tags whenever the AI named none). Kept in sync with _tags.
  final TextEditingController _keywordsController = TextEditingController();

  final TextEditingController _hindiDescController = TextEditingController();

  // The place the artisan explicitly mentioned by voice (e.g. "जयपुर,
  // राजस्थान"), written in the artisan's spoken language — kept exactly as
  // Stage 1 returned it (never invented) throughout the Hindi editing
  // session. Empty when no place was ever mentioned. Not exposed as an
  // editable field today; only used at publish time (translated to
  // English, then composited into the customer-facing image header).
  String _originHindi = '';

  // ---------------------------------------------------------------------------
  // AI DYNAMIC PRICING ASSISTANT
  //
  // Populated ONLY once the voice Q&A genuinely completes (Stage 1 reports
  // needs_more_info: false) — never partially, so the pricing section below
  // never shows a fabricated/zero value while the artisan is still mid
  // conversation. _materialCost != null is used as the single "do we have
  // real cost data yet" gate throughout this screen.
  // ---------------------------------------------------------------------------

  double? _materialCost;
  double? _labourTimeHours;
  double? _labourCost;
  double? _otherCost;

  // LLM-ESTIMATED comparable price range for this specific product — there
  // is no live marketplace/pricing-data source in this project. Always
  // displayed labeled as an AI estimate, never as real-time market data.
  double? _marketPriceMin;
  double? _marketPriceMax;

  // The backend's deterministic pricing breakdown (total cost, basis,
  // warnings), captured when the Q&A completes. Display-only: Flutter never
  // calculates a price, and only `suggested_price` feeds _priceController.
  PricingExplanation? _pricingExplanation;

  /// Total production cost exactly as the backend calculated it — never
  /// summed here, so a partially-known cost can't appear as a real total.
  double? get _totalCost => _pricingExplanation?.totalCost;

  /// ESTIMATED MARGIN = profit per piece at the CURRENT (possibly edited)
  /// Suggested Price: price - backend total cost. Not the % skill margin.
  double? get _estimatedMargin {
    final total = _totalCost;
    if (total == null) return null;
    final price = double.tryParse(_priceController.text.trim());
    if (price == null) return null;
    return price - total;
  }

  /// The artisan typed a different price than the backend suggested.
  bool get _priceEditedByArtisan {
    final suggested = _pricingExplanation?.suggestedPrice;
    if (suggested == null) return false;
    return double.tryParse(_priceController.text.trim()) != suggested;
  }

  // Single flag driving the unified "Generate Product with AI" pipeline
  // (image enhancement -> catalogue generation -> dynamic pricing).
  bool _isGeneratingProduct = false;

  // Shown under the "Generate Product with AI" button while it runs, e.g.
  // "Step 1/2: Removing background...". Empty when idle.
  String _generationStatusMessage = '';

  // The photo as originally captured/picked, kept so the demo can show a
  // BEFORE (original) vs AFTER (AI-enhanced) comparison.
  String? _originalImageUrl;
  bool _hasEnhancedImage = false;

  // The enhanced image's backend filename (from /enhance-image's
  // "enhanced_filename"), so generate-catalog can re-read that exact file
  // for multimodal image+voice/text understanding without re-uploading it.
  String? _enhancedImageFilename;

  // STAGE 2: Photo Intelligence. True once the Stage 1 catalogue title has
  // been embedded as descriptive metadata onto the already-enhanced image
  // (a lightweight follow-up call — no background removal is re-run).
  // Prevents repeating that call on every voice follow-up turn.
  bool _catalogMetadataAttached = false;

  // Stage 2B overwrites the SAME enhanced-image filename in place (to avoid
  // orphaning files), so its URL is byte-identical to one Flutter's
  // Image.network already fetched/cached moments earlier during Stage 2A —
  // without this, the cached pre-header bytes keep being shown instead of
  // the updated ones. Bumped only when Stage 2B actually succeeds (see
  // _attachStage1MetadataToImage()), then appended as a query param so the
  // widget treats it as a distinct image to fetch.
  int _previewImageCacheBuster = 0;

  // True once the AI catalogue + pricing step has populated the form, used
  // to show a small confirmation badge in the demo.
  bool _hasGeneratedCatalog = false;

  // True when the last populated catalogue came from the backend's offline
  // fallback (source != "gemini_ai") rather than a real Gemini call — e.g.
  // GEMINI_API_KEY isn't configured/reachable. Surfaced visibly so fallback
  // example content is never mistaken for real AI output driven by what was
  // actually said/shown.
  bool _isFallbackContent = false;

  // ---------------------------------------------------------------------------
  // MULTILINGUAL VOICE INPUT + CONTEXT-AWARE FOLLOW-UP
  // ---------------------------------------------------------------------------

  final FlutterTts _flutterTts = FlutterTts();

  // Running transcript across the initial voice input AND any follow-up
  // answers, so earlier information is never lost or re-asked for.
  String _voiceTranscriptBuffer = '';

  // The AI's current spoken follow-up question (e.g. asking for labour
  // cost), shown as text and spoken aloud. Null when there is none pending.
  String? _followUpQuestion;

  // Which pricing field the artisan's NEXT answer is expected to be
  // answering ("raw_material_cost"/"labour_time_hours"/"other_cost"), as
  // returned by the backend's `expecting_field`. Echoed back on the next
  // call so a bare "पचास रुपये" is attributed to the right field instead of
  // being re-guessed as a new standalone selling-price statement.
  String? _expectingField;

  // Cost facts captured DURING the pricing Q&A, updated the instant each
  // one individually becomes known (unlike _materialCost/_labourTimeHours/
  // _otherCost below, which only update once the WHOLE Q&A completes, so
  // the four pricing boxes never show a partial answer). Echoed back to
  // the backend as known_material_cost/known_labour_time_hours/
  // known_other_cost on every subsequent call so it never has to
  // re-derive an already-established fact from the whole transcript again.
  double? _capturedMaterialCost;
  double? _capturedLabourTimeHours;
  double? _capturedOtherCost;
  // The most recent market estimate from an AI (groq_ai) turn, echoed back
  // as known_market_price_min/max: if the AI is unavailable on the final
  // turn, the backend still prices with this range.
  double? _capturedMarketPriceMin;
  double? _capturedMarketPriceMax;

  int _followUpAttempts = 0;
  // How many times the SAME follow-up question is asked with automatic
  // listening (the first ask + re-asks, e.g. after "AI busy"). The count
  // restarts whenever the backend moves on to a new pricing field, and
  // reaching it never ends pricing — the question just waits for a mic tap.
  static const int _maxFollowUpAttempts = 3;

  // True only while the device is actually speaking a follow-up question.
  bool _isSpeaking = false;

  // ---------------------------------------------------------------------------
  // B2B / BULK-SELLING VOICE SETUP ("💼 थोक में बेचें?")
  //
  // Entirely separate from the catalogue/pricing state above: B2B answers
  // never touch _voiceTranscriptBuffer, _expectingField, _captured* or the
  // pricing boxes. It shares only the mic/recording lifecycle
  // (_isRecordingVoice/_isAiProcessing/_isSpeaking), so the two flows can
  // never record or speak at the same time. The backend's stateless
  // POST /api/ai/b2b-voice-turn is authoritative for every value below;
  // nothing here is saved to the database until publishing (a later stage).
  // ---------------------------------------------------------------------------

  // The artisan tapped "हाँ, थोक में बेचें".
  bool _b2bEnabled = false;
  // While true, a recorded answer is routed to the B2B turn, not pricing.
  bool _b2bVoiceMode = false;
  String? _b2bExpectingField;
  int? _b2bAvailableQty;
  int? _b2bProductionDays;
  int? _b2bMinOrderQty;
  double? _b2bBulkPrice;
  double? _b2bPriceFloor;
  double? _b2bPriceCeiling;
  bool? _b2bUnitCostKnown;
  bool _b2bNeedsMoreInfo = true;
  bool _b2bConfirmed = false;
  // The fixed Hindi question currently being asked (from the backend).
  String? _b2bQuestion;
  // Every question text the backend has sent, per field — reused to re-ask
  // one field for "बदलें" (the backend doesn't re-ask an already-known one).
  final Map<String, String> _b2bQuestions = {};
  // The field being re-answered via "बदलें", if any.
  String? _b2bChangingField;
  // Why the last answer wasn't accepted (backend's Hindi message).
  String? _b2bAnswerError;
  // The request itself failed — the answer is kept for "फिर से कोशिश करें".
  String? _b2bRequestError;
  String? _b2bRetryAnswer;
  bool _b2bProcessing = false;
  // Retail price + unit cost the current bulk price was calculated from.
  String? _b2bPriceBasis;
  int _b2bAttempts = 0;
  // Automatic listens per B2B question before waiting for a mic tap.
  static const int _maxB2bAutoListens = 3;

  // Unselected until the voice-generated catalogue picks one of
  // _categoryOptions or the artisan chooses one (previously 'Pottery').
  String? _selectedCategory;
  final String _selectedLanguage = 'हिन्दी';

  // The hashtags / SEO keywords (one list, edited via _keywordsController).
  List<String> _tags = [];

  bool _isUploadingMedia = false;
  bool _isRecordingVoice = false;
  bool _isAiProcessing = false;
  bool _isPublishing = false;

  // No photo until the artisan captures/selects one (previously a stock
  // Unsplash bowl, which the voice flow would enhance and publish).
  String? _previewImageUrl;

  final List<String> _categoryOptions = [
    'Pottery',
    'Baskets',
    'Textiles',
    'Jewellery',
    'Woodcraft',
  ];

  // Artisan UI text in the artisan's language (see ArtisanStrings); set at
  // the start of every build, so callbacks always use the current one.
  late ArtisanStrings _strings;

  @override
  void initState() {
    super.initState();
    // Ensures flutterTts.speak() only completes once audio playback is done,
    // so the follow-up flow can reliably wait for the question to finish
    // before starting to listen for the artisan's answer.
    _flutterTts.awaitSpeakCompletion(true);
    // Re-renders the AI Price Assistant section's "Estimated Margin" live
    // whenever the artisan edits the (existing, still-editable) price field.
    _priceController.addListener(_onPriceFieldChanged);
  }

  void _onPriceFieldChanged() {
    if (_materialCost != null || _b2bEnabled || _pricingExplanation != null) {
      setState(() {
        // A B2B bulk price calculated from an older retail price/cost must
        // be recalculated before it can stay confirmed.
        if (_b2bConfirmed && _b2bPriceStale) _b2bConfirmed = false;
      });
    }
  }

  // और जानकारी: open by hand (or to show a field publishing needs).
  final ValueNotifier<bool> _moreInfoOpen = ValueNotifier(false);

  // The narration targets inside और जानकारी: it rolls open while the
  // narration speaks about any of them.
  static const Set<String> _moreInfoTargets = {
    NarrationTargets.description,
    NarrationTargets.materials,
    NarrationTargets.category,
    NarrationTargets.location,
  };

  @override
  void dispose() {
    _moreInfoOpen.dispose();
    _titleController.dispose();
    _descController.dispose();
    _priceController.removeListener(_onPriceFieldChanged);
    _priceController.dispose();
    _basicInfoController.dispose();
    _craftTypeController.dispose();
    _estimatedCostController.dispose();
    _materialsController.dispose();
    _featuresController.dispose();
    _keywordsController.dispose();
    _hindiDescController.dispose();
    _flutterTts.stop();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // LANGUAGE HELPERS
  // ---------------------------------------------------------------------------

  /// Maps the existing language-selector dropdown value to the 2-letter
  /// code the backend's Bhashini endpoints expect.
  String _bhashiniLanguageCode(String selectedLanguage) {
    switch (selectedLanguage) {
      case 'हिन्दी':
        return 'hi';
      case 'தமிழ்':
        return 'ta';
      case 'বাংলা':
        return 'bn';
      default:
        return 'en';
    }
  }

  /// Maps a Bhashini language code to a flutter_tts locale for spoken
  /// follow-up questions.
  String _ttsLocaleFor(String languageCode) {
    switch (languageCode) {
      case 'hi':
        return 'hi-IN';
      case 'ta':
        return 'ta-IN';
      case 'bn':
        return 'bn-IN';
      default:
        return 'en-IN';
    }
  }

  // ---------------------------------------------------------------------------
  // VOICE + AI — real multilingual capture, combined with image + typed info
  // ---------------------------------------------------------------------------

  /// Tap-to-start / tap-to-stop microphone control for "Speak product
  /// details". While a follow-up question is pending, this same button
  /// (already re-armed for listening) captures the artisan's answer.
  Future<void> _triggerVoiceInput() async {
    // Second tap while recording: stop and process what was said.
    if (_isRecordingVoice) {
      await _stopRecordingAndProcess();
      return;
    }

    if (_isAiProcessing || _isGeneratingProduct || _isPublishing || _isSpeaking ||
        _b2bProcessing) {
      return;
    }

    if (_previewImageUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.addPhotoFirst),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    final started = await VoiceCaptureService.startRecording();

    if (!mounted) return;

    if (!started) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.micPermissionNeeded,
          ),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    setState(() {
      _isRecordingVoice = true;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _strings.listeningIn(_selectedLanguage),
        ),
        backgroundColor: AppTheme.forestGreen,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _stopRecordingAndProcess() async {
    setState(() {
      _isRecordingVoice = false;
      _isAiProcessing = true;
    });

    // Set once this turn's answer is appended to _voiceTranscriptBuffer.
    String? bufferBeforeThisTurn;

    try {
      final audioBytes = await VoiceCaptureService.stopRecording();

      if (audioBytes == null || audioBytes.isEmpty) {
        throw VoiceRecognitionException(
          _strings.noAudioCaptured,
        );
      }

      // This screen only ever offers Hindi (`_selectedLanguage` is a fixed
      // 'हिन्दी' constant, never a real picker) — so `language` is always
      // passed explicitly, skipping BHASHINI's own audio language
      // auto-detection entirely. Detection was previously left to run on
      // every turn, including short follow-up cost answers ("50 रुपये");
      // audio-language-ID on a two-word utterance is unreliable and was
      // observed live to misdetect as Telugu, which then (a) made BHASHINI
      // transcribe the Hindi audio using a Telugu ASR model, garbling the
      // answer text so the pricing extraction below could never succeed,
      // and (b) got passed as `voice_language` into catalogue generation,
      // making the LLM write the whole catalogue in Telugu. Pinning the
      // language here fixes both at the source.
      final voiceLanguageCode = _bhashiniLanguageCode(_selectedLanguage);
      final asrResult = await ApiService.bhashiniSpeechToText(
        audioBase64: base64Encode(audioBytes),
        language: voiceLanguageCode,
      );

      if (asrResult == null) {
        throw VoiceRecognitionException(
          _strings.speechServiceUnreachable,
        );
      }

      // The backend reports exactly what happened via "status" — never
      // trust "transcript" unless status is "success". This is what
      // prevents a real Bhashini failure (missing credentials, failed
      // language detection, failed ASR) from silently being treated as
      // understood speech.
      if (asrResult['status']?.toString() != 'success') {
        final backendMessage = asrResult['message']?.toString();
        throw VoiceRecognitionException(
          (backendMessage != null && backendMessage.isNotEmpty)
              ? backendMessage
              : _strings.speechRecognitionFailed,
        );
      }

      final transcript = asrResult['transcript']?.toString().trim();

      if (transcript == null || transcript.isEmpty) {
        throw VoiceRecognitionException(
          _strings.noSpeechRecognized,
        );
      }

      if (!mounted) return;

      // B2B voice setup: this turn's answer goes ONLY to the B2B voice-turn
      // API — never into _voiceTranscriptBuffer, image enhancement, or
      // catalogue/pricing generation below.
      if (_b2bVoiceMode) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_strings.heardTranscript(transcript)),
            backgroundColor: AppTheme.forestGreen,
            duration: const Duration(seconds: 2),
          ),
        );
        await _sendB2bTurn(transcript);
        return;
      }

      // Append to the running transcript buffer so earlier answers (e.g. a
      // previously-given cost) are never lost or asked for again. The
      // pre-append value is kept so a turn the AI never actually processed
      // can be rolled back instead of lingering into the next request.
      bufferBeforeThisTurn = _voiceTranscriptBuffer;
      _voiceTranscriptBuffer = _voiceTranscriptBuffer.isEmpty
          ? transcript
          : '$_voiceTranscriptBuffer. $transcript';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.heardTranscript(transcript)),
          backgroundColor: AppTheme.forestGreen,
          duration: const Duration(seconds: 2),
        ),
      );

      await _ensureImageEnhanced();

      if (!mounted) return;

      await _runCatalogGenerationFromVoice(
        voiceLanguageCode,
        bufferBeforeThisTurn: bufferBeforeThisTurn,
      );
    } catch (e) {
      // This turn's answer never got processed — don't let it linger.
      if (bufferBeforeThisTurn != null) {
        _voiceTranscriptBuffer = bufferBeforeThisTurn;
      }

      if (!mounted) return;

      // A VoiceRecognitionException's message is already a clear,
      // user-facing explanation of exactly what failed (missing
      // credentials, unreachable service, unrecognized speech) — show it
      // as-is rather than mapping it through the generic error text.
      final errorMessage =
          e is VoiceRecognitionException ? e.message : _friendlyErrorMessage(e);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.withTapMicToRetry(errorMessage)),
          backgroundColor: AppTheme.terracotta,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isAiProcessing = false;
        });
      }
    }
  }

  /// Calls the AI catalogue+pricing generator with everything gathered so
  /// far (typed info + accumulated voice transcript + enhanced image), then
  /// either finishes (all fields + price populated) or — if essential
  /// pricing info is still missing — speaks the AI's follow-up question and
  /// automatically starts listening again.
  Future<void> _runCatalogGenerationFromVoice(
    String languageCode, {
    required String bufferBeforeThisTurn,
  }) async {
    setState(() {
      _isAiProcessing = true;
    });

    // Which pricing question (if any) this turn was answering, and whether
    // a pricing Q&A is already under way for this product.
    final expectingFieldBeforeThisTurn = _expectingField;
    final pricingInProgress = _expectingField != null ||
        _capturedMaterialCost != null ||
        _capturedLabourTimeHours != null ||
        _capturedOtherCost != null;

    try {
      final catalogResult = await ApiService.generateProductCatalog(
        // No category hint until one is chosen — the backend then returns
        // its own inferred category (or '' if it can't map one).
        category: _selectedCategory ?? '',
        basicInfo: _basicInfoController.text.trim(),
        craftType: _craftTypeController.text.trim().isNotEmpty
            ? _craftTypeController.text.trim()
            : null,
        estimatedCost: double.tryParse(_estimatedCostController.text.trim()),
        voiceTranscript: _voiceTranscriptBuffer,
        voiceLanguage: languageCode,
        enhancedImageFilename: _enhancedImageFilename,
        // STAGE 1: only title/description/hashtags/category/suggested_price
        // are generated, entirely in `languageCode` (the detected spoken
        // language) — no English/Hindi translation happens here.
        voiceOnly: true,
        expectingField: _expectingField,
        knownMaterialCost: _capturedMaterialCost,
        knownLabourTimeHours: _capturedLabourTimeHours,
        knownOtherCost: _capturedOtherCost,
        knownMarketPriceMin: _capturedMarketPriceMin,
        knownMarketPriceMax: _capturedMarketPriceMax,
      );

      if (!mounted) return;

      if (catalogResult == null) {
        // Never reached the AI — roll this turn's answer back out of the
        // buffer; pricing state is untouched, so the artisan just answers
        // the same question again.
        _voiceTranscriptBuffer = bufferBeforeThisTurn;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _strings.voiceNotProcessed,
            ),
            backgroundColor: AppTheme.terracotta,
          ),
        );
        return;
      }

      final aiProcessedThisTurn =
          catalogResult['source']?.toString() == 'groq_ai';

      if (!aiProcessedThisTurn) {
        // The AI never actually read this answer (e.g. Groq HTTP 429), so
        // it must not linger in the transcript sent on the next turn.
        _voiceTranscriptBuffer = bufferBeforeThisTurn;
      }

      // The AI was unavailable, but the backend read this turn's cost answer
      // itself (e.g. "शून्य" -> 0) and kept it: move on to the next question
      // (or finish pricing) instead of re-asking. Only the pricing fields of
      // such a reply are used — its catalogue text is empty.
      final answerAcceptedWithoutAi = !aiProcessedThisTurn &&
          pricingInProgress &&
          catalogResult['answer_accepted'] == true;

      final isPricingRetry =
          !aiProcessedThisTurn && pricingInProgress && !answerAcceptedWithoutAi;

      if (answerAcceptedWithoutAi) {
        _applyVoiceOnlyCatalog(catalogResult, pricingOnly: true);
      } else if (isPricingRetry) {
        // Mid-pricing AI failure: the backend has already preserved every
        // known cost and re-issued the same fixed question. Nothing on
        // screen changes — the catalogue from earlier turns and the
        // captured costs stay exactly as they are — so the artisan simply
        // answers the same question again below.
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _strings.aiBusyAnswerAgain,
            ),
            backgroundColor: AppTheme.terracotta,
            duration: const Duration(seconds: 3),
          ),
        );
      } else {
        _applyVoiceOnlyCatalog(catalogResult);
      }

      final needsMoreInfo = catalogResult['needs_more_info'] == true;
      final followUpQuestion = catalogResult['follow_up_question']?.toString();

      // The attempt cap limits automatic re-asks of the SAME question; any
      // progress to a new pricing field starts that question's count fresh.
      final nextExpectingField = isPricingRetry
          ? expectingFieldBeforeThisTurn
          : catalogResult['expecting_field']?.toString();
      if (nextExpectingField != expectingFieldBeforeThisTurn) {
        _followUpAttempts = 0;
      }

      if (needsMoreInfo) {
        // Only the backend decides pricing is complete — never this cap.
        // Keeping _followUpQuestion set also keeps the pricing boxes in
        // their waiting state until the backend really finishes.
        if (followUpQuestion != null && followUpQuestion.isNotEmpty) {
          setState(() {
            _followUpQuestion = followUpQuestion;
          });
          await _speakFollowUpQuestion(followUpQuestion, languageCode);
        }

        if (!mounted) return;

        if (_followUpAttempts >= _maxFollowUpAttempts) {
          // Stop auto-listening on the same question, but keep the
          // question pending — the artisan taps the mic to answer.
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_strings.tapMicToAnswer),
              backgroundColor: AppTheme.terracotta,
              duration: const Duration(seconds: 3),
            ),
          );
          return;
        }

        _followUpAttempts++;

        final startedListening = await VoiceCaptureService.startRecording();
        if (startedListening && mounted) {
          setState(() {
            _isRecordingVoice = true;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_strings.listeningForAnswer),
              backgroundColor: AppTheme.forestGreen,
              duration: const Duration(seconds: 2),
            ),
          );
        }
        return;
      }

      // A failed turn after pricing was already complete changed nothing.
      if (isPricingRetry) return;

      // Enough information was gathered — the loop is complete.
      _followUpAttempts = 0;

      if (!mounted) return;

      setState(() {
        _followUpQuestion = null;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.catalogueGeneratedFromVoice,
          ),
          backgroundColor: AppTheme.forestGreen,
          duration: const Duration(seconds: 3),
        ),
      );

      // STAGE 2: now that the final catalogue title exists, attach it as
      // descriptive metadata onto the already-enhanced photo. Fire-and-
      // continue: never blocks finishing this method, never surfaces its
      // own errors (non-fatal by design, see the method itself).
      unawaited(_attachStage1MetadataToImage());
    } finally {
      if (mounted) {
        setState(() {
          _isAiProcessing = false;
        });
      }
    }
  }

  Future<void> _speakFollowUpQuestion(String question, String languageCode) async {
    if (!mounted) return;

    setState(() {
      _isSpeaking = true;
    });

    try {
      await _flutterTts.setLanguage(_ttsLocaleFor(languageCode));
      await _flutterTts.setSpeechRate(0.45);
      await _flutterTts.speak(question);
    } catch (_) {
      // Non-fatal: the question is still shown as on-screen text below.
    } finally {
      if (mounted) {
        setState(() {
          _isSpeaking = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // B2B / BULK-SELLING VOICE SETUP
  // ---------------------------------------------------------------------------

  /// Retail pricing has genuinely finished: a real (non-fallback) catalogue
  /// exists and no pricing follow-up question is pending.
  /// The "Publish करें" platforms card (UI preview only — nothing is sent):
  /// shown once the listing exists, i.e. a real catalogue and no pending
  /// pricing question. Selection is local state only.
  bool get _marketplaceOptionsVisible =>
      _hasGeneratedCatalog && !_isFallbackContent && _followUpQuestion == null;

  final Set<String> _selectedMarketplaces = {};

  /// Geotag UI demo: null until "📍 Add my location" is tapped, then
  /// [AppState.demoArtisanLocation]. Local state only.
  String? _demoLocation;

  void _toggleMarketplace(String code) {
    setState(() {
      if (!_selectedMarketplaces.remove(code)) _selectedMarketplaces.add(code);
    });
  }

  bool get _b2bOfferVisible =>
      _b2bEnabled ||
      (_hasGeneratedCatalog &&
          !_isFallbackContent &&
          _followUpQuestion == null &&
          !_isAiProcessing &&
          !_isRecordingVoice);

  B2BSetupPhase get _b2bPhase {
    if (!_b2bEnabled) return B2BSetupPhase.offer;
    if (_b2bConfirmed) return B2BSetupPhase.confirmed;
    if (_b2bVoiceMode || _b2bNeedsMoreInfo) return B2BSetupPhase.collecting;
    return B2BSetupPhase.preview;
  }

  double? get _b2bRetailPrice {
    final price = double.tryParse(_priceController.text.trim());
    return (price != null && price > 0) ? price : null;
  }

  // Unit cost exists only when the full material/labour/other Q&A ran.
  double? get _b2bUnitCost => _totalCost;

  String _b2bPriceBasisNow() =>
      '${_b2bRetailPrice?.toStringAsFixed(2)}|${_b2bUnitCost?.toStringAsFixed(2)}';

  bool get _b2bPriceStale =>
      _b2bPriceBasis != null && _b2bPriceBasis != _b2bPriceBasisNow();

  /// Clears every temporary B2B value (caller wraps it in setState).
  void _resetB2bState() {
    _b2bEnabled = false;
    _b2bVoiceMode = false;
    _b2bExpectingField = null;
    _b2bAvailableQty = null;
    _b2bProductionDays = null;
    _b2bMinOrderQty = null;
    _b2bBulkPrice = null;
    _b2bPriceFloor = null;
    _b2bPriceCeiling = null;
    _b2bUnitCostKnown = null;
    _b2bNeedsMoreInfo = true;
    _b2bConfirmed = false;
    _b2bQuestion = null;
    _b2bQuestions.clear();
    _b2bChangingField = null;
    _b2bAnswerError = null;
    _b2bRequestError = null;
    _b2bRetryAnswer = null;
    _b2bProcessing = false;
    _b2bPriceBasis = null;
    _b2bAttempts = 0;
  }

  String get _b2bLanguageCode => _bhashiniLanguageCode(_selectedLanguage);

  /// "हाँ, थोक में बेचें": a fresh B2B session, starting at available_qty.
  /// The first question itself comes from the backend (answer: null).
  Future<void> _startB2bSetup() async {
    if (_b2bProcessing || _isRecordingVoice || _isAiProcessing || _isSpeaking) {
      return;
    }
    setState(() {
      _resetB2bState();
      _b2bEnabled = true;
      _b2bVoiceMode = true;
      _b2bExpectingField = B2BField.availableQty;
    });
    await _sendB2bTurn(null);
  }

  /// Sends ONE B2B turn (this answer only, plus the known values the
  /// backend last returned) and follows the backend's decision: ask the
  /// next/same question, or show the preview once complete.
  Future<void> _sendB2bTurn(String? answer) async {
    if (_b2bProcessing || !_b2bEnabled) return; // never two requests at once

    final fieldBefore = _b2bExpectingField;
    final priceBasis = _b2bPriceBasisNow();

    setState(() {
      _b2bProcessing = true;
      _b2bRequestError = null;
      _b2bRetryAnswer = answer;
    });

    final outcome = await ApiService.b2bVoiceTurn(
      answer: answer,
      expectingField: _b2bExpectingField,
      knownAvailableQty: _b2bAvailableQty,
      knownProductionDays: _b2bProductionDays,
      knownMinOrderQty: _b2bMinOrderQty,
      retailPrice: _b2bRetailPrice,
      unitCost: _b2bUnitCost,
    );

    if (!mounted) return;

    // Cancelled while the request was in flight.
    if (!_b2bEnabled) {
      setState(() => _b2bProcessing = false);
      return;
    }

    final result = outcome.result;
    if (result == null) {
      // The request failed: keep every B2B value and the pending answer;
      // never mark anything complete. The card offers a retry.
      setState(() {
        _b2bProcessing = false;
        _b2bRequestError = _b2bFailureMessage(outcome.failure!);
      });
      return;
    }

    setState(() {
      _b2bProcessing = false;
      _b2bRetryAnswer = null;
      // The backend echoes every known value back — even on a rejected
      // answer — so its response is always the complete, current state.
      _b2bAvailableQty = result.availableQty;
      _b2bProductionDays = result.productionDays;
      _b2bMinOrderQty = result.minOrderQty;
      _b2bExpectingField = result.expectingField;
      _b2bNeedsMoreInfo = result.needsMoreInfo;
      _b2bQuestion = result.followUpQuestion;
      if (result.expectingField != null && result.followUpQuestion != null) {
        _b2bQuestions[result.expectingField!] = result.followUpQuestion!;
      }
      _b2bAnswerError = result.answerRejected
          ? (result.errorMessage ?? 'यह जवाब समझ नहीं आया।')
          : null;
      _b2bBulkPrice = result.bulkPrice;
      _b2bPriceFloor = result.priceFloor;
      _b2bPriceCeiling = result.priceCeiling;
      _b2bUnitCostKnown = result.unitCostKnown;
      if (result.isComplete) {
        _b2bVoiceMode = false;
        _b2bChangingField = null;
        _b2bPriceBasis = priceBasis;
      } else {
        _b2bVoiceMode = true;
      }
    });

    if (result.expectingField != fieldBefore) _b2bAttempts = 0;

    if (result.isComplete) {
      // Read everything back once, so a misheard number can be caught.
      await _speakFollowUpQuestion(_b2bSummaryText(), _b2bLanguageCode);
      return;
    }

    final question = result.followUpQuestion;
    if (question == null) return;
    final spoken = result.answerRejected && result.errorMessage != null
        ? '${result.errorMessage} $question'
        : question;
    await _speakFollowUpQuestion(spoken, _b2bLanguageCode);
    await _b2bAutoListen();
  }

  /// Starts listening for the current B2B question — through the SAME
  /// recorder/lifecycle as pricing — unless B2B was left meanwhile or the
  /// same question has already auto-listened too often (then the artisan
  /// just taps the mic in the B2B card).
  Future<void> _b2bAutoListen() async {
    if (!mounted || !_b2bVoiceMode || _isRecordingVoice) return;
    if (_b2bAttempts >= _maxB2bAutoListens) return;
    _b2bAttempts++;

    final started = await VoiceCaptureService.startRecording();
    if (!mounted) return;
    if (!started) return;
    if (!_b2bVoiceMode) {
      await VoiceCaptureService.cancelRecording();
      return;
    }
    setState(() {
      _isRecordingVoice = true;
    });
  }

  /// The B2B card's mic. It always claims B2B mode first, so its recording
  /// can never be routed into catalogue/pricing generation.
  Future<void> _onB2bMicTap() async {
    if (!_isRecordingVoice && !_b2bVoiceMode) {
      setState(() => _b2bVoiceMode = true);
    }
    await _triggerVoiceInput();
  }

  /// "बदलें": re-ask just one field; the answer goes through the same
  /// backend turn (which clears min_order_qty if a smaller quantity makes
  /// it invalid, and then asks for it again).
  Future<void> _changeB2bField(String field) async {
    final question = _b2bQuestions[field];
    if (question == null || _b2bProcessing || _isRecordingVoice || _isAiProcessing || _isSpeaking) {
      return;
    }
    setState(() {
      _b2bChangingField = field;
      _b2bVoiceMode = true;
      _b2bConfirmed = false;
      _b2bExpectingField = field;
      _b2bQuestion = question;
      _b2bAnswerError = null;
      _b2bRequestError = null;
      _b2bAttempts = 0;
    });
    await _speakFollowUpQuestion(question, _b2bLanguageCode);
    await _b2bAutoListen();
  }

  /// "रद्द करें": leaving a "बदलें" goes back to the preview unchanged;
  /// leaving the setup itself clears the whole temporary B2B session.
  /// Catalogue/pricing values are never touched.
  Future<void> _cancelB2bSetup() async {
    if (_b2bProcessing) return;
    if (_isRecordingVoice && _b2bVoiceMode) {
      await VoiceCaptureService.cancelRecording();
    }
    await _flutterTts.stop();
    if (!mounted) return;
    setState(() {
      _isRecordingVoice = false;
      if (_b2bChangingField != null && !_b2bNeedsMoreInfo) {
        _b2bChangingField = null;
        _b2bVoiceMode = false;
        _b2bExpectingField = null;
        _b2bQuestion = null;
        _b2bAnswerError = null;
        _b2bRequestError = null;
      } else {
        _resetB2bState();
      }
    });
  }

  /// Recalculates the bulk price after the retail price/cost changed: all
  /// three values are known, so the backend completes straight away.
  Future<void> _refreshB2bPrice() async {
    if (_b2bProcessing) return;
    setState(() {
      _b2bExpectingField = null;
    });
    await _sendB2bTurn(null);
  }

  /// Confirm is LOCAL only at this stage — nothing is saved to the
  /// database until publishing.
  void _confirmB2b() {
    final bulk = _b2bBulkPrice;
    if (bulk == null || _b2bPriceStale) return;
    // The backend already guarantees floor <= bulk <= ceiling; re-checked
    // here so a malformed response can never be confirmed. (The floor is
    // the internal unit cost — used only for this check, never displayed.)
    if (_b2bPriceCeiling != null && bulk > _b2bPriceCeiling!) return;
    if (_b2bPriceFloor != null && bulk < _b2bPriceFloor!) return;
    setState(() {
      _b2bConfirmed = true;
    });
  }

  /// The confirmed B2B values to persist for the product being published,
  /// or null when B2B is off / not confirmed / out of date. Uses exactly
  /// the values the backend returned in THIS screen's B2B session (reset
  /// on every new photo) — nothing re-asked or recalculated.
  B2BListingDraft? _b2bDraftForPublish() {
    if (!_b2bEnabled || !_b2bConfirmed || _b2bPriceStale) return null;
    final qty = _b2bAvailableQty;
    final moq = _b2bMinOrderQty;
    final days = _b2bProductionDays;
    final bulk = _b2bBulkPrice;
    if (qty == null || moq == null || days == null || bulk == null) return null;
    return B2BListingDraft(
      availableQty: qty,
      minOrderQty: moq,
      productionDays: days,
      bulkPrice: bulk,
      // The same cost the bulk price was calculated from (not stale, so
      // unchanged since); null when unknown — never invented.
      unitCost: _b2bUnitCost,
    );
  }

  /// Creates the B2B listing for an already-published product. Never
  /// throws, so a B2B problem can never be reported as "publishing failed".
  Future<B2BPublishResult> _createB2bListingSafely(int productId, B2BListingDraft draft) async {
    try {
      return await B2BPublishService.createForProduct(productId, draft);
    } catch (e) {
      debugPrint('🔴 B2B listing creation failed: $e');
      return const B2BPublishResult(B2BPublishOutcome.failed);
    }
  }

  /// The B2B part of the "Craft Published!" dialog. The product itself is
  /// published in every case shown here.
  Widget _buildB2bPublishSection(B2BListingDraft draft, B2BPublishResult? result, bool retrying) {
    final succeeded = result?.succeeded ?? false;

    String headline;
    String detail;
    if (retrying) {
      headline = 'Saving B2B listing...';
      detail = 'थोक बिक्री जोड़ी जा रही है...';
    } else if (succeeded) {
      headline = '💼 B2B listing enabled';
      detail = 'थोक बिक्री की जानकारी सेव हो गई। (Buyers cannot place bulk orders in the app yet.)';
    } else {
      switch (result?.outcome) {
        case B2BPublishOutcome.invalid:
          headline = 'Product published — B2B details were not accepted';
          detail = 'उत्पाद प्रकाशित हो गया, पर थोक बिक्री की जानकारी स्वीकार नहीं हुई'
              '${(result?.errors.isNotEmpty ?? false) ? ' (${result!.errors.join(', ')})' : ''}.';
          break;
        case B2BPublishOutcome.conflict:
          headline = 'Product published — a different B2B listing already exists';
          detail = 'इस उत्पाद की थोक बिक्री पहले से अलग जानकारी के साथ है; उसे बदला नहीं गया।';
          break;
        default:
          headline = 'Product published — B2B setup could not be completed';
          detail = 'उत्पाद प्रकाशित हो गया, पर थोक बिक्री अभी नहीं जुड़ी। "Retry B2B" दबाएँ। '
              'वापस जाने पर उत्पाद बिना थोक बिक्री के रहेगा।';
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: succeeded ? AppTheme.sageGreen : AppTheme.goldLight,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (retrying)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Icon(
                  succeeded ? Icons.check_circle : Icons.warning_amber_rounded,
                  size: 18,
                  color: succeeded ? AppTheme.forestGreen : AppTheme.terracotta,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  headline,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(detail, style: const TextStyle(fontSize: 12, height: 1.4)),
          if (succeeded) ...[
            const SizedBox(height: 8),
            _buildPriceAssistantRow('Available', '${draft.availableQty} pcs'),
            const SizedBox(height: 4),
            _buildPriceAssistantRow('Minimum order', '${draft.minOrderQty} pcs'),
            const SizedBox(height: 4),
            _buildPriceAssistantRow('Production time', '${draft.productionDays} days'),
            const SizedBox(height: 4),
            _buildPriceAssistantRow('Bulk price', '₹${draft.bulkPrice.round()} / pc'),
          ],
        ],
      ),
    );
  }

  String _b2bSummaryText() {
    final name = _titleController.text.trim();
    final price = _b2bBulkPrice == null
        ? 'थोक कीमत नहीं निकल सकी'
        : 'थोक कीमत ${_b2bBulkPrice!.round()} रुपये प्रति पीस';
    return '${name.isEmpty ? 'आपका उत्पाद' : name}। '
        'कुल ${_b2bAvailableQty ?? '-'} पीस, '
        'कम से कम ऑर्डर ${_b2bMinOrderQty ?? '-'} पीस, '
        'तैयार होने में ${_b2bProductionDays ?? '-'} दिन, '
        '$price। अगर सही है तो पक्का करें।';
  }

  String _b2bFailureMessage(B2BVoiceTurnFailure failure) {
    switch (failure) {
      case B2BVoiceTurnFailure.unauthorized:
        return 'आपका लॉग इन खत्म हो गया है। कृपया फिर से लॉग इन करें।';
      case B2BVoiceTurnFailure.forbidden:
      case B2BVoiceTurnFailure.notFound:
        return 'यह उत्पाद नहीं मिला।';
      case B2BVoiceTurnFailure.server:
        return 'सर्वर में दिक्कत आई। आपके जवाब सुरक्षित हैं, फिर से कोशिश करें।';
      case B2BVoiceTurnFailure.network:
        return 'इंटरनेट या सर्वर से जुड़ नहीं पाए। आपके जवाब सुरक्षित हैं, फिर से कोशिश करें।';
    }
  }

  // ---------------------------------------------------------------------------
  // CAMERA / GALLERY
  // ---------------------------------------------------------------------------

  Future<void> _openCameraOrGalleryPick() async {
    if (_isGeneratingProduct || _isAiProcessing || _isPublishing) return;

    // The photo area opens the device camera directly (no choice sheet).
    final result = await CameraPickerService.captureWithCamera(
      context,
      strings: _strings,
    );

    if (result == null || !mounted) return;

    // Just stage the photo. AI processing (background removal, catalogue
    // generation, and pricing) now happens only when the artisan taps
    // "Generate Product with AI" (or "Speak product details") below.
    setState(() {
      _previewImageUrl = result.imageUrl;
      _originalImageUrl = result.imageUrl;
      _hasEnhancedImage = false;
      _hasGeneratedCatalog = false;
      _isFallbackContent = false;
      _enhancedImageFilename = null;
      _catalogMetadataAttached = false;
      _previewImageCacheBuster = 0;
      _voiceTranscriptBuffer = '';
      _followUpQuestion = null;
      _followUpAttempts = 0;
      _expectingField = null;
      _capturedMaterialCost = null;
      _capturedLabourTimeHours = null;
      _capturedOtherCost = null;
      _capturedMarketPriceMin = null;
      _capturedMarketPriceMax = null;
      // A new photo starts a fresh pricing conversation — any previous
      // product's cost/market/margin data must not bleed into this one.
      _materialCost = null;
      _labourTimeHours = null;
      _labourCost = null;
      _otherCost = null;
      _marketPriceMin = null;
      _marketPriceMax = null;
      _pricingExplanation = null;
      // The previous product's material must not carry over either (the
      // catalogue only overwrites it when the AI names a material).
      _materialsController.clear();
      // ...nor its search facts: features, hashtags/keywords and origin.
      _featuresController.clear();
      _keywordsController.clear();
      _tags = [];
      _originHindi = '';
      // ...including the previous product's suggested price: back to the
      // same starting value a freshly opened screen has.
      _priceController.text = _initialPriceText;
      // A new product never inherits the previous product's B2B setup.
      _resetB2bState();
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _strings.craftPhotoCaptured(
            result.sourceDescription ?? _strings.photoSourceFallback,
          ),
        ),
        backgroundColor: AppTheme.forestGreen,
        duration: const Duration(seconds: 2),
      ),
    );

    await _ensureImageEnhanced();

    if (_titleController.text.trim().isNotEmpty) {
      await _attachStage1MetadataToImage();
    }
  }

  // ---------------------------------------------------------------------------
  // AI IMAGE ENHANCER (shared by the button flow and the voice flow so it
  // never runs twice for the same photo)
  // ---------------------------------------------------------------------------

  Future<void> _ensureImageEnhanced() async {
    if (_hasEnhancedImage || _previewImageUrl == null) return;

    if (mounted) {
      setState(() {
        _generationStatusMessage =
            _strings.enhancingPhotoStatus;
      });
    }

    try {
      final enhanceResult = await ApiService.enhanceProductImage(
        imageUrl: _previewImageUrl!,
      );

      if (!mounted) return;

      if (enhanceResult != null && enhanceResult['enhanced_url'] != null) {
        setState(() {
          _previewImageUrl = enhanceResult['enhanced_url'] as String;
          _enhancedImageFilename =
              enhanceResult['enhanced_filename']?.toString();
          _hasEnhancedImage = true;
        });
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _strings.enhancerUnavailable,
            ),
            backgroundColor: AppTheme.terracotta,
          ),
        );
      }
    } catch (_) {
      // Non-fatal: continue with the original photo.
    } finally {
      if (mounted) {
        setState(() {
          _generationStatusMessage = '';
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // STAGE 2: PHOTO INTELLIGENCE — attach the Stage 1 catalogue title (and,
  // if ever available, an origin) as descriptive metadata onto the photo
  // that's already been enhanced above.
  //
  // This runs AFTER _ensureImageEnhanced(), because the voice flow enhances
  // the photo first so Gemini can see it while generating the catalogue —
  // so the title genuinely doesn't exist yet at that point. This is a
  // separate, lightweight follow-up call (no background removal is
  // re-run); it only ever adds non-visual metadata, so it can never change
  // the product's actual appearance or invent anything about it.
  //
  // `origin` is intentionally always omitted here: Stage 1 does not
  // currently extract an origin/location field from anything the artisan
  // said, so there is no real value to send — never a fabricated one.
  // ---------------------------------------------------------------------------

  Future<void> _attachStage1MetadataToImage() async {
    if (_catalogMetadataAttached) return;
    if (!_hasEnhancedImage || _enhancedImageFilename == null) return;
    if (_previewImageUrl == null) return;

    final title = _titleController.text.trim();
    if (title.isEmpty) return;

    try {
      final result = await ApiService.enhanceProductImage(
        imageUrl: _previewImageUrl!,
        title: title,
        enhancedImageFilename: _enhancedImageFilename,
      );

      if (!mounted) return;

      if (result != null && result['enhanced_url'] != null) {
        setState(() {
          _previewImageUrl = result['enhanced_url'] as String;
          _enhancedImageFilename = result['enhanced_filename']?.toString();
          _catalogMetadataAttached = true;
          // Stage 2B just overwrote the same filename in place — bump this
          // so the preview Image.network re-fetches instead of reusing the
          // pre-header bytes it already cached for that identical URL.
          _previewImageCacheBuster++;
        });
      }
    } catch (_) {
      // Non-fatal: the enhanced image (without this metadata) is still
      // shown and used exactly as before; nothing else is affected.
    }
  }

  /// Resolves `_previewImageUrl` for display, appending a cache-busting
  /// query param when Stage 2B has updated the image in place (see
  /// `_previewImageCacheBuster`) — otherwise identical to
  /// `ApiService.resolveImageUrl(url)`. Display only: never used for the
  /// URL sent to the backend, so it can't affect any request/response.
  String _cacheBustedPreviewImageUrl(String url) {
    final resolved = ApiService.resolveImageUrl(url);
    if (_previewImageCacheBuster == 0) return resolved;
    final separator = resolved.contains('?') ? '&' : '?';
    return '$resolved${separator}v=$_previewImageCacheBuster';
  }

  // ---------------------------------------------------------------------------
  // APPLY AI CATALOGUE RESULT (shared by the button flow and the voice flow)
  // ---------------------------------------------------------------------------

  void _applyGeneratedCatalog(Map<String, dynamic> catalogResult) {
    setState(() {
      // ------------------------------------------------------------
      // AUTOMATIC POPULATION OF EXISTING FORM FIELDS FROM AI JSON
      // ------------------------------------------------------------

      final productName = catalogResult['product_name']?.toString();
      if (productName != null && productName.isNotEmpty) {
        _titleController.text = productName;
      }

      final description = catalogResult['english_description']?.toString() ??
          catalogResult['description']?.toString();
      if (description != null && description.isNotEmpty) {
        _descController.text = description;
      }

      final materials = catalogResult['materials']?.toString();
      if (materials != null && materials.isNotEmpty) {
        _materialsController.text = materials;
      }

      final craftType = catalogResult['craft_type']?.toString();
      if (craftType != null && craftType.isNotEmpty) {
        _craftTypeController.text = craftType;
      }

      final features = catalogResult['features'];
      if (features is List && features.isNotEmpty) {
        _featuresController.text =
            features.map((e) => e.toString()).join(', ');
      }

      final keywords = catalogResult['keywords'];
      if (keywords is List && keywords.isNotEmpty) {
        final keywordStrings = keywords.map((e) => e.toString()).toList();
        _keywordsController.text = keywordStrings.join(', ');
        _tags = keywordStrings;
      }

      final hindiDescription = catalogResult['hindi_description']?.toString();
      if (hindiDescription != null && hindiDescription.isNotEmpty) {
        _hindiDescController.text = hindiDescription;
      }

      // Dynamic Pricing Assistant output.
      final suggestedPrice = catalogResult['suggested_price'];
      if (suggestedPrice is num && suggestedPrice > 0) {
        _priceController.text = suggestedPrice.round().toString();
      }

      _hasGeneratedCatalog = true;

      // The backend marks every response with where it actually came from:
      // "gemini_ai" for a real Gemini call, anything else (e.g.
      // "kala_gemini_engine") for its offline fallback. Surface this clearly
      // instead of silently presenting fallback example content as if it
      // were generated from the actual photo/voice input.
      _isFallbackContent = catalogResult['source']?.toString() != 'groq_ai';
    });

    if (_isFallbackContent) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            '⚠️ AI service unavailable — showing example content, not '
            'based on your photo/voice. Check GEMINI_API_KEY on the backend.',
          ),
          backgroundColor: AppTheme.terracotta,
          duration: Duration(seconds: 5),
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // APPLY STAGE-1 VOICE-ONLY CATALOGUE (green mic only)
  //
  // Populates title/description/materials/features/hashtags/category/
  // suggested_price from what was actually said — deliberately does NOT
  // touch craft type/Hindi description, which are outside STAGE 1's scope
  // and are left exactly as they already were. Reuses the same existing
  // controllers/UI as the typed-text flow — no second catalogue form.
  // ---------------------------------------------------------------------------

  /// [pricingOnly]: a reply whose cost answer the backend accepted while the
  /// AI was unavailable — only the pricing state below is taken from it; the
  /// catalogue text, category, origin and fallback state stay as they are.
  void _applyVoiceOnlyCatalog(Map<String, dynamic> catalogResult, {bool pricingOnly = false}) {
    setState(() {
      if (!pricingOnly) {
      final title = catalogResult['product_name']?.toString();
      if (title != null && title.isNotEmpty) {
        _titleController.text = title;
      }

      // In STAGE 1 this is the catalogue written in the artisan's own
      // spoken language — never translated to English/Hindi here.
      final description = catalogResult['description']?.toString() ??
          catalogResult['english_description']?.toString();
      if (description != null && description.isNotEmpty) {
        _descController.text = description;
      }

      // Only set when the artisan actually named a material — an empty
      // string from the backend means "not stated", so the existing field
      // content is left untouched rather than being blanked out.
      final materials = catalogResult['materials']?.toString();
      if (materials != null && materials.isNotEmpty) {
        _materialsController.text = materials;
      }

      final features = catalogResult['features'];
      if (features is List && features.isNotEmpty) {
        _featuresController.text =
            features.map((e) => e.toString()).join(', ');
      }

      final keywords = catalogResult['keywords'];
      if (keywords is List && keywords.isNotEmpty) {
        final keywordStrings = keywords.map((e) => e.toString()).toList();
        _keywordsController.text = keywordStrings.join(', ');
        _tags = keywordStrings;
      }

      // The backend already safely maps this onto one of the existing
      // dropdown categories (or falls back to whatever was already
      // selected) — this is a defensive second check on the client side.
      final category = catalogResult['category']?.toString();
      if (category != null && _categoryOptions.contains(category)) {
        _selectedCategory = category;
      }

      // Only updated when a real place was actually mentioned this turn —
      // a later turn (e.g. answering a follow-up price question) that
      // doesn't repeat the place must not erase what was already captured.
      final origin = catalogResult['origin']?.toString();
      if (origin != null && origin.isNotEmpty) {
        _originHindi = origin;
      }
      }

      // Echoed back on the NEXT call so the backend can attribute a bare
      // short answer to the specific field it just asked about, instead of
      // re-guessing from scratch whether it's a new standalone selling
      // price (see CatalogGenerationRequest.expecting_field docs).
      _expectingField = catalogResult['expecting_field']?.toString();

      // Ratchet each cost fact forward the instant it individually becomes
      // known — regardless of needs_more_info — so it can be echoed back
      // to the backend on the NEXT call as known_*. This is separate from
      // _materialCost/_labourTimeHours/_otherCost below (which only update
      // once the WHOLE Q&A completes, so the four pricing boxes never
      // show a partial answer) — this state exists purely to make the
      // conversation's progress durable across turns.
      final capturedMaterial = catalogResult['raw_material_cost'];
      if (capturedMaterial is num) _capturedMaterialCost = capturedMaterial.toDouble();
      final capturedLabourHours = catalogResult['labour_time_hours'];
      if (capturedLabourHours is num) {
        _capturedLabourTimeHours = capturedLabourHours.toDouble();
      }
      final capturedOther = catalogResult['other_cost'];
      if (capturedOther is num) _capturedOtherCost = capturedOther.toDouble();
      // Only a real AI estimate is remembered (never a fallback reply's).
      final capturedMarketMin = catalogResult['market_price_min'];
      final capturedMarketMax = catalogResult['market_price_max'];
      if (catalogResult['source']?.toString() == 'groq_ai' &&
          capturedMarketMin is num &&
          capturedMarketMax is num) {
        _capturedMarketPriceMin = capturedMarketMin.toDouble();
        _capturedMarketPriceMax = capturedMarketMax.toDouble();
      }

      // AI Dynamic Pricing Assistant: only capture the cost/market/price
      // breakdown — and only ever move the editable price field's value —
      // once the voice Q&A has genuinely completed (needs_more_info false).
      // While it's still true (mid-conversation, e.g. only the material
      // cost has been answered so far), leave everything as-is so the
      // pricing section never shows a fabricated/partial value and the
      // artisan's still-in-progress answers can't get overwritten.
      if (catalogResult['needs_more_info'] != true) {
        final materialCost = catalogResult['raw_material_cost'];
        final labourTimeHours = catalogResult['labour_time_hours'];
        final labourCost = catalogResult['labour_cost'];
        final otherCost = catalogResult['other_cost'];
        final marketMin = catalogResult['market_price_min'];
        final marketMax = catalogResult['market_price_max'];

        if (materialCost is num) {
          _materialCost = materialCost.toDouble();
          _labourTimeHours =
              labourTimeHours is num ? labourTimeHours.toDouble() : null;
          _labourCost = labourCost is num ? labourCost.toDouble() : null;
          _otherCost = otherCost is num ? otherCost.toDouble() : null;
          _marketPriceMin = marketMin is num ? marketMin.toDouble() : null;
          _marketPriceMax = marketMax is num ? marketMax.toDouble() : null;
        }

        // Either a real cost breakdown was just captured above, or the
        // artisan explicitly stated their own selling price up front (in
        // which case raw_material_cost/etc. stay null and the SUGGESTED
        // PRICE RULE on the backend returns exactly that stated number,
        // unadjusted) — either way, this is real, non-fabricated pricing
        // data, safe to seed into the always-present SUGGESTED PRICE field.
        final suggestedPrice = catalogResult['suggested_price'];
        if (suggestedPrice is num && suggestedPrice > 0) {
          _priceController.text = suggestedPrice.round().toString();
        }

        // Why that price was suggested (+ any warning) — display-only, it
        // never changes the price above. Captured for every completion,
        // including an artisan-stated price with no cost breakdown.
        _pricingExplanation = PricingExplanation.fromCatalogResponse(catalogResult);
      }

      if (!pricingOnly) {
        _hasGeneratedCatalog = true;
        _isFallbackContent = catalogResult['source']?.toString() != 'groq_ai';
      }
    });

    if (!pricingOnly && _isFallbackContent) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.voiceFallbackWarning,
          ),
          backgroundColor: AppTheme.terracotta,
          duration: const Duration(seconds: 5),
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // GENERATE PRODUCT WITH AI
  // (1) AI Image Enhancer -> (2) AI Catalogue Generator -> (3) Dynamic Pricing
  // ---------------------------------------------------------------------------

  Future<void> _generateProductWithAi() async {
    if (_isGeneratingProduct || _isPublishing) return;

    if (_previewImageUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add a product photo first.'),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    final basicInfo = _basicInfoController.text.trim();

    if (basicInfo.isEmpty && _voiceTranscriptBuffer.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please enter some basic product/material information, or tap '
            '"Speak product details" first.',
          ),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    setState(() {
      _isGeneratingProduct = true;
      _generationStatusMessage =
          'Step 1/2: Removing background & creating a studio-quality photo...';
    });

    try {
      // ------------------------------------------------------------
      // STEP 1: AI IMAGE ENHANCER (background removal + studio finish)
      // ------------------------------------------------------------

      await _ensureImageEnhanced();

      // ------------------------------------------------------------
      // STEP 2: AI CATALOGUE GENERATOR + DYNAMIC PRICING ASSISTANT
      // ------------------------------------------------------------

      if (!mounted) return;

      setState(() {
        _generationStatusMessage =
            'Step 2/2: Writing product details & suggesting a fair price...';
      });

      final estimatedCost = double.tryParse(
        _estimatedCostController.text.trim(),
      );

      final catalogResult = await ApiService.generateProductCatalog(
        category: _selectedCategory ?? '',
        basicInfo: basicInfo,
        craftType: _craftTypeController.text.trim().isNotEmpty
            ? _craftTypeController.text.trim()
            : null,
        estimatedCost: estimatedCost,
        voiceTranscript:
            _voiceTranscriptBuffer.isNotEmpty ? _voiceTranscriptBuffer : null,
        voiceLanguage: _bhashiniLanguageCode(_selectedLanguage),
        enhancedImageFilename: _enhancedImageFilename,
      );

      if (!mounted) return;

      if (catalogResult != null) {
        _applyGeneratedCatalog(catalogResult);

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              '✨ Product generated! Review the details below before publishing.',
            ),
            backgroundColor: AppTheme.forestGreen,
            duration: Duration(seconds: 3),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'The AI could not generate product details this time. '
              'Please check your connection and tap "Generate Product with AI" again.',
            ),
            backgroundColor: AppTheme.terracotta,
            duration: Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_friendlyErrorMessage(e)),
          backgroundColor: AppTheme.terracotta,
          duration: const Duration(seconds: 4),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isGeneratingProduct = false;
          _generationStatusMessage = '';
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // FRIENDLY ERROR MESSAGES
  // ---------------------------------------------------------------------------

  String _friendlyErrorMessage(Object error) {
    final message = error.toString().toLowerCase();

    if (message.contains('timeout') || message.contains('timed out')) {
      return _strings.errorAiTimeout;
    }

    if (message.contains('socketexception') ||
        message.contains('failed host lookup') ||
        message.contains('connection refused') ||
        message.contains('network is unreachable')) {
      return _strings.errorServerUnreachable;
    }

    return _strings.errorGeneric;
  }

  // ---------------------------------------------------------------------------
  // PUBLISH PRODUCT (existing product creation API/DB — unchanged)
  // ---------------------------------------------------------------------------

  Future<void> _publishProduct() async {
    if (_isPublishing) return;

    final appState = Provider.of<AppState>(
      context,
      listen: false,
    );

    final title = _titleController.text.trim();
    final description = _descController.text.trim();
    final price =
        double.tryParse(_priceController.text.trim());

    // A real captured/selected photo is required — there is no stock
    // fallback image any more.
    final previewImageUrl = _previewImageUrl;
    if (previewImageUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.addPhotoFirst),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterProductTitle),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    if (description.isEmpty) {
      _moreInfoOpen.value = true; // the description lives in और जानकारी
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterProductDescription),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    if (price == null || price <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterValidPrice),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    final category = _selectedCategory;
    if (category == null) {
      _moreInfoOpen.value = true; // the category lives in और जानकारी
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.selectProductCategory),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    // Optional B2B listing for THIS product, snapshotted now from the
    // confirmed B2B setup (null when B2B is off). A started-but-unconfirmed
    // setup is never silently dropped or silently published.
    final b2bDraft = _b2bDraftForPublish();
    if (_b2bEnabled && b2bDraft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'थोक बिक्री (B2B) पहले "ठीक है, पक्का करें" से पक्की करें या '
            '"रद्द करें" दबाएँ — फिर प्रकाशित करें।',
          ),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    setState(() {
      _isPublishing = true;
    });

    // The AI-generated title/description are written in Hindi (the only
    // artisan-facing language today). The artisan's own editing screen
    // keeps showing that Hindi text untouched throughout — only the values
    // actually PUBLISHED to the customer-facing catalogue are translated
    // to English here, via the existing real BHASHINI translation
    // endpoint. Each falls back to its original Hindi text on any
    // translation failure, so a translation hiccup never blocks
    // publishing with broken/empty data.
    final englishTitle =
        await ApiService.bhashiniTranslate(text: title) ?? title;
    final englishDescription =
        await ApiService.bhashiniTranslate(text: description) ?? description;
    // Only translate/attach a place if the artisan actually mentioned one —
    // never invented, never a hardcoded default.
    final englishOrigin = _originHindi.isNotEmpty
        ? (await ApiService.bhashiniTranslate(text: _originHindi) ??
            _originHindi)
        : null;
    // The material gets its own craft-aware translation ("प्राकृतिक मिट्टी"
    // -> "Natural Clay", not Bhashini's "Natural Soil"); null when the
    // artisan/AI named none, and the original words if translation fails.
    final englishMaterial =
        await MaterialTranslator.toEnglish(_materialsController.text);
    // Internal search-only facts: the REAL origin (reusing the English
    // translation above — the visible "Made in" state is unchanged) and the
    // features as generated/edited. Never invented; null when there are none.
    final searchMetadata = SearchMetadata.build(
      origin: englishOrigin,
      featuresText: _featuresController.text,
    );

    // The Stage 2B marketplace image already has the Hindi title baked
    // directly into its pixels (drawn during the voice/photo flow, before
    // this button was ever tapped) — translating the text fields above
    // cannot change that. Re-composite ONLY the header, in English (title
    // + place, when one was mentioned), onto the exact same already-
    // enhanced photo: reuses the exact same enhance-image call the voice
    // flow already makes, targeting the same enhanced_image_filename. The
    // backend detects the existing header, strips it, and redraws a single
    // new one — the underlying product photo pixels are untouched (no
    // Stage 2A/rembg re-run). Falls back to the original (Hindi-headered)
    // image on any failure, so a hiccup here never blocks publishing. This
    // only affects the PUBLISHED product; the artisan's own on-screen
    // preview/state is intentionally left alone (no setState), so nothing
    // appears to change before publishing.
    var publishedImageUrl = previewImageUrl;
    if (_hasEnhancedImage &&
        _enhancedImageFilename != null &&
        _previewImageUrl != null &&
        englishTitle.isNotEmpty) {
      final recomposited = await ApiService.enhanceProductImage(
        imageUrl: _previewImageUrl!,
        title: englishTitle,
        origin: englishOrigin,
        enhancedImageFilename: _enhancedImageFilename,
      );
      if (recomposited != null && recomposited['enhanced_url'] != null) {
        publishedImageUrl = recomposited['enhanced_url'] as String;
      }
    }

    final currentUser = appState.currentUser;

    final newProduct = ProductModel(
      id: DateTime.now().millisecondsSinceEpoch,
      name: englishTitle,
      description: englishDescription,
      price: price,
      category: category,
      stock: 15,
      state: 'Rajasthan',
      sellerId: currentUser?.id ?? 1,
      sellerName: currentUser?.name ?? 'Artisan',
      sellerTitle: 'Artisan',
      sellerLocation: 'Rajasthan',
      // The re-composited (English header) marketplace image when
      // available, otherwise whatever the artisan's preview already was.
      imageUrl: publishedImageUrl,
      tags: _tags,
      material: englishMaterial,
      madeIn: 'Rajasthan',
    );

    try {
      debugPrint(
        '🟢 Publishing product: ${newProduct.name}',
      );

      final createdProduct = await appState.publishProduct(
        newProduct,
        searchMetadata: searchMetadata,
      );

      debugPrint(
        '🟢 publishProduct completed successfully',
      );

      // Geotag UI demo: the added location travels to the customer product
      // page in memory only (nothing is sent to the backend).
      final demoLocation = _demoLocation;
      if (demoLocation != null) {
        appState.setDemoCraftedIn(createdProduct.id, demoLocation);
      }

      // The product now exists. Only if B2B was confirmed, attach its
      // listing to THIS product id — a separate step that can fail on its
      // own without ever un-publishing (or re-creating) the product.
      B2BPublishResult? b2bResult;
      if (b2bDraft != null) {
        b2bResult = await _createB2bListingSafely(createdProduct.id, b2bDraft);
      }

      if (!mounted) return;

      // Stop the spinner immediately after the publish operation completes.
      setState(() {
        _isPublishing = false;
      });

      var b2bRetrying = false;

      if (!(b2bResult?.canRetry ?? false)) {
        // Fully published (with its B2B listing, if one was set up): the
        // green success screen, which closes itself after 5 seconds. The
        // B2B product refresh runs meanwhile (it never throws).
        final refreshing = b2bResult?.succeeded == true
            ? appState.refreshProduct(createdProduct.id)
            : Future<void>.value();
        await Navigator.of(context).push(PublishSuccessScreen.route());
        await refreshing;
      } else {
      // The B2B listing could not be attached: the existing dialog, with its
      // warning and Retry B2B, so the wholesale setup is not silently lost.
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          return StatefulBuilder(builder: (dialogContext, setDialogState) {
          // Retry re-attempts ONLY the B2B listing for the product that was
          // already created — it never calls product creation again.
          Future<void> retryB2b() async {
            setDialogState(() => b2bRetrying = true);
            final retried = await _createB2bListingSafely(createdProduct.id, b2bDraft!);
            if (!dialogContext.mounted) return;
            setDialogState(() {
              b2bResult = retried;
              b2bRetrying = false;
            });
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Row(
              children: [
                const Icon(
                  Icons.check_circle,
                  color: AppTheme.forestGreen,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _strings.craftPublished,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _strings.craftNowLive(newProduct.name),
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                // AI Dynamic Pricing Assistant summary — only shown when
                // the backend actually calculated a total cost.
                if (_totalCost != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.sageGreen,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildPriceAssistantRow(
                          _strings.publishedYourCost,
                          '₹${_totalCost!.round()}',
                        ),
                        if (_marketPriceMin != null &&
                            _marketPriceMax != null) ...[
                          const SizedBox(height: 6),
                          _buildPriceAssistantRow(
                            _strings.publishedMarketRange,
                            '₹${_marketPriceMin!.round()} – ₹${_marketPriceMax!.round()}',
                          ),
                        ],
                        const SizedBox(height: 6),
                        _buildPriceAssistantRow(
                          _strings.publishedFinalPrice,
                          '₹${price.round()}',
                        ),
                        const SizedBox(height: 6),
                        _buildPriceAssistantRow(
                          _strings.publishedEstimatedMargin,
                          '₹${(price - _totalCost!).round()}',
                          valueColor: (price - _totalCost!) >= 0
                              ? AppTheme.forestGreen
                              : AppTheme.terracotta,
                        ),
                      ],
                    ),
                  ),
                ],
                // Only when B2B was confirmed for this product.
                if (b2bDraft != null) ...[
                  const SizedBox(height: 16),
                  _buildB2bPublishSection(b2bDraft, b2bResult, b2bRetrying),
                ],
              ],
            ),
            actions: [
              if (b2bResult != null && b2bResult!.canRetry)
                OutlinedButton.icon(
                  onPressed: b2bRetrying ? null : retryB2b,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: const Text('Retry B2B'),
                ),
              ElevatedButton(
                onPressed: b2bRetrying
                    ? null
                    : () {
                        Navigator.of(dialogContext).pop();
                      },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.forestGreen,
                  foregroundColor: Colors.white,
                ),
                child: Text(_strings.backToWorkshop),
              ),
            ],
          );
          });
        },
      );

      // The B2B listing was attached AFTER the product was created and
      // stored in AppState (without it): re-read that one product so the
      // customer view shows its B2B card in this session too.
      if (b2bResult?.succeeded == true) {
        await appState.refreshProduct(createdProduct.id);
      }
      }

      if (!mounted) return;

      // Publishing (and any B2B attempt) is finished: the next product must
      // not inherit this product's B2B setup.
      setState(_resetB2bState);

      // Return to the artisan workshop after successful publishing.
      Navigator.of(context).pop();
    } catch (e, stackTrace) {
      debugPrint(
        '🔴 Product publishing failed: $e',
      );
      debugPrint(
        '$stackTrace',
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.unableToPublish(_friendlyErrorMessage(e)),
          ),
          backgroundColor: AppTheme.terracotta,
          duration: const Duration(seconds: 5),
        ),
      );
    } finally {
      // This is the important part:
      // the loading spinner can never remain stuck because of an exception.
      if (mounted) {
        setState(() {
          _isPublishing = false;
        });
      }
    }
  }

  // ---------------------------------------------------------------------------
  // BEFORE / AFTER THUMBNAIL (demo helper)
  // ---------------------------------------------------------------------------

  Widget _buildLabeledThumbnail({
    required String label,
    required String imageUrl,
    Color labelColor = AppTheme.textMuted,
  }) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
            color: labelColor,
          ),
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            ApiService.resolveImageUrl(imageUrl),
            height: 90,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => Container(
              height: 90,
              color: AppTheme.surfaceWarm,
              child: const Icon(
                Icons.image_not_supported_outlined,
                color: AppTheme.textMuted,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPriceAssistantRow(
    String label,
    String value, {
    Color valueColor = AppTheme.textDark,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textMuted,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }

  /// One of the four AI Dynamic Pricing Assistant fields (YOUR COST, MARKET
  /// RANGE, SUGGESTED PRICE, ESTIMATED MARGIN) — styled identically to every
  /// other catalogue field on this form (muted caps label above a bordered
  /// white box). These four fields always exist on the form from the start;
  /// only their inner content (placeholder vs. real data) changes.
  Widget _buildPricingField({
    required String label,
    required Widget child,
    String? highlightId,
  }) {
    final box = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: 14,
        vertical: 12,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: child,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppTheme.textMuted,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 6),
        if (highlightId == null)
          box
        else
          NarrationHighlightTarget(
            id: highlightId,
            borderRadius: const BorderRadius.all(Radius.circular(14)),
            child: box,
          ),
      ],
    );
  }

  /// What the speaker reads for this screen: the workflow plus whatever the
  /// form currently shows (the same state that renders it). Read-only.
  List<NarrationSegment> _pageNarrationSegments() {
    final title = _titleController.text.trim();
    final price = _priceController.text.trim();
    final category = _selectedCategory;
    final margin = _estimatedMargin;
    return ArtisanNarration.createWithAiSegments(
      hasPhoto: _previewImageUrl != null,
      productTitle: title.isEmpty ? null : title,
      categoryLabel:
          category == null ? null : ArtisanStrings.hi.categoryLabel(category),
      followUpQuestion: _followUpQuestion,
      showsMarketplaceOptions: _marketplaceOptionsVisible,
      pricing: NarrationPricing(
        totalCost: (_materialCost != null && _totalCost != null)
            ? _totalCost!.round().toString()
            : null,
        marketMin: (_marketPriceMin != null && _marketPriceMax != null)
            ? _marketPriceMin!.round().toString()
            : null,
        marketMax: (_marketPriceMin != null && _marketPriceMax != null)
            ? _marketPriceMax!.round().toString()
            : null,
        suggestedPrice:
            (_followUpQuestion == null && price.isNotEmpty) ? price : null,
        margin: margin?.round(),
      ),
    );
  }

  /// Shown inside a pricing field before the AI has anything real to show
  /// there yet — never a fabricated ₹0 or blank-looking box.
  Widget _buildPricingPlaceholder() {
    return Text(
      _strings.pricingWaiting,
      style: const TextStyle(
        fontSize: 13,
        fontStyle: FontStyle.italic,
        color: AppTheme.textLight,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // BUILD
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    _strings = ArtisanStrings.of(context);

    // The mic stays enabled while actively recording (so a second tap can
    // stop it), but is disabled during every other busy state.
    final bool voiceBusy = _isGeneratingProduct ||
        _isPublishing ||
        _isSpeaking ||
        (_isAiProcessing && !_isRecordingVoice);
    // During the B2B voice setup, answers are given with the B2B card's own
    // mic, so the catalogue/pricing mic stays off.
    final bool micDisabled = voiceBusy || _b2bVoiceMode;

    return Scaffold(
      body: DecorativeBackground(
        child: Column(
          children: [
            // -----------------------------------------------------------------
            // TOP BAR
            // -----------------------------------------------------------------

            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 10,
              ),
              child: Row(
                mainAxisAlignment:
                    MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.arrow_back_ios_new,
                      size: 20,
                    ),
                    onPressed: _isPublishing
                        ? null
                        : () => Navigator.of(context).pop(),
                  ),
                  NarrationHighlightTarget(
                    id: NarrationTargets.speaker,
                    shape: BoxShape.circle,
                    child: NarrationSpeakerButton(
                      segments: _pageNarrationSegments,
                      tooltip: _strings.reviewAndPublishTooltip,
                      // Never over (or into) the screen's own mic / spoken
                      // AI questions.
                      enabled: !_isRecordingVoice && !_isSpeaking,
                      size: 34,
                      glowColor: AppTheme.forestGreen,
                    ),
                  ),
                ],
              ),
            ),

            // -----------------------------------------------------------------
            // SCROLLABLE FORM
            // -----------------------------------------------------------------

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                ),
                child: Column(
                  crossAxisAlignment:
                      CrossAxisAlignment.start,
                  children: [
                    // ---------------------------------------------------------
                    // STEP 1: MEDIA UPLOAD
                    // ---------------------------------------------------------

                    NarrationHighlightTarget(
                      id: NarrationTargets.photo,
                      borderRadius: const BorderRadius.all(Radius.circular(20)),
                      child: GestureDetector(
                      onTap: _openCameraOrGalleryPick,
                      child: Container(
                        width: double.infinity,
                        height: 150,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFAF7F2),
                          borderRadius:
                              BorderRadius.circular(20),
                          border: Border.all(
                            color: const Color(0xFFDE9E87),
                            width: 1.5,
                            strokeAlign:
                                BorderSide.strokeAlignInside,
                          ),
                        ),
                        child: _isUploadingMedia
                            ? const Center(
                                child:
                                    CircularProgressIndicator(
                                  color:
                                      AppTheme.terracotta,
                                ),
                              )
                            : _previewImageUrl != null
                                ? Stack(
                                    children: [
                                      ClipRRect(
                                        borderRadius:
                                            BorderRadius.circular(
                                          18,
                                        ),
                                        child: Image.network(
                                          _cacheBustedPreviewImageUrl(
                                            _previewImageUrl!,
                                          ),
                                          width: double.infinity,
                                          height: double.infinity,
                                          fit: BoxFit.cover,
                                          alignment: Alignment.topCenter,
                                          errorBuilder: (
                                            context,
                                            error,
                                            stackTrace,
                                          ) {
                                            return Container(
                                              color: AppTheme
                                                  .surfaceWarm,
                                              child:
                                                  const Center(
                                                child: Icon(
                                                  Icons
                                                      .camera_alt,
                                                  color: AppTheme
                                                      .textMuted,
                                                  size: 36,
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      Container(
                                        decoration:
                                            BoxDecoration(
                                          borderRadius:
                                              BorderRadius
                                                  .circular(18),
                                          color: Colors.black
                                              .withValues(
                                            alpha: 0.25,
                                          ),
                                        ),
                                      ),
                                      // Icon-only "change photo" badge.
                                      Center(
                                        child: Container(
                                          key: const Key(
                                            'upload-change-photo',
                                          ),
                                          padding:
                                              const EdgeInsets.all(10),
                                          decoration:
                                              BoxDecoration(
                                            color: Colors.white
                                                .withValues(
                                              alpha: 0.9,
                                            ),
                                            shape: BoxShape.circle,
                                          ),
                                          child: const Icon(
                                            Icons.camera_alt,
                                            size: 22,
                                            color: AppTheme.textDark,
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                // No photo yet: a prominent camera icon only.
                                : Center(
                                    child: Icon(
                                      Icons.camera_alt,
                                      key: const Key('upload-empty-camera'),
                                      size: 64,
                                      color: AppTheme.terracotta,
                                      semanticLabel: _strings.addProductPhotoSemantics,
                                    ),
                                  ),
                      ),
                    ),
                    ),

                    const SizedBox(height: 20),

                    // ---------------------------------------------------------
                    // LOADING STATUS (which AI step is currently running)
                    // ---------------------------------------------------------

                    if (_isGeneratingProduct &&
                        _generationStatusMessage.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.mustardGold,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _generationStatusMessage,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // ---------------------------------------------------------
                    // BEFORE → AFTER (demo proof of AI image enhancement)
                    // ---------------------------------------------------------

                    if (_hasEnhancedImage && _originalImageUrl != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.auto_fix_high,
                                  size: 16,
                                  color: AppTheme.forestGreen,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _strings.enhancerResultTitle,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildLabeledThumbnail(
                                    label: _strings.enhancerBefore,
                                    imageUrl: _originalImageUrl!,
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: 6,
                                  ),
                                  child: Icon(
                                    Icons.arrow_forward,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                                Expanded(
                                  child: _buildLabeledThumbnail(
                                    label: _strings.enhancerAfter,
                                    imageUrl: _previewImageUrl!,
                                    labelColor: AppTheme.forestGreen,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // ---------------------------------------------------------
                    // STEP 4-5: VOICE + LANGUAGE (multilingual voice input,
                    // combined with image + typed info; also used for the
                    // AI's conversational cost follow-up)
                    // ---------------------------------------------------------

                    NarrationHighlightTarget(
                      id: NarrationTargets.speakDetails,
                      borderRadius: const BorderRadius.all(Radius.circular(22)),
                      child: SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: ElevatedButton.icon(
                        onPressed: micDisabled ? null : _triggerVoiceInput,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isRecordingVoice
                              ? AppTheme.terracotta
                              : (_isSpeaking || _isAiProcessing)
                                  ? AppTheme.mustardGold
                                  : AppTheme.forestGreen,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              AppTheme.forestGreen.withValues(alpha: 0.5),
                          disabledForegroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(22),
                          ),
                          elevation: 0,
                        ),
                        icon: Icon(
                          _isRecordingVoice
                              ? Icons.mic
                              : _isSpeaking
                                  ? Icons.volume_up
                                  : _isAiProcessing
                                      ? Icons.hourglass_top
                                      : Icons.mic_none,
                          size: 20,
                        ),
                        label: Text(
                          _isRecordingVoice
                              ? _strings.micListeningTapToStop
                              : _isSpeaking
                                  ? _strings.micAiAsking
                                  : _isAiProcessing
                                      ? _strings.micProcessing
                                      : _strings.speakProductDetails,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ),
                    ),

                    // ---------------------------------------------------------
                    // AI CONVERSATIONAL FOLLOW-UP QUESTION (e.g. asking for
                    // labour cost) — shown as text as well as spoken aloud.
                    // ---------------------------------------------------------

                    if (_followUpQuestion != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppTheme.mustardGold.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.record_voice_over,
                              size: 16,
                              color: AppTheme.mustardGold,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _followUpQuestion!,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textDark,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 20),

                    // ---------------------------------------------------------
                    // AI STATUS (no heading): working spinner, or whether the
                    // details below are AI-generated / example content.
                    // ---------------------------------------------------------

                    if (_isAiProcessing || _isGeneratingProduct || _hasGeneratedCatalog) ...[
                    Row(
                      children: [
                        if (_isAiProcessing || _isGeneratingProduct) ...[
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child:
                                CircularProgressIndicator(
                              strokeWidth: 2,
                              color:
                                  AppTheme.mustardGold,
                            ),
                          ),
                        ] else if (_hasGeneratedCatalog && _isFallbackContent) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.terracotta
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  size: 12,
                                  color: AppTheme.terracotta,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _strings.exampleContentBadge,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.terracotta,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ] else if (_hasGeneratedCatalog) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.forestGreen
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_circle,
                                  size: 12,
                                  color: AppTheme.forestGreen,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _strings.aiGeneratedBadge,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.forestGreen,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),

                    const SizedBox(height: 14),
                    ],

                    // ---------------------------------------------------------
                    // TITLE
                    // ---------------------------------------------------------

                    Text(
                      _strings.productTitleLabel,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textDark,
                      ),
                    ),

                    const SizedBox(height: 6),

                    NarrationHighlightTarget(
                      id: NarrationTargets.title,
                      child: TextField(
                        controller: _titleController,
                        enabled: !_isPublishing,
                        decoration: const InputDecoration(),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ---------------------------------------------------------
                    // और जानकारी (MORE DETAILS): every secondary field, in a
                    // bar that rolls open on tap, while the narration talks
                    // about one of them, or when publishing needs one.
                    // ---------------------------------------------------------

                    NarrationRollPanel(
                      key: const Key('more-info-panel'),
                      openByHand: _moreInfoOpen,
                      narrates: _moreInfoTargets.contains,
                      collapsed: (toggle) => RollPanelBar(
                        icon: Icons.tune_rounded,
                        title: _strings.moreInfo,
                        onTap: toggle,
                      ),
                      expanded: (toggle) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                    RollPanelBar(
                      icon: Icons.tune_rounded,
                      title: _strings.moreInfo,
                      onTap: toggle,
                      open: true,
                    ),

                    const SizedBox(height: 14),

                    // ---------------------------------------------------------
                    // DESCRIPTION
                    // ---------------------------------------------------------

                    Text(
                      _strings.descriptionLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),

                    const SizedBox(height: 6),

                    NarrationHighlightTarget(
                      id: NarrationTargets.description,
                      child: TextField(
                        controller: _descController,
                        enabled: !_isPublishing,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText:
                              _strings.descriptionHint,
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ---------------------------------------------------------
                    // TAGS
                    // ---------------------------------------------------------

                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: _tags.map((tag) {
                        return Container(
                          padding:
                              const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF88A932),
                            borderRadius:
                                BorderRadius.circular(16),
                          ),
                          child: Text(
                            tag,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight:
                                  FontWeight.w600,
                            ),
                          ),
                        );
                      }).toList(),
                    ),

                    const SizedBox(height: 18),

                    // ---------------------------------------------------------
                    // MATERIALS
                    // ---------------------------------------------------------

                    Text(
                      _strings.materialsLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),

                    const SizedBox(height: 6),

                    NarrationHighlightTarget(
                      id: NarrationTargets.materials,
                      child: TextField(
                        controller: _materialsController,
                        enabled: !_isPublishing,
                        decoration: InputDecoration(
                          hintText: _strings.materialsHint,
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ---------------------------------------------------------
                    // FEATURES
                    // ---------------------------------------------------------

                    Text(
                      _strings.featuresLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),

                    const SizedBox(height: 6),

                    TextField(
                      controller: _featuresController,
                      enabled: !_isPublishing,
                      maxLines: 2,
                      decoration: InputDecoration(
                        hintText:
                            _strings.featuresHint,
                      ),
                    ),

                    const SizedBox(height: 14),

                    // ---------------------------------------------------------
                    // SEO / SEARCH KEYWORDS
                    // ---------------------------------------------------------

                    Text(
                      _strings.keywordsLabel,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),

                    const SizedBox(height: 6),

                    TextField(
                      controller: _keywordsController,
                      enabled: !_isPublishing,
                      maxLines: 2,
                      onChanged: (value) {
                        setState(() {
                          _tags = value
                              .split(',')
                              .map((e) => e.trim())
                              .where((e) => e.isNotEmpty)
                              .toList();
                        });
                      },
                      decoration: InputDecoration(
                        hintText: _strings.keywordsHint,
                      ),
                    ),

                    const SizedBox(height: 18),

                    // ---------------------------------------------------------
                    // CATEGORY (full width)
                    // ---------------------------------------------------------

                    NarrationHighlightTarget(
                      id: NarrationTargets.category,
                      child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _strings.categoryLabelHeading,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textMuted,
                            letterSpacing: 0.5,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.borderLight,
                            ),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _selectedCategory,
                              isExpanded: true,
                              hint: Text(
                                _strings.selectCategoryHint,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: AppTheme.textLight,
                                ),
                              ),
                              items: _categoryOptions
                                  .map(
                                    (category) => DropdownMenuItem(
                                      value: category,
                                      child: Text(
                                        _strings.categoryLabel(category),
                                        style: const TextStyle(
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _isPublishing
                                  ? null
                                  : (val) {
                                      if (val != null) {
                                        setState(
                                          () => _selectedCategory = val,
                                        );
                                      }
                                    },
                            ),
                          ),
                        ),
                      ],
                    ),
                    ),

                    // ---------------------------------------------------------
                    // LOCATION (geotag UI demo) — empty until the artisan taps
                    // it; then the fixed demo value. No GPS, no permission,
                    // no API call.
                    // ---------------------------------------------------------

                    const SizedBox(height: 14),
                    Text(
                      _strings.locationLabel,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textMuted,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    NarrationHighlightTarget(
                      id: NarrationTargets.location,
                      borderRadius: const BorderRadius.all(Radius.circular(14)),
                      child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      child: InkWell(
                        key: const Key('location-field'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: _isPublishing || _demoLocation != null
                            ? null
                            : () => setState(
                                  () => _demoLocation = AppState.demoArtisanLocation,
                                ),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 14,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppTheme.borderLight,
                            ),
                          ),
                          child: _demoLocation == null
                              ? Text(
                                  _strings.addMyLocation,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.forestGreen,
                                  ),
                                )
                              : Row(
                                  children: [
                                    const Icon(
                                      Icons.location_on,
                                      size: 18,
                                      color: AppTheme.terracotta,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      _demoLocation!,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: AppTheme.textDark,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    ),
                    ],
                      ),
                    ),

                    // ---------------------------------------------------------
                    // AI DYNAMIC PRICING ASSISTANT — four fields, each styled
                    // and positioned exactly like the other catalogue fields
                    // above (TITLE/DESCRIPTION/MATERIALS/etc: a muted caps
                    // label, then a bordered white box below). They are
                    // ALWAYS present on this form from the start — never
                    // conditionally shown or hidden — starting out with a
                    // "waiting for AI pricing information" placeholder and
                    // filling in automatically the moment the voice pricing
                    // Q&A (or an explicit artisan-stated price) produces
                    // real data. SUGGESTED PRICE is the sole editable price
                    // control on this whole screen — the existing
                    // _priceController, saved through the existing
                    // Product.price path; no second price field is ever
                    // created.
                    // ---------------------------------------------------------

                    const SizedBox(height: 18),
                    _buildPricingField(
                      label: _strings.yourCostLabel,
                      highlightId: NarrationTargets.yourCost,
                      child: _materialCost == null
                          ? const SizedBox(height: 18)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildPriceAssistantRow(
                                  _strings.materialCost,
                                  '₹${_materialCost!.round()}',
                                ),
                                const SizedBox(height: 6),
                                _buildPriceAssistantRow(
                                  _strings.labourCost,
                                  _labourCost == null
                                      ? '—'
                                      : '₹${_labourCost!.round()}',
                                ),
                                const SizedBox(height: 6),
                                _buildPriceAssistantRow(
                                  _strings.otherCost,
                                  '₹${(_otherCost ?? 0).round()}',
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.only(top: 6),
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      top: BorderSide(
                                        color: AppTheme.borderLight,
                                      ),
                                    ),
                                  ),
                                  child: _buildPriceAssistantRow(
                                    _strings.totalCost,
                                    // The backend's total — never summed here.
                                    _totalCost == null ? '—' : '₹${_totalCost!.round()}',
                                    valueColor: AppTheme.textDark,
                                  ),
                                ),
                              ],
                            ),
                    ),

                    const SizedBox(height: 14),
                    _buildPricingField(
                      label: _strings.marketRangeLabel,
                      highlightId: NarrationTargets.marketRange,
                      child: (_marketPriceMin == null ||
                              _marketPriceMax == null)
                          ? const SizedBox(height: 18)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _strings.marketRangeEstimate,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppTheme.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '₹${_marketPriceMin!.round()} – ₹${_marketPriceMax!.round()}',
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textDark,
                                  ),
                                ),
                              ],
                            ),
                    ),

                    const SizedBox(height: 14),
                    _buildPricingField(
                      label: _strings.suggestedPriceLabel,
                      highlightId: NarrationTargets.suggestedPrice,
                      // While a pricing follow-up question is pending (the
                      // Q&A is actively in progress but not yet complete),
                      // show the same waiting placeholder as the other
                      // three boxes instead of the price field — otherwise
                      // whatever stale value already sits in the shared
                      // _priceController (the demo default, or a leftover
                      // value from an earlier product) would leak through
                      // and look like a fabricated/premature AI result.
                      child: _followUpQuestion != null
                          ? _buildPricingPlaceholder()
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Text(
                                      '₹',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.terracotta,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: TextField(
                                        controller: _priceController,
                                        enabled: !_isPublishing,
                                        keyboardType: TextInputType.number,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.terracotta,
                                        ),
                                        decoration: const InputDecoration(
                                          border: InputBorder.none,
                                          enabledBorder: InputBorder.none,
                                          focusedBorder: InputBorder.none,
                                          isDense: true,
                                          contentPadding: EdgeInsets.zero,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                // Why this price + any warning (display
                                // only; the field above stays the price).
                                if (_pricingExplanation != null)
                                  PricingExplanationView(
                                    explanation: _pricingExplanation!,
                                    priceEdited: _priceEditedByArtisan,
                                    strings: _strings,
                                  ),
                              ],
                            ),
                    ),

                    const SizedBox(height: 14),
                    _buildPricingField(
                      label: _strings.estimatedMarginLabel,
                      highlightId: NarrationTargets.margin,
                      child: _estimatedMargin == null
                          ? const SizedBox(height: 18)
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '₹${_estimatedMargin!.round()}',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: _estimatedMargin! >= 0
                                        ? AppTheme.forestGreen
                                        : AppTheme.terracotta,
                                  ),
                                ),
                                // A rupee profit, not the "% skill margin"
                                // mentioned under Suggested Price.
                                Text(
                                  _strings.marginExplanation,
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                ),
                              ],
                            ),
                    ),

                    // ---------------------------------------------------------
                    // B2B / BULK SELLING — only after retail pricing is done.
                    // Local state only; publishing is unchanged.
                    // ---------------------------------------------------------
                    if (_b2bOfferVisible) ...[
                      const SizedBox(height: 20),
                      B2BSetupCard(
                        phase: _b2bPhase,
                        productName: _titleController.text.trim(),
                        availableQty: _b2bAvailableQty,
                        productionDays: _b2bProductionDays,
                        minOrderQty: _b2bMinOrderQty,
                        bulkPrice: _b2bBulkPrice,
                        unitCostKnown: _b2bUnitCostKnown,
                        priceStale: _b2bPriceStale,
                        currentQuestion: _b2bQuestion,
                        answerErrorMessage: _b2bAnswerError,
                        requestErrorMessage: _b2bRequestError,
                        isRecording: _isRecordingVoice && _b2bVoiceMode,
                        isBusy: _b2bProcessing || (_isAiProcessing && !_isRecordingVoice),
                        isSpeaking: _isSpeaking,
                        micEnabled: !voiceBusy,
                        summaryToRead: _b2bSummaryText(),
                        onEnable: _startB2bSetup,
                        onMicTap: _onB2bMicTap,
                        onRetry: () => _sendB2bTurn(_b2bRetryAnswer),
                        onCancel: _cancelB2bSetup,
                        onChangeField: _changeB2bField,
                        onConfirm: _confirmB2b,
                        onEditAgain: () => setState(() => _b2bConfirmed = false),
                        onRefreshPrice: _refreshB2bPrice,
                        onListenSummary: () =>
                            _speakFollowUpQuestion(_b2bSummaryText(), _b2bLanguageCode),
                      ),
                    ],

                    // ---------------------------------------------------------
                    // PUBLISH ON OTHER PLATFORMS — UI preview only; after the
                    // listing exists, right before Review & Publish.
                    // ---------------------------------------------------------
                    if (_marketplaceOptionsVisible) ...[
                      const SizedBox(height: 20),
                      NarrationHighlightTarget(
                        id: NarrationTargets.marketplaces,
                        child: MarketplacePublishCard(
                          strings: _strings,
                          selected: _selectedMarketplaces,
                          onToggle: _toggleMarketplace,
                        ),
                      ),
                    ],

                    const SizedBox(height: 24),

                    // ---------------------------------------------------------
                    // REVIEW & PUBLISH (existing product creation API/DB)
                    // ---------------------------------------------------------
                    NarrationHighlightTarget(
                      id: NarrationTargets.publish,
                      borderRadius: const BorderRadius.all(Radius.circular(26)),
                      child: SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton.icon(
                        onPressed: (_isPublishing ||
                                _isAiProcessing ||
                                _isGeneratingProduct)
                            ? null
                            : _publishProduct,
                        style:
                            ElevatedButton.styleFrom(
                          backgroundColor:
                              AppTheme.forestGreen,
                          foregroundColor:
                              Colors.white,
                          disabledBackgroundColor:
                              AppTheme.forestGreen
                                  .withValues(alpha: 0.55),
                          disabledForegroundColor:
                              Colors.white,
                          shape:
                              RoundedRectangleBorder(
                            borderRadius:
                                BorderRadius.circular(26),
                          ),
                          elevation: 1,
                        ),
                        icon: _isPublishing
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.check_circle,
                                size: 22,
                              ),
                        label: _isPublishing
                            ? Text(
                                _strings.publishing,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight:
                                      FontWeight.w600,
                                ),
                              )
                            : Text(
                                _strings.reviewAndPublish,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight:
                                      FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                    ),

                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),

            // -----------------------------------------------------------------
            // FLOATING AI BUTTONS
            // -----------------------------------------------------------------

            CraftFloatingButtons(
              strings: _strings,
              highlightId: NarrationTargets.kalaSathi,
            ),
          ],
        ),
      ),
    );
  }
}
