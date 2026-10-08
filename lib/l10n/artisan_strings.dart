import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../models/pricing_explanation_model.dart';
import '../providers/app_state.dart';
import 'artisan_language.dart';

/// User-facing text of the artisan (workshop) side of the app.
///
/// Artisan-only: the customer marketplace never reads this table. Shared
/// widgets take an optional [ArtisanStrings] that only artisan screens pass;
/// without it they keep their own existing (customer) text.
///
/// Only UI labels live here — never data. Category values ("Pottery"),
/// product/order names, prices and backend/AI-generated text (already
/// Hindi) are shown as they are. Strings of the already-Hindi B2B flow and
/// the AI's spoken questions are not part of this table.
///
/// [en] is the original English UI text; [hi] the Hindi one. A language is
/// added by implementing this class once more; the compiler then lists every
/// string it still lacks.
abstract class ArtisanStrings {
  const ArtisanStrings();

  static const ArtisanStrings en = _ArtisanStringsEn();
  static const ArtisanStrings hi = _ArtisanStringsHi();

  /// The table for [language].
  static ArtisanStrings forLanguage(ArtisanLanguage language) => switch (language) {
        ArtisanLanguage.en => en,
        ArtisanLanguage.hi => hi,
      };

  /// The table for the artisan's chosen language ([AppState.artisanLanguage]).
  ///
  /// With [listen] (only inside a build method) the caller rebuilds when that
  /// language changes. English when there is no [AppState] above [context].
  static ArtisanStrings of(BuildContext context, {bool listen = true}) {
    try {
      final language = listen
          ? context.select<AppState, ArtisanLanguage>((s) => s.artisanLanguage)
          : Provider.of<AppState>(context, listen: false).artisanLanguage;
      return forLanguage(language);
    } on ProviderNotFoundException {
      return en;
    }
  }

  // ---------------------------------------------------------------------------
  // COMMON
  // ---------------------------------------------------------------------------

  /// Shown when the logged-in artisan's name is unknown.
  String get artisanFallbackName;

  /// Header of the read-aloud SnackBar of [AccessibleSpeakerButton].
  String get speakerSnackBarTitle;

  /// Display label of a category value; the value itself is never changed.
  String categoryLabel(String category);

  // ---------------------------------------------------------------------------
  // BOTTOM NAVIGATION (artisan items)
  // ---------------------------------------------------------------------------

  String get navDashboard;
  String get navProducts;
  String get navAdd;
  String get navOrders;
  String get navProfile;

  // ---------------------------------------------------------------------------
  // DASHBOARD
  // ---------------------------------------------------------------------------

  String get dashboardTitle;
  String get dashboardOverviewTooltip;
  String dashboardOrdersNotification(int orderCount);
  String dashboardGreeting(String name);
  String get dashboardHeadline;
  String get metricTotalProducts;
  String get metricOrders;
  String get metricEarnings;
  String get addNewProduct;
  String get recentOrders;
  String get viewAll;
  String showingOrders(int orderCount);
  String get noOrdersFound;

  /// Recent-order card: the buyer ([name] as stored), the quantity, and
  /// the label above the status badge.
  String orderCustomer(String name);
  String orderQuantity(int quantity);
  String get orderStatusLabel;

  // ---------------------------------------------------------------------------
  // PROFILE SHEET
  // ---------------------------------------------------------------------------

  String get profileSubtitle;
  String get updateProfilePicture;
  String get updateProfilePictureSubtitle;
  String get profilePhotoPickerTitle;
  String get profilePhotoUpdated;
  String get profilePhotoUpdateFailed;
  String get openCustomerMarketplace;
  String get openCustomerMarketplaceSubtitle;
  String get bhashiniLanguage;
  String get logout;

  // ---------------------------------------------------------------------------
  // ORDER STATUS BADGES
  // ---------------------------------------------------------------------------

  String get statusReadyToShip;
  String get statusProcessing;
  String get statusDelivered;
  String get statusPending;

  // ---------------------------------------------------------------------------
  // CAMERA / PHOTO SHEET (craft photos; not document scans)
  // ---------------------------------------------------------------------------

  String get cameraTakePhoto;
  String get cameraTakePhotoSubtitle;
  String get cameraChooseFromGallery;
  String get cameraChooseFromGallerySubtitle;
  String get cameraQuickSamplesPrompt;
  String get sampleTerracottaBowl;
  String get sampleMoonjBasket;
  String get sampleBlockPrintFabric;
  String get sampleBlueKulhad;
  String get cameraSourceCamera;
  String get cameraSourceGallery;
  String cameraCaptureFailed(String error);

  // ---------------------------------------------------------------------------
  // CREATE WITH AI — header & photo
  // ---------------------------------------------------------------------------

  String get createWithAiTitle;
  String get reviewAndPublishTooltip;
  String get photoPickerTitle;
  String get addProductPhotoSemantics;
  String get addPhotoFirst;
  String craftPhotoCaptured(String source);
  String get photoSourceFallback;
  String get enhancingPhotoStatus;
  String get enhancerUnavailable;
  String get enhancerResultTitle;
  String get enhancerBefore;
  String get enhancerAfter;

  // ---------------------------------------------------------------------------
  // CREATE WITH AI — voice input
  // ---------------------------------------------------------------------------

