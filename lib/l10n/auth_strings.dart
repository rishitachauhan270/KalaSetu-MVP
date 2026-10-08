import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import 'artisan_language.dart';

/// User-facing text of the shared (pre-login) authentication screen and its
/// ID-scan sheet. Follows the language chosen at first launch
/// ([AppState.artisanLanguage]) — chosen before the role is known, so it
/// applies to everyone signing in; the customer marketplace afterwards stays
/// English (it never reads this table).
///
/// Only UI text: phone numbers, OTPs, IDs, names and backend messages are
/// shown as they are. [en] is the original English text; [hi] the Hindi.
abstract class AuthStrings {
  const AuthStrings();

  static const AuthStrings en = _AuthStringsEn();
  static const AuthStrings hi = _AuthStringsHi();

  /// The table for [language].
  static AuthStrings forLanguage(ArtisanLanguage language) => switch (language) {
        ArtisanLanguage.en => en,
        ArtisanLanguage.hi => hi,
      };

  /// The table for the chosen language. With [listen] (only inside a build
  /// method) the caller rebuilds when it changes. English when there is no
  /// [AppState] above [context].
  static AuthStrings of(BuildContext context, {bool listen = true}) {
    try {
      final language = listen
          ? context.select<AppState, ArtisanLanguage>((s) => s.artisanLanguage)
          : Provider.of<AppState>(context, listen: false).artisanLanguage;
      return forLanguage(language);
    } on ProviderNotFoundException {
      return en;
    }
  }

  // HEADER
  String get welcomeTooltip;
  String get speakerSnackBarTitle;
  String get brandName;
  String get tagline;

  // ROLE SELECTION
  String get joiningAs;
  String get roleArtisan;
  String get roleCustomer;

  // PEHCHAN ID
  String get pehchanTitle;
  String get pehchanVerifiedBadge;
  String get pehchanRequiredBadge;
  String pehchanVerifiedDetail(String pehchanId);
  String get pehchanUploadInstruction;
  String get pehchanRescanButton;
  String get pehchanScanButton;
  String get pehchanScanSheetTitle;
  String documentCaptured(String source);
  String get documentSourceFallback;
  String pehchanVerifiedMessage(String pehchanId);
  String pehchanVerificationFailed(String error);

  // MOBILE NUMBER & OTP
  String get mobileNumberLabel;
  String get speakBhashini;
  String get voiceHelpListening;
  String voiceHelpRecognized(String transcript);
  String get sendOtp;
  String get otpLabel;
  String get resendOtp;
  String get enterMobileNumber;
  String get enterOtp;
  String smsOtpSent(String phone, String provider);
  String get smsProviderFallback;
  String otpSentWithCode(String phone, String otp);
  String otpSent(String phone);
  String unableToSendOtp(String error);

  // CONTINUE / LOGIN
  String get continueSecurely;
  String get termsNotice;
  String get loginFailed;
  String get loginNoUser;

  // ID-SCAN SHEET (camera / files / samples)
  String get scanDocumentWithCamera;
  String get scanDocumentWithCameraSubtitle;
  String get chooseIdFromFiles;
  String get chooseIdFromFilesSubtitle;
  String get documentSamplesPrompt;
  String get samplePehchanCard;
  String get sampleAadhaarCard;
  String get sampleWeaverCertificate;
  String documentSourceCamera(String documentId);
  String documentSourceFiles(String documentId);
  String documentCaptureFailed(String error);

  // Aadhaar demo scan (login camera icon)
  String get aadhaarScanning;
}

class _AuthStringsEn extends AuthStrings {
  const _AuthStringsEn();

  // HEADER
  @override
  String get welcomeTooltip => 'Listen to welcome instructions via Bhashini';
  @override
  String get speakerSnackBarTitle => 'Bhashini Text-to-Speech (Hindi/English)';
  @override
  String get brandName => 'Kalasetu';
  @override
  String get tagline => 'Crafted by hands. Discovered by hearts.';

  // ROLE SELECTION
  @override
  String get joiningAs => "I'm joining as";
  @override
  String get roleArtisan => 'ARTISAN';
  @override
  String get roleCustomer => 'CUSTOMER';

