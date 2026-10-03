import '../models/order_model.dart';
import 'artisan_strings.dart';

/// One recent order as the dashboard shows it, for narration.
class NarrationOrder {
  const NarrationOrder({
    required this.productName,
    required this.quantity,
    required this.status,
    this.customerName,
  });

  /// From the order the dashboard renders: product name and buyer as
  /// stored, the status in its Hindi UI label.
  factory NarrationOrder.fromOrder(OrderModel order) => NarrationOrder(
        productName: order.productName,
        customerName: order.customerName,
        quantity: order.quantity,
        status: ArtisanNarration.statusHi(order.status),
      );

  final String productName;
  final String? customerName;
  final int quantity;

  /// Hindi status label (as on the status badge).
  final String status;
}

/// The pricing values the Create with AI screen is currently showing
/// (each null while that box still waits for the AI).
class NarrationPricing {
  const NarrationPricing({
    this.totalCost,
    this.marketMin,
    this.marketMax,
    this.suggestedPrice,
    this.margin,
  });

  final String? totalCost;
  final String? marketMin;
  final String? marketMax;
  final String? suggestedPrice;
  final int? margin;
}

/// Hindi "read this screen aloud" narration for the artisan screens' speaker
/// button — one builder per screen, fed the data that screen is currently
/// showing (never invented). Spoken only, never displayed. Product and
/// customer names stay as stored.
abstract final class ArtisanNarration {
  static const _ordinals = ['पहला', 'दूसरा', 'तीसरा', 'चौथा', 'पाँचवाँ'];

  /// How many recent orders the dashboard narration reads out.
  static const int maxNarratedOrders = 5;

  static String statusHi(OrderStatus status) {
    const hi = ArtisanStrings.hi;
    switch (status) {
      case OrderStatus.readyToShip:
        return hi.statusReadyToShip;
      case OrderStatus.processing:
        return hi.statusProcessing;
      case OrderStatus.delivered:
        return hi.statusDelivered;
      case OrderStatus.pending:
        return hi.statusPending;
    }
  }

  // ---------------------------------------------------------------------------
  // LOGIN (shared welcome/auth screen — the artisan path)
  // ---------------------------------------------------------------------------

  /// Intro -> roles (कारीगर left, ग्राहक right) -> ID / card photo -> mobile
  /// number and OTP filled in automatically -> सुरक्षित रूप से जारी रखें ->
  /// the speaker. Never asks to type a phone number or OTP.
  static String login() => [
        'नमस्ते। यह कलासेतु ऐप है। इस ऐप की मदद से आप अपने बनाए हुए सामान को बेच सकते हैं और अपने ऑर्डर देख सकते हैं।',
        'अगर आप कारीगर हैं, तो बाईं तरफ़ दिए गए कारीगर वाले बटन को दबाएँ। '
            'अगर आप ग्राहक हैं, तो दाईं तरफ़ दिए गए ग्राहक वाले बटन को दबाएँ।',
        'कारीगर चुनने के बाद, अपनी पहचान आईडी या पहचान कार्ड की फोटो दें।',
        'जब आप आधार कार्ड की फोटो डालेंगे, तो उसमें से आपका मोबाइल नंबर अपने आप आ जाएगा '
            'और OTP भी अपने आप भर दिया जाएगा।',
        'जब यह हो जाए, तब नीचे दिए गए लाल-भूरे रंग वाले ‘सुरक्षित रूप से जारी रखें’ बटन को दबाएँ।',
        'अगर आपको किसी भी समय पढ़ने या समझने में परेशानी हो, तो ऊपर दिए गए स्पीकर के निशान को दबाएँ। '
            'यह आपको स्क्रीन की जानकारी आवाज़ में बताएगा।',
      ].join(' ');

  // ---------------------------------------------------------------------------
  // मेरी कार्यशाला (dashboard)
  // ---------------------------------------------------------------------------

  /// The last sentence of the dashboard narration: the orange KalaSathi button.
  static const String dashboardHelp = 'अगर कोई मदद चाहिए हो तो नारंगी रंग के ‘कलासाथी AI’ बटन को दबाएं।';

  static const _countWords =['', 'एक', 'दो', 'तीन', 'चार', 'पाँच', 'छह', 'सात', 'आठ', 'नौ', 'दस'];

  /// The offline queue card ("ऑफलाइन में सहेजे गए उत्पाद", right under the
  /// headline): [count] products saved in the app, waiting for internet.
  static String offlineQueue(int count) {
    final n = count < _countWords.length ? _countWords[count] : '$count';
    return 'आपके $n उत्पाद अभी ऐप में जमा हैं। '
        'जब आपका इंटरनेट वापस आएगा, तो ये उत्पाद अपने-आप प्रकाशित हो जाएँगे।';
  }