  String get speakProductDetails;
  String get micListeningTapToStop;
  String get micAiAsking;
  String get micProcessing;
  String get micPermissionNeeded;
  String listeningIn(String language);
  String get noAudioCaptured;
  String get speechServiceUnreachable;
  String get speechRecognitionFailed;
  String get noSpeechRecognized;
  String heardTranscript(String transcript);
  String withTapMicToRetry(String error);
  String get voiceNotProcessed;
  String get aiBusyAnswerAgain;
  String get tapMicToAnswer;
  String get listeningForAnswer;
  String get catalogueGeneratedFromVoice;
  String get voiceFallbackWarning;

  // ---------------------------------------------------------------------------
  // CREATE WITH AI — product details form
  // ---------------------------------------------------------------------------

  String get aiGeneratedDetails;
  String get exampleContentBadge;
  String get aiGeneratedBadge;
  String get productTitleLabel;
  String get productTitleHint;
  String get descriptionLabel;
  String get descriptionHint;
  String get materialsLabel;
  String get materialsHint;
  String get featuresLabel;
  String get featuresHint;
  String get keywordsLabel;
  String get keywordsHint;
  String get categoryLabelHeading;
  String get selectCategoryHint;

  // ---------------------------------------------------------------------------
  // CREATE WITH AI — pricing assistant labels
  // ---------------------------------------------------------------------------

  String get pricingWaiting;
  String get yourCostLabel;
  String get materialCost;
  String get labourCost;
  String get otherCost;
  String get totalCost;
  String get marketRangeLabel;
  String get marketRangeEstimate;
  String get suggestedPriceLabel;
  String get estimatedMarginLabel;
  String get marginExplanation;

  /// Why the backend suggested this price (see [pricingBasisText]).
  String? pricingBasis(String? basis, {double? marginPercent});

  /// The artisan typed a different price than [suggested] (e.g. "₹710").
  String priceChangedFromSuggested(String suggested);

  // ---------------------------------------------------------------------------
  // CREATE WITH AI — publishing
  // ---------------------------------------------------------------------------

  String get enterProductTitle;
  String get enterProductDescription;
  String get enterValidPrice;
  String get selectProductCategory;
  String get reviewAndPublish;
  String get publishing;
  String get craftPublished;
  String craftNowLive(String productName);
  String get publishedYourCost;
  String get publishedMarketRange;
  String get publishedFinalPrice;
  String get publishedEstimatedMargin;

  /// "Publish on other platforms" card (UI preview; platform names stay).
  String get publishPlatformsTitle;
  String get publishPlatformsSubtitle;
  String get publishPlatformsFuture;
  String get publishPlatformsComingSoon;

  /// Location box on Create with AI (UI demo; the value stays as given).
  String get locationLabel;
  String get addMyLocation;
  String get backToWorkshop;
  String get publishSuccessMessage;
  String get moreInfo;
  String unableToPublish(String reason);

  // ---------------------------------------------------------------------------
  // ERRORS
  // ---------------------------------------------------------------------------

  String get errorAiTimeout;
  String get errorServerUnreachable;
  String get errorGeneric;

  // ---------------------------------------------------------------------------
  // KALASATHI (floating button + assistant screen)
  // ---------------------------------------------------------------------------

  String get kalaSathiButtonTitle;
  String get kalaSathiButtonSubtitle;
  String get kalaSathiButtonListening;
  String get kalaSathiButtonSemantics;
  String get kalaSathiButtonListeningSemantics;
  String get kalaSathiTitle;
  String get kalaSathiGreeting;
  String get kalaSathiResetGreeting;
  String get kalaSathiStatusListening;
  String get kalaSathiStatusThinking;
  String get kalaSathiStatusSpeaking;
  String get kalaSathiStatusIdle;
  String get kalaSathiListeningPlaceholder;
  String get kalaSathiPlayReplyTooltip;
  String get kalaSathiCouldNotAnswer;
  String get kalaSathiStoppedSpeaking;
  String get kalaSathiCouldNotSpeak;
  String kalaSathiSpeechErrorHint(String error);
  String get kalaSathiMicInUse;
  String get kalaSathiCouldNotStartRecording;
  String get kalaSathiMicPermissionNeeded;
  String get kalaSathiNothingHeard;
  String get kalaSathiNotUnderstood;
  String get kalaSathiVoiceFailed;
}

class _ArtisanStringsEn extends ArtisanStrings {
  const _ArtisanStringsEn();

  // COMMON
  @override
  String get artisanFallbackName => 'Artisan';
  @override
  String get speakerSnackBarTitle => 'Bhashini Text-to-Speech (Hindi/English)';
  @override
  String categoryLabel(String category) => category;

  // BOTTOM NAVIGATION
  @override
  String get navDashboard => 'Dashboard';
  @override
  String get navProducts => 'Products';
  @override
  String get navAdd => 'Add';
  @override
  String get navOrders => 'Orders';
  @override
  String get navProfile => 'Profile';