  // PEHCHAN ID
  @override
  String get pehchanTitle => 'Artisan Pehchan ID / Card';
  @override
  String get pehchanVerifiedBadge => 'VERIFIED';
  @override
  String get pehchanRequiredBadge => 'REQUIRED';
  @override
  String pehchanVerifiedDetail(String pehchanId) =>
      'Identity verified: $pehchanId (Ministry of Textiles, DC Handicrafts)';
  @override
  String get pehchanUploadInstruction =>
      'Upload your Govt. of India Pehchan Artisan Card or Aadhaar for priority '
      'digital verification.';
  @override
  String get pehchanRescanButton => 'Pehchan ID Verified • Tap to re-scan';
  @override
  String get pehchanScanButton => 'Tap to scan Pehchan ID with Camera';
  @override
  String get pehchanScanSheetTitle => 'Scan Artisan Pehchan ID';
  @override
  String documentCaptured(String source) =>
      'Document captured ($source). Verifying with Ministry of Textiles...';
  @override
  String get documentSourceFallback => 'Card';
  @override
  String pehchanVerifiedMessage(String pehchanId) =>
      'Pehchan Card ($pehchanId) Verified! Craft: Traditional Pottery';
  @override
  String pehchanVerificationFailed(String error) => 'Pehchan ID verification failed: $error';

  // MOBILE NUMBER & OTP
  @override
  String get mobileNumberLabel => 'Mobile number';
  @override
  String get speakBhashini => 'Speak (Bhashini)';
  @override
  String get voiceHelpListening =>
      'Bhashini Voice Assistant: Listening... Speak your mobile number.';
  @override
  String voiceHelpRecognized(String transcript) => 'Bhashini Recognized: $transcript';
  @override
  String get sendOtp => 'Send OTP';
  @override
  String get otpLabel => 'One-time password';
  @override
  String get resendOtp => 'Resend';
  @override
  String get enterMobileNumber => 'Please enter your mobile number';
  @override
  String get enterOtp => 'Please enter the OTP';
  @override
  String smsOtpSent(String phone, String provider) => 'SMS OTP dispatched to $phone via $provider';
  @override
  String get smsProviderFallback => 'SMS provider';
  @override
  String otpSentWithCode(String phone, String otp) => 'OTP sent to $phone: $otp';
  @override
  String otpSent(String phone) => 'OTP sent to $phone';
  @override
  String unableToSendOtp(String error) => 'Unable to send OTP: $error';

  // CONTINUE / LOGIN
  @override
  String get continueSecurely => 'Continue securely';
  @override
  String get termsNotice => 'By continuing, you agree to our Terms & Privacy Policy';
  @override
  String get loginFailed => 'Login failed. Please try again.';
  @override
  String get loginNoUser => 'Login succeeded but no user information was returned.';

  // ID-SCAN SHEET
  @override
  String get scanDocumentWithCamera => 'Scan Document with Camera';
  @override
  String get scanDocumentWithCameraSubtitle => 'Align Pehchan ID or Aadhaar card in camera view';
  @override
  String get chooseIdFromFiles => 'Choose ID Card from Files';
  @override
  String get chooseIdFromFilesSubtitle => 'Select scanned PDF or JPG copy from device';
  @override
  String get documentSamplesPrompt =>
      'Or select official artisan card sample for instant verification:';
  @override
  String get samplePehchanCard => 'Pehchan ID Card';
  @override
  String get sampleAadhaarCard => 'Aadhaar Card';
  @override
  String get sampleWeaverCertificate => 'Weaver Certificate';
  @override
  String documentSourceCamera(String documentId) => 'Pehchan ID Camera Scan ($documentId)';
  @override
  String documentSourceFiles(String documentId) => 'Artisan Pehchan Card ($documentId)';
  @override
  String documentCaptureFailed(String error) => 'Camera capture failed: $error';

  @override
  String get aadhaarScanning => 'Scanning Aadhaar...';
}

class _AuthStringsHi extends AuthStrings {
  const _AuthStringsHi();

  // HEADER
  @override
  String get welcomeTooltip => 'भाषिणी से स्वागत संदेश सुनें';
  @override
  String get speakerSnackBarTitle => 'भाषिणी आवाज़ (हिंदी/अंग्रेज़ी)';
  @override
  String get brandName => 'कलासेतु';
  @override
  String get tagline => 'हाथों से बना, दिलों तक पहुँचा।';

  // ROLE SELECTION
  @override
  String get joiningAs => 'आप किस रूप में जुड़ रहे हैं?';
  @override
  String get roleArtisan => 'कारीगर';
  @override
  String get roleCustomer => 'ग्राहक';