  /// [productCount] / [orderCount] / [earnings] are exactly the values on
  /// the dashboard's three cards; [offlineQueueCount] is how many products the
  /// offline queue card shows (0 = no card, nothing said).
  ///
  /// the dashboard's three cards; [earnings] null when it isn't known.
  static String dashboard({
    required String productCount,
    required String orderCount,
    required String? earnings,
    required List<NarrationOrder> orders,
    int offlineQueueCount = 0,
  }) {
    final parts = <String>[
      'यह आपकी मेरी कार्यशाला स्क्रीन है। यहाँ आप अपने सामान, ऑर्डर और कमाई की जानकारी देख सकते हैं।',
      if (offlineQueueCount > 0) offlineQueue(offlineQueueCount),
      'सबसे ऊपर तीन मुख्य जानकारी हैं — आपके कुल उत्पाद, कुल ऑर्डर और कुल कमाई।',
      earnings == null
          ? 'अभी आपके $productCount उत्पाद हैं और $orderCount ऑर्डर हैं। कमाई की जानकारी अभी उपलब्ध नहीं है।'
          : 'अभी आपके $productCount उत्पाद हैं, $orderCount ऑर्डर हैं और आपकी कुल कमाई $earnings रुपये है।',
      'नया सामान बेचने के लिए, दिए गए हरे ‘नया उत्पाद जोड़ें’ वाले बटन को दबाएं।',
    ];

    if (orders.isEmpty) {
      parts.add('अभी कोई हाल का ऑर्डर नहीं है।');
    } else {
      parts.add('नीचे आपके हाल के ऑर्डर हैं।');
      final narrated = orders.take(maxNarratedOrders).toList();
      for (var i = 0; i < narrated.length; i++) {
        final order = narrated[i];
        final customer = order.customerName;
        parts.add([
          '${_ordinals[i]} ऑर्डर — ${order.productName}।',
          if (customer != null && customer.isNotEmpty) 'ग्राहक $customer हैं।',
          'मात्रा ${order.quantity} है।',
          'इसकी स्थिति है — ${order.status}।',
        ].join(' '));
      }
      if (orders.length > narrated.length) {
        parts.add('बाकी ऑर्डर देखने के लिए सभी देखें पर दबाएँ।');
      }
    }

    parts.add('यह जानकारी फिर से सुनने के लिए, ऊपर स्पीकर के निशान को दबाएँ।');
    parts.add(dashboardHelp); // always the very last sentence
    return parts.join(' ');
  }

  // ---------------------------------------------------------------------------
  // AI से बनाएँ (Create with AI)
  // ---------------------------------------------------------------------------

  /// The "Publish करें" (other platforms) card, once it is on screen.
  static const String marketplaceOptions =
      'अगर आप अपने इस product को Amazon, ONDC, Flipkart या दूसरे marketplaces पर भी बेचना चाहते हैं, '
      'तो यहाँ अपना platform select करें।';

  /// The B2B card's yellow "हाँ, थोक में बेचें" button (narrated with the
  /// platforms card, right before the final publish step).
  static const String b2bOffer =
      'अगर आपको थोक में इस सामान को बेचना है तो पीले ‘हाँ, थोक में बेचें’ बटन को दबाएं।';

  /// The location box ("📍 मेरा स्थान जोड़ें") on Create with AI.
  static const String addLocation =
      'आप ‘मेरा स्थान जोड़ें’ बटन को दबाकर अपनी लोकेशन डाल सकते हैं।';

  /// Everything optional is only what the screen currently shows.
  static String createWithAi({
    required bool hasPhoto,
    String? productTitle,
    String? categoryLabel,
    String? followUpQuestion,
    NarrationPricing pricing = const NarrationPricing(),
    bool showsMarketplaceOptions = false,
  }) {
    final parts = <String>[
      'इस स्क्रीन में आप अपने नए सामान को बेचने के लिए तैयार करते हैं।',
      hasPhoto
          ? 'आपके सामान की फोटो लग गई है। फोटो बदलने के लिए ऊपर फोटो को दबाएँ।'
          : 'सबसे पहले, ऊपर कैमरे के बटन को दबाएँ और अपने सामान की फोटो खींचें।',
      'फिर हरे रंग के उत्पाद की जानकारी बोलें बटन को दबाएँ, और अपने सामान के बारे में बोलकर बताएँ। '
          'आपकी बात सुनकर AI उत्पाद का नाम, विवरण, सामग्री और दाम भर देगा।',
    ];

    if (followUpQuestion != null && followUpQuestion.isNotEmpty) {
      parts.add('AI आपसे एक सवाल पूछ रहा है — $followUpQuestion जवाब देने के लिए हरे बटन को दबाकर बोलें।');
    }
    if (productTitle != null && productTitle.isNotEmpty) {
      parts.add('अभी उत्पाद का नाम है — $productTitle।');
    }
    if (categoryLabel != null && categoryLabel.isNotEmpty) {
      parts.add('श्रेणी है — $categoryLabel।');
    }
    // The location box, right after the category on screen.
    parts.add(addLocation);

    // In the screen's order: your cost, market range, suggested price, margin.
    if (pricing.totalCost != null) {
      parts.add('आपकी कुल लागत ${pricing.totalCost} रुपये है।');
    }
    if (pricing.marketMin != null && pricing.marketMax != null) {
      parts.add('बाज़ार में ऐसे सामान का दाम ${pricing.marketMin} से ${pricing.marketMax} रुपये तक है।');
    }
    if (pricing.suggestedPrice != null) {
      parts.add('सुझाया गया दाम ${pricing.suggestedPrice} रुपये है।');
    }
    final margin = pricing.margin;
    if (margin != null) {
      parts.add(margin >= 0
          ? 'हर पीस पर आपका अनुमानित मुनाफ़ा $margin रुपये है।'
          : 'इस दाम पर हर पीस पर ${-margin} रुपये का नुकसान होगा।');
    }

    if (showsMarketplaceOptions) {
      parts.add(marketplaceOptions);
      parts.add(b2bOffer);
    }

    parts.add('सब कुछ देख लेने के बाद, नीचे टिक वाले हरे देखें और प्रकाशित करें बटन को दबाएँ।');
    parts.add('मदद के लिए, नारंगी रंग के कलासाथी AI बटन को दबाएँ।');
    return parts.join(' ');
  }
}