  // DASHBOARD
  @override
  String get dashboardTitle => 'My Workshop';
  @override
  String get dashboardOverviewTooltip => 'Listen to workshop overview via Bhashini';
  @override
  String dashboardOrdersNotification(int orderCount) =>
      'You have $orderCount orders in your workshop dashboard!';
  @override
  String dashboardGreeting(String name) => 'Namaste, $name';
  @override
  String get dashboardHeadline => 'Your craft is growing!!';
  @override
  String get metricTotalProducts => 'Total products';
  @override
  String get metricOrders => 'Orders';
  @override
  String get metricEarnings => 'Earnings';
  @override
  String get addNewProduct => 'Add new product';
  @override
  String get recentOrders => 'Recent orders';
  @override
  String get viewAll => 'View all';
  @override
  String showingOrders(int orderCount) => 'Showing $orderCount orders';
  @override
  String get noOrdersFound => 'No orders found.';
  @override
  String orderCustomer(String name) => 'Customer: $name';
  @override
  String orderQuantity(int quantity) => 'Qty: $quantity';
  @override
  String get orderStatusLabel => 'Status';

  // PROFILE SHEET
  @override
  String get profileSubtitle => 'Artisan Workshop';
  @override
  String get updateProfilePicture => 'Update Profile Picture';
  @override
  String get updateProfilePictureSubtitle => 'Take photo with camera or choose from gallery';
  @override
  String get profilePhotoPickerTitle => 'Update Artisan Profile Photo';
  @override
  String get profilePhotoUpdated => 'Profile photo updated successfully!';
  @override
  String get profilePhotoUpdateFailed => 'Unable to update profile photo.';
  @override
  String get openCustomerMarketplace => 'Open Customer Marketplace';
  @override
  String get openCustomerMarketplaceSubtitle => 'Browse craft collections as a buyer';
  @override
  String get bhashiniLanguage => 'Bhashini Language: हिन्दी';
  @override
  String get logout => 'Logout';

  // ORDER STATUS BADGES
  @override
  String get statusReadyToShip => 'Ready to ship';
  @override
  String get statusProcessing => 'Processing';
  @override
  String get statusDelivered => 'Delivered';
  @override
  String get statusPending => 'Pending';

  // CAMERA / PHOTO SHEET
  @override
  String get cameraTakePhoto => 'Take Photo with Camera';
  @override
  String get cameraTakePhotoSubtitle => 'Open device camera to photograph new craft';
  @override
  String get cameraChooseFromGallery => 'Choose from Gallery / Files';
  @override
  String get cameraChooseFromGallerySubtitle => 'Select existing craft photo from device';
  @override
  String get cameraQuickSamplesPrompt => 'Or select quick craft photo for instant AI scan:';
  @override
  String get sampleTerracottaBowl => 'Terracotta Bowl';
  @override
  String get sampleMoonjBasket => 'Moonj Basket';
  @override
  String get sampleBlockPrintFabric => 'Block Print Fabric';
  @override
  String get sampleBlueKulhad => 'Blue Kulhad';
  @override
  String get cameraSourceCamera => 'Camera Capture';
  @override
  String get cameraSourceGallery => 'Gallery Selected';
  @override
  String cameraCaptureFailed(String error) => 'Camera capture failed: $error';

  // CREATE WITH AI — header & photo
  @override
  String get createWithAiTitle => 'Create with AI';
  @override
  String get reviewAndPublishTooltip => 'Listen: review and publish';
  @override
  String get photoPickerTitle => 'Photograph Your Craft';
  @override
  String get addProductPhotoSemantics => 'Add product photo';
  @override
  String get addPhotoFirst => 'Please add a product photo first.';
  @override
  String craftPhotoCaptured(String source) => 'Craft photo captured ($source).';
  @override
  String get photoSourceFallback => 'Camera';
  @override
  String get enhancingPhotoStatus => 'Removing background & creating a studio-quality photo...';
  @override
  String get enhancerUnavailable =>
      'Could not reach the AI photo enhancer, so we kept your original photo. Continuing...';
  @override
  String get enhancerResultTitle => 'AI Image Enhancer result';
  @override
  String get enhancerBefore => 'BEFORE';
  @override
  String get enhancerAfter => 'AI ENHANCED';

  // CREATE WITH AI — voice input
  @override
  String get speakProductDetails => 'Speak product details';
  @override
  String get micListeningTapToStop => 'Listening... tap to stop';
  @override
  String get micAiAsking => 'AI is asking...';
  @override
  String get micProcessing => 'Processing...';
  @override
  String get micPermissionNeeded =>
      'Microphone permission is needed to speak product details. '
      'Please allow microphone access and try again.';
  @override
  String listeningIn(String language) =>
      'Listening in $language... speak naturally, then tap the mic again when done.';
  @override
  String get noAudioCaptured => 'No audio was captured. Please try again.';
  @override
  String get speechServiceUnreachable =>
      'Unable to reach the speech recognition service. Please check '
      'your connection and try again.';
  @override
  String get speechRecognitionFailed => 'Speech recognition failed. Please try again.';
  @override
  String get noSpeechRecognized => 'No speech was recognized. Please try again and speak clearly.';
  @override
  String heardTranscript(String transcript) => 'Heard: "$transcript"';
  @override
  String withTapMicToRetry(String error) => '$error You can tap the mic to try again.';
  @override
  String get voiceNotProcessed =>
      'The AI could not process your voice input this time. Please try again.';
  @override
  String get aiBusyAnswerAgain => 'AI is busy right now — please answer the same question again.';
  @override
  String get tapMicToAnswer => 'Tap the mic to answer the question above.';
  @override
  String get listeningForAnswer => 'Listening for your answer...';
  @override
  String get catalogueGeneratedFromVoice =>
      '✨ Got it! Catalogue and suggested price generated from your voice. Review below.';
  @override
  String get voiceFallbackWarning =>
      '⚠️ AI service unavailable — showing your transcript as-is, not '
      'an AI-organized catalogue. Check GEMINI_API_KEY on the backend.';