  // PEHCHAN ID
  @override
  String get pehchanTitle => 'पहचान ID / आधार कार्ड';
  @override
  String get pehchanVerifiedBadge => 'सत्यापित';
  @override
  String get pehchanRequiredBadge => 'ज़रूरी';
  @override
  String pehchanVerifiedDetail(String pehchanId) =>
      'पहचान सत्यापित: $pehchanId (वस्त्र मंत्रालय, विकास आयुक्त हस्तशिल्प)';
  @override
  String get pehchanUploadInstruction =>
      'भारत सरकार का पहचान कारीगर कार्ड अपलोड करें। '
      'जल्दी डिजिटल सत्यापन के लिए आधार कार्ड भी चलेगा।';
  @override
  String get pehchanRescanButton => 'पहचान आईडी सत्यापित • दोबारा स्कैन करने के लिए दबाएँ';
  @override
  String get pehchanScanButton => 'कैमरे से पहचान आईडी स्कैन करने के लिए दबाएँ';
  @override
  String get pehchanScanSheetTitle => 'कारीगर पहचान आईडी स्कैन करें';
  @override
  String documentCaptured(String source) =>
      'दस्तावेज़ मिल गया ($source)। वस्त्र मंत्रालय से सत्यापन हो रहा है...';
  @override
  String get documentSourceFallback => 'कार्ड';
  @override
  String pehchanVerifiedMessage(String pehchanId) =>
      'पहचान कार्ड ($pehchanId) सत्यापित! कला: पारंपरिक मिट्टी के बर्तन';
  @override
  String pehchanVerificationFailed(String error) => 'पहचान आईडी का सत्यापन नहीं हो सका: $error';

  // MOBILE NUMBER & OTP
  @override
  String get mobileNumberLabel => 'मोबाइल नंबर';
  @override
  String get speakBhashini => 'बोलें (भाषिणी)';
  @override
  String get voiceHelpListening => 'भाषिणी आवाज़ सहायक: सुन रहे हैं... अपना मोबाइल नंबर बोलें।';
  @override
  String voiceHelpRecognized(String transcript) => 'भाषिणी ने सुना: $transcript';
  @override
  String get sendOtp => 'OTP भेजें';
  @override
  String get otpLabel => 'वन-टाइम पासवर्ड';
  @override
  String get resendOtp => 'दोबारा भेजें';
  @override
  String get enterMobileNumber => 'कृपया अपना मोबाइल नंबर लिखें';
  @override
  String get enterOtp => 'कृपया OTP लिखें';
  @override
  String smsOtpSent(String phone, String provider) => '$phone पर $provider से SMS OTP भेजा गया';
  @override
  String get smsProviderFallback => 'SMS सेवा';
  @override
  String otpSentWithCode(String phone, String otp) => '$phone पर OTP भेजा गया: $otp';
  @override
  String otpSent(String phone) => '$phone पर OTP भेजा गया';
  @override
  String unableToSendOtp(String error) => 'OTP नहीं भेजा जा सका: $error';

  // CONTINUE / LOGIN
  @override
  String get continueSecurely => 'सुरक्षित रूप से जारी रखें';
  @override
  String get termsNotice => 'आगे बढ़कर आप हमारी शर्तों और गोपनीयता नीति से सहमत होते हैं';
  @override
  String get loginFailed => 'लॉगिन नहीं हो सका। कृपया फिर से कोशिश करें।';
  @override
  String get loginNoUser => 'लॉगिन हो गया, पर उपयोगकर्ता की जानकारी नहीं मिली।';

  // ID-SCAN SHEET
  @override
  String get scanDocumentWithCamera => 'कैमरे से दस्तावेज़ स्कैन करें';
  @override
  String get scanDocumentWithCameraSubtitle => 'पहचान आईडी या आधार कार्ड को कैमरे के सामने सीधा रखें';
  @override
  String get chooseIdFromFiles => 'फ़ाइलों से आईडी कार्ड चुनें';
  @override
  String get chooseIdFromFilesSubtitle => 'फ़ोन से स्कैन की हुई PDF या JPG कॉपी चुनें';
  @override
  String get documentSamplesPrompt => 'या तुरंत सत्यापन के लिए सरकारी कारीगर कार्ड का नमूना चुनें:';
  @override
  String get samplePehchanCard => 'पहचान आईडी कार्ड';
  @override
  String get sampleAadhaarCard => 'आधार कार्ड';
  @override
  String get sampleWeaverCertificate => 'बुनकर प्रमाणपत्र';
  @override
  String documentSourceCamera(String documentId) => 'पहचान आईडी कैमरा स्कैन ($documentId)';
  @override
  String documentSourceFiles(String documentId) => 'कारीगर पहचान कार्ड ($documentId)';
  @override
  String documentCaptureFailed(String error) => 'कैमरे से स्कैन नहीं हो सका: $error';

  @override
  String get aadhaarScanning => 'आधार स्कैन हो रहा है...';
}