  // CREATE WITH AI — product details form
  @override
  String get aiGeneratedDetails => 'AI-generated details';
  @override
  String get exampleContentBadge => 'Example content — AI unavailable';
  @override
  String get aiGeneratedBadge => 'AI Generated';
  @override
  String get productTitleLabel => 'Product title';
  @override
  String get productTitleHint => 'e.g. Indigo Glaze Serving Bowl';
  @override
  String get descriptionLabel => 'DESCRIPTION';
  @override
  String get descriptionHint => 'Enter craft description...';
  @override
  String get materialsLabel => 'MATERIALS';
  @override
  String get materialsHint => 'e.g. Terracotta Clay & Indigo Glaze';
  @override
  String get featuresLabel => 'FEATURES';
  @override
  String get featuresHint => 'Comma-separated, e.g. Food-safe glaze, Handmade';
  @override
  String get keywordsLabel => 'SEO / SEARCH KEYWORDS';
  @override
  String get keywordsHint => 'Comma-separated, e.g. #pottery, #handmade';
  @override
  String get categoryLabelHeading => 'CATEGORY';
  @override
  String get selectCategoryHint => 'Select category';

  // CREATE WITH AI — pricing assistant labels
  @override
  String get pricingWaiting => 'Waiting for AI pricing information…';
  @override
  String get yourCostLabel => 'YOUR COST';
  @override
  String get materialCost => 'Material cost';
  @override
  String get labourCost => 'Labour cost';
  @override
  String get otherCost => 'Other cost';
  @override
  String get totalCost => 'Total cost';
  @override
  String get marketRangeLabel => 'MARKET RANGE';
  @override
  String get marketRangeEstimate => 'Market Range (AI Estimate)';
  @override
  String get suggestedPriceLabel => 'SUGGESTED PRICE';
  @override
  String get estimatedMarginLabel => 'ESTIMATED MARGIN';
  @override
  String get marginExplanation => 'Profit per piece (price − your cost)';
  @override
  String? pricingBasis(String? basis, {double? marginPercent}) =>
      pricingBasisText(basis, marginPercent: marginPercent);
  @override
  String priceChangedFromSuggested(String suggested) =>
      'You changed this price (suggested: $suggested)';

  // CREATE WITH AI — publishing
  @override
  String get enterProductTitle => 'Please enter a product title.';
  @override
  String get enterProductDescription => 'Please enter a product description.';
  @override
  String get enterValidPrice => 'Please enter a valid product price.';
  @override
  String get selectProductCategory => 'Please select a product category.';
  @override
  String get reviewAndPublish => 'Review & Publish';
  @override
  String get publishing => 'Publishing...';
  @override
  String get craftPublished => 'Craft Published!';
  @override
  String craftNowLive(String productName) =>
      '$productName is now live on the KalaSetu marketplace with AI semantic search tags.';
  @override
  String get publishedYourCost => 'Your cost';
  @override
  String get publishedMarketRange => 'Market range (AI estimate)';
  @override
  String get publishedFinalPrice => 'Final price';
  @override
  String get publishedEstimatedMargin => 'Estimated margin';
  @override
  String get publishPlatformsTitle => 'Publish';
  @override
  String get publishPlatformsSubtitle =>
      'If you like, you can also sell your product on these platforms';
  @override
  String get publishPlatformsFuture => 'Future Marketplaces';
  @override
  String get publishPlatformsComingSoon => 'Coming soon';
  @override
  String get locationLabel => 'LOCATION';
  @override
  String get addMyLocation => '📍 Add my location';
  @override
  String get backToWorkshop => 'Back to Workshop';
  @override
  String get publishSuccessMessage => 'Product published successfully!';
  @override
  String get moreInfo => 'More details';
  @override
  String unableToPublish(String reason) => 'Unable to publish the product. $reason';

  // ERRORS
  @override
  String get errorAiTimeout => 'The AI service is taking too long to respond. Please try again.';
  @override
  String get errorServerUnreachable =>
      'Unable to reach the KalaSetu server. Please check your '
      'internet connection and that the backend is running.';
  @override
  String get errorGeneric => 'Something went wrong. Please try again.';

  // KALASATHI
  @override
  String get kalaSathiButtonTitle => 'KalaSathi AI';
  @override
  String get kalaSathiButtonSubtitle => 'Voice Assistant';
  @override
  String get kalaSathiButtonListening => 'Listening...';
  @override
  String get kalaSathiButtonSemantics => 'Open KalaSathi AI Voice Assistant';
  @override
  String get kalaSathiButtonListeningSemantics =>
      'KalaSathi AI Voice Assistant is actively listening';
  @override
  String get kalaSathiTitle => 'KalaSathi';
  @override
  String get kalaSathiGreeting =>
      'Namaste! I am KalaSathi, your craft companion. Tap the microphone and speak to get voice and AI support.';
  @override
  String get kalaSathiResetGreeting => 'Namaste! I am KalaSathi. How can I help you today?';
  @override
  String get kalaSathiStatusListening => 'Listening via Bhashini Voice AI...';
  @override
  String get kalaSathiStatusThinking => 'KalaSathi is thinking...';
  @override
  String get kalaSathiStatusSpeaking => 'KalaSathi is speaking... tap mic to stop';
  @override
  String get kalaSathiStatusIdle => 'Tap mic to speak in any Indian language';
  @override
  String get kalaSathiListeningPlaceholder => 'Listening to your voice (Bhashini)...';
  @override
  String get kalaSathiPlayReplyTooltip => 'Play reply aloud';
  @override
  String get kalaSathiCouldNotAnswer => 'KalaSathi could not answer right now. Please try again.';
  @override
  String get kalaSathiStoppedSpeaking => 'KalaSathi stopped speaking unexpectedly.';
  @override
  String get kalaSathiCouldNotSpeak => 'KalaSathi could not speak the answer aloud.';
  @override
  String kalaSathiSpeechErrorHint(String error) =>
      '$error You can read it above or tap the speaker to try again.';
  @override
  String get kalaSathiMicInUse =>
      'The microphone is already in use. Please finish the other '
      'recording and try again.';
  @override
  String get kalaSathiCouldNotStartRecording => 'Could not start recording. Please try again.';
  @override
  String get kalaSathiMicPermissionNeeded =>
      'Microphone permission is needed to talk to KalaSathi. Please '
      'allow microphone access and try again.';
  @override
  String get kalaSathiNothingHeard =>
      "I couldn't hear anything. Tap the mic, speak, then tap it again "
      'when you are done.';
  @override
  String get kalaSathiNotUnderstood =>
      "Sorry, I couldn't understand that. Please speak clearly and try again.";
  @override
  String get kalaSathiVoiceFailed =>
      'Something went wrong while processing your voice. Please try again.';
}

/// Simple, everyday Hindi for artisans: short sentences, polite "आप" forms,
/// and familiar loanwords (AI, ऑर्डर, फ़ोटो) where those are what people say.
class _ArtisanStringsHi extends ArtisanStrings {
  const _ArtisanStringsHi();

  // Display names of the category values (the values themselves — sent to
  // the backend and used by customer filters — never change).
  static const Map<String, String> _categoryLabels = {
    'Pottery': 'मिट्टी के बर्तन',
    'Baskets': 'टोकरियाँ',
    'Textiles': 'कपड़े',
    'Jewellery': 'गहने',
    'Woodcraft': 'लकड़ी का काम',
  };

  /// "20" for 20.0, "12.5" for 12.5 (as in the English basis text).
  static String _percent(double value) =>
      value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toString();

  // COMMON
  @override
  String get artisanFallbackName => 'कारीगर';
  @override
  String get speakerSnackBarTitle => 'भाषिणी आवाज़ (हिंदी/अंग्रेज़ी)';
  @override
  String categoryLabel(String category) => _categoryLabels[category] ?? category;

  // BOTTOM NAVIGATION
  @override
  String get navDashboard => 'डैशबोर्ड';
  @override
  String get navProducts => 'उत्पाद';
  @override
  String get navAdd => 'जोड़ें';
  @override
  String get navOrders => 'ऑर्डर';
  @override
  String get navProfile => 'प्रोफ़ाइल';

  // DASHBOARD
  @override
  String get dashboardTitle => 'मेरी कार्यशाला';
  @override
  String get dashboardOverviewTooltip => 'अपनी कार्यशाला का हाल सुनें';
  @override
  String dashboardOrdersNotification(int orderCount) =>
      'आपकी कार्यशाला में $orderCount ऑर्डर हैं!';
  @override
  String dashboardGreeting(String name) => 'नमस्ते, $name';
  @override
  String get dashboardHeadline => 'आपकी कला बढ़ रही है!!';
  @override
  String get metricTotalProducts => 'कुल उत्पाद';
  @override
  String get metricOrders => 'ऑर्डर';
  @override
  String get metricEarnings => 'कमाई';
  @override
  String get addNewProduct => 'नया उत्पाद जोड़ें';
  @override
  String get recentOrders => 'हाल के ऑर्डर';
  @override
  String get viewAll => 'सभी देखें';
  @override
  String showingOrders(int orderCount) => '$orderCount ऑर्डर दिखाए जा रहे हैं';
  @override
  String get noOrdersFound => 'कोई ऑर्डर नहीं मिला।';
  @override
  String orderCustomer(String name) => 'ग्राहक: $name';
  @override
  String orderQuantity(int quantity) => 'मात्रा: $quantity';
  @override
  String get orderStatusLabel => 'स्थिति';

  // PROFILE SHEET
  @override
  String get profileSubtitle => 'कारीगर की कार्यशाला';
  @override
  String get updateProfilePicture => 'प्रोफ़ाइल फ़ोटो बदलें';
  @override
  String get updateProfilePictureSubtitle => 'कैमरे से फ़ोटो लें या गैलरी से चुनें';
  @override
  String get profilePhotoPickerTitle => 'प्रोफ़ाइल फ़ोटो बदलें';
  @override
  String get profilePhotoUpdated => 'प्रोफ़ाइल फ़ोटो बदल गई!';
  @override
  String get profilePhotoUpdateFailed => 'प्रोफ़ाइल फ़ोटो नहीं बदल सकी।';
  @override
  String get openCustomerMarketplace => 'ग्राहक बाज़ार खोलें';
  @override
  String get openCustomerMarketplaceSubtitle => 'ग्राहक की तरह कारीगरी के उत्पाद देखें';
  @override
  String get bhashiniLanguage => 'भाषिणी भाषा: हिन्दी';
  @override
  String get logout => 'लॉग आउट';

  // ORDER STATUS BADGES
  @override
  String get statusReadyToShip => 'भेजने के लिए तैयार';
  @override
  String get statusProcessing => 'तैयार हो रहा है';
  @override
  String get statusDelivered => 'पहुँच गया';
  @override
  String get statusPending => 'बाकी है';

  // CAMERA / PHOTO SHEET
  @override
  String get cameraTakePhoto => 'कैमरे से फ़ोटो लें';
  @override
  String get cameraTakePhotoSubtitle => 'नए उत्पाद की फ़ोटो लेने के लिए कैमरा खोलें';
  @override
  String get cameraChooseFromGallery => 'गैलरी / फ़ाइलों से चुनें';
  @override
  String get cameraChooseFromGallerySubtitle => 'फ़ोन में पहले से रखी उत्पाद की फ़ोटो चुनें';
  @override
  String get cameraQuickSamplesPrompt => 'या तुरंत AI जाँच के लिए कोई नमूना फ़ोटो चुनें:';
  @override
  String get sampleTerracottaBowl => 'टेराकोटा कटोरा';
  @override
  String get sampleMoonjBasket => 'मूँज की टोकरी';
  @override
  String get sampleBlockPrintFabric => 'ब्लॉक प्रिंट कपड़ा';
  @override
  String get sampleBlueKulhad => 'नीला कुल्हड़';
  @override
  String get cameraSourceCamera => 'कैमरे से ली गई';
  @override
  String get cameraSourceGallery => 'गैलरी से चुनी गई';
  @override
  String cameraCaptureFailed(String error) => 'कैमरे से फ़ोटो नहीं ली जा सकी: $error';

  // CREATE WITH AI — header & photo
  @override
  String get createWithAiTitle => 'AI से बनाएँ';
  @override
  String get reviewAndPublishTooltip => 'सुनें: देखें और प्रकाशित करें';
  @override
  String get photoPickerTitle => 'अपने उत्पाद की फ़ोटो लें';
  @override
  String get addProductPhotoSemantics => 'उत्पाद की फ़ोटो जोड़ें';
  @override
  String get addPhotoFirst => 'कृपया पहले उत्पाद की फ़ोटो जोड़ें।';
  @override
  String craftPhotoCaptured(String source) => 'उत्पाद की फ़ोटो मिल गई ($source)।';
  @override
  String get photoSourceFallback => 'कैमरा';
  @override
  String get enhancingPhotoStatus => 'पीछे का हिस्सा हटाकर फ़ोटो सुंदर बनाई जा रही है...';
  @override
  String get enhancerUnavailable =>
      'AI फ़ोटो सुधार सेवा से जुड़ नहीं पाए, इसलिए आपकी असली फ़ोटो ही रखी है। आगे बढ़ रहे हैं...';
  @override
  String get enhancerResultTitle => 'AI फ़ोटो सुधार का नतीजा';
  @override
  String get enhancerBefore => 'पहले';
  @override
  String get enhancerAfter => 'AI से सुधरी';

  // CREATE WITH AI — voice input
  @override
  String get speakProductDetails => 'उत्पाद की जानकारी बोलें';
  @override
  String get micListeningTapToStop => 'सुन रहे हैं... रोकने के लिए दबाएँ';
  @override
  String get micAiAsking => 'AI सवाल पूछ रहा है...';
  @override
  String get micProcessing => 'समझ रहे हैं...';
  @override
  String get micPermissionNeeded =>
      'उत्पाद की जानकारी बोलने के लिए माइक की अनुमति चाहिए। '
      'कृपया माइक की अनुमति दें और फिर से कोशिश करें।';
  @override
  String listeningIn(String language) =>
      '$language में सुन रहे हैं... आराम से बोलिए, बोलने के बाद माइक फिर से दबाएँ।';
  @override
  String get noAudioCaptured => 'कोई आवाज़ रिकॉर्ड नहीं हुई। कृपया फिर से कोशिश करें।';
  @override
  String get speechServiceUnreachable =>
      'आवाज़ पहचानने की सेवा से जुड़ नहीं पाए। कृपया अपना इंटरनेट देखें और फिर से कोशिश करें।';
  @override
  String get speechRecognitionFailed => 'आवाज़ पहचानी नहीं जा सकी। कृपया फिर से कोशिश करें।';
  @override
  String get noSpeechRecognized => 'आपकी बात समझ नहीं आई। कृपया साफ़ बोलकर फिर से कोशिश करें।';
  @override
  String heardTranscript(String transcript) => 'सुना: "$transcript"';
  @override
  String withTapMicToRetry(String error) => '$error फिर से कोशिश करने के लिए माइक दबाएँ।';
  @override
  String get voiceNotProcessed => 'AI इस बार आपकी बात समझ नहीं पाया। कृपया फिर से कोशिश करें।';
  @override
  String get aiBusyAnswerAgain => 'AI अभी व्यस्त है — कृपया उसी सवाल का जवाब फिर से दें।';
  @override
  String get tapMicToAnswer => 'ऊपर के सवाल का जवाब देने के लिए माइक दबाएँ।';
  @override
  String get listeningForAnswer => 'आपका जवाब सुन रहे हैं...';
  @override
  String get catalogueGeneratedFromVoice =>
      '✨ हो गया! आपकी आवाज़ से उत्पाद की जानकारी और सुझाया गया दाम तैयार है। नीचे देख लें।';
  @override
  String get voiceFallbackWarning =>
      '⚠️ AI सेवा अभी उपलब्ध नहीं — आपकी बात जैसी कही गई वैसी ही दिखाई जा रही है। '
      '(बैकएंड पर GEMINI_API_KEY जाँचें।)';

  // CREATE WITH AI — product details form
  @override
  String get aiGeneratedDetails => 'AI द्वारा बनाई गई जानकारी';
  @override
  String get exampleContentBadge => 'उदाहरण — AI उपलब्ध नहीं';
  @override
  String get aiGeneratedBadge => 'AI से बना';
  @override
  String get productTitleLabel => 'उत्पाद का नाम';
  @override
  String get productTitleHint => 'जैसे: नीला मिट्टी का कटोरा';
  @override
  String get descriptionLabel => 'विवरण';
  @override
  String get descriptionHint => 'उत्पाद का विवरण लिखें...';
  @override
  String get materialsLabel => 'सामग्री';
  @override
  String get materialsHint => 'जैसे: मिट्टी, लकड़ी, बाँस';
  @override
  String get featuresLabel => 'खूबियाँ';
  @override
  String get featuresHint => 'कॉमा लगाकर लिखें, जैसे: हाथ से बना, खाने के लिए सुरक्षित';
  @override
  String get keywordsLabel => 'खोज के शब्द (SEO)';
  @override
  String get keywordsHint => 'कॉमा लगाकर लिखें, जैसे: #मिट्टी, #हस्तनिर्मित';
  @override
  String get categoryLabelHeading => 'श्रेणी';
  @override
  String get selectCategoryHint => 'श्रेणी चुनें';

  // CREATE WITH AI — pricing assistant labels
  @override
  String get pricingWaiting => 'AI से दाम की जानकारी का इंतज़ार है…';
  @override
  String get yourCostLabel => 'आपकी लागत';
  @override
  String get materialCost => 'सामान की लागत';
  @override
  String get labourCost => 'मेहनत की लागत';
  @override
  String get otherCost => 'दूसरे खर्च';
  @override
  String get totalCost => 'कुल लागत';
  @override
  String get marketRangeLabel => 'बाज़ार दाम';
  @override
  String get marketRangeEstimate => 'बाज़ार दाम (AI का अनुमान)';
  @override
  String get suggestedPriceLabel => 'सुझाया गया दाम';
  @override
  String get estimatedMarginLabel => 'अनुमानित मुनाफ़ा';
  @override
  String get marginExplanation => 'हर पीस पर मुनाफ़ा (दाम − आपकी लागत)';
  @override
  String? pricingBasis(String? basis, {double? marginPercent}) {
    switch (basis) {
      case 'fair_price':
        return marginPercent == null
            ? 'आपकी लागत और हुनर के मुनाफ़े के आधार पर'
            : 'आपकी लागत + ${_percent(marginPercent)}% हुनर के मुनाफ़े के आधार पर';
      case 'market_mid':
        return 'बाज़ार के अनुमानित दाम के आधार पर';
      case 'market_capped':
        return 'बाज़ार के अनुमानित दाम के आधार पर, आपका मुनाफ़ा बचाते हुए';
      case 'artisan_stated':
        return 'आपके बताए दाम के आधार पर';
      default:
        return null;
    }
  }

  @override
  String priceChangedFromSuggested(String suggested) =>
      'आपने यह दाम बदला है (सुझाया गया: $suggested)';

  // CREATE WITH AI — publishing
  @override
  String get enterProductTitle => 'कृपया उत्पाद का नाम लिखें।';
  @override
  String get enterProductDescription => 'कृपया उत्पाद का विवरण लिखें।';
  @override
  String get enterValidPrice => 'कृपया सही दाम लिखें।';
  @override
  String get selectProductCategory => 'कृपया उत्पाद की श्रेणी चुनें।';
  @override
  String get reviewAndPublish => 'देखें और प्रकाशित करें';
  @override
  String get publishing => 'प्रकाशित हो रहा है...';
  @override
  String get craftPublished => 'उत्पाद प्रकाशित हो गया!';
  @override
  String craftNowLive(String productName) =>
      '$productName अब कलासेतु बाज़ार में AI खोज टैग के साथ दिख रहा है।';
  @override
  String get publishedYourCost => 'आपकी लागत';
  @override
  String get publishedMarketRange => 'बाज़ार दाम (AI का अनुमान)';
  @override
  String get publishedFinalPrice => 'आखिरी दाम';
  @override
  String get publishedEstimatedMargin => 'अनुमानित मुनाफ़ा';
  @override
  String get publishPlatformsTitle => 'Publish करें';
  @override
  String get publishPlatformsSubtitle =>
      'अगर चाहें तो इन platforms पर भी अपना product बेच सकते हैं';
  @override
  String get publishPlatformsFuture => 'आने वाले marketplaces';
  @override
  String get publishPlatformsComingSoon => 'जल्द आ रहे हैं';
  @override
  String get locationLabel => 'स्थान';
  @override
  String get addMyLocation => '📍 मेरा स्थान जोड़ें';
  @override
  String get backToWorkshop => 'कार्यशाला पर वापस जाएँ';
  @override
  String get publishSuccessMessage => 'उत्पाद सफलतापूर्वक प्रकाशित हुआ!';
  @override
  String get moreInfo => 'और जानकारी';
  @override
  String unableToPublish(String reason) => 'उत्पाद प्रकाशित नहीं हो सका। $reason';

  // ERRORS
  @override
  String get errorAiTimeout => 'AI सेवा जवाब देने में बहुत समय ले रही है। कृपया फिर से कोशिश करें।';
  @override
  String get errorServerUnreachable =>
      'कलासेतु सर्वर से जुड़ नहीं पाए। कृपया अपना इंटरनेट देखें '
      'और जाँचें कि बैकएंड चल रहा है।';
  @override
  String get errorGeneric => 'कुछ गड़बड़ हो गई। कृपया फिर से कोशिश करें।';

  // KALASATHI
  @override
  String get kalaSathiButtonTitle => 'कलासाथी AI';
  @override
  String get kalaSathiButtonSubtitle => 'आवाज़ सहायक';
  @override
  String get kalaSathiButtonListening => 'सुन रहा है...';
  @override
  String get kalaSathiButtonSemantics => 'कलासाथी AI आवाज़ सहायक खोलें';
  @override
  String get kalaSathiButtonListeningSemantics => 'कलासाथी AI आवाज़ सहायक सुन रहा है';
  @override
  String get kalaSathiTitle => 'कलासाथी';
  @override
  String get kalaSathiGreeting =>
      'नमस्ते! मैं कलासाथी हूँ, आपकी कारीगरी का साथी। माइक दबाकर बोलिए, मैं आवाज़ और AI से आपकी मदद करूँगा।';
  @override
  String get kalaSathiResetGreeting => 'नमस्ते! मैं कलासाथी हूँ। आज मैं आपकी क्या मदद करूँ?';
  @override
  String get kalaSathiStatusListening => 'भाषिणी से आपकी आवाज़ सुन रहे हैं...';
  @override
  String get kalaSathiStatusThinking => 'कलासाथी सोच रहा है...';
  @override
  String get kalaSathiStatusSpeaking => 'कलासाथी बोल रहा है... रोकने के लिए माइक दबाएँ';
  @override
  String get kalaSathiStatusIdle => 'माइक दबाएँ और अपनी भाषा में बोलें';
  @override
  String get kalaSathiListeningPlaceholder => 'आपकी आवाज़ सुन रहे हैं (भाषिणी)...';
  @override
  String get kalaSathiPlayReplyTooltip => 'जवाब सुनें';
  @override
  String get kalaSathiCouldNotAnswer => 'कलासाथी अभी जवाब नहीं दे पाया। कृपया फिर से कोशिश करें।';
  @override
  String get kalaSathiStoppedSpeaking => 'कलासाथी अचानक बोलते-बोलते रुक गया।';
  @override
  String get kalaSathiCouldNotSpeak => 'कलासाथी जवाब बोलकर नहीं सुना सका।';
  @override
  String kalaSathiSpeechErrorHint(String error) =>
      '$error आप जवाब ऊपर पढ़ सकते हैं, या फिर से सुनने के लिए स्पीकर दबाएँ।';
  @override
  String get kalaSathiMicInUse =>
      'माइक अभी कहीं और इस्तेमाल हो रहा है। कृपया वह रिकॉर्डिंग पूरी करके फिर से कोशिश करें।';
  @override
  String get kalaSathiCouldNotStartRecording => 'रिकॉर्डिंग शुरू नहीं हो सकी। कृपया फिर से कोशिश करें।';
  @override
  String get kalaSathiMicPermissionNeeded =>
      'कलासाथी से बात करने के लिए माइक की अनुमति चाहिए। '
      'कृपया माइक की अनुमति दें और फिर से कोशिश करें।';
  @override
  String get kalaSathiNothingHeard =>
      'कुछ सुनाई नहीं दिया। माइक दबाएँ, बोलें, और बोलने के बाद फिर से दबाएँ।';
  @override
  String get kalaSathiNotUnderstood =>
      'माफ़ कीजिए, बात समझ नहीं आई। कृपया साफ़ बोलकर फिर से कोशिश करें।';
  @override
  String get kalaSathiVoiceFailed =>
      'आपकी आवाज़ समझने में कुछ गड़बड़ हो गई। कृपया फिर से कोशिश करें।';
}
