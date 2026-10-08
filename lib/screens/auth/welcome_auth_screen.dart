import 'dart:io' show File;

import 'package:flutter/foundation.dart' show Uint8List, kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../config/demo_config.dart';
import '../../l10n/artisan_narration.dart';
import '../../l10n/auth_strings.dart';
import '../../theme/app_theme.dart';
import '../../models/user_model.dart';
import '../../providers/app_state.dart';
import '../../services/api_service.dart';
import '../../services/camera_picker_service.dart';
import '../../services/ai_simulation_service.dart';
import '../../widgets/decorative_background.dart';
import '../../widgets/narration_highlight.dart';
import '../../widgets/narration_speaker_button.dart';
import '../artisan/artisan_dashboard_screen.dart';
import '../customer/customer_home_screen.dart';

class WelcomeAuthScreen extends StatefulWidget {
  const WelcomeAuthScreen({super.key});

  @override
  State<WelcomeAuthScreen> createState() => _WelcomeAuthScreenState();
}

class _WelcomeAuthScreenState extends State<WelcomeAuthScreen> {
  // Both fields start empty: the Aadhaar demo scan (camera icon) or the
  // user fills them.
  final TextEditingController _phoneController = TextEditingController();

  final TextEditingController _otpController = TextEditingController();

  bool _isLoading = false;
  bool _isSendingOtp = false;

  bool _isPehchanVerified = false;
  String? _pehchanIdCode;
  bool _isVerifyingPehchan = false;

  // ============================================================
  // AADHAAR DEMO SCAN STATE
  // ============================================================
  //
  // Demo only: no OCR. The "scan" fills in the main demo artisan's existing
  // account number, from the local, git-ignored demo_config.json (DemoConfig).
  static const Duration _aadhaarScanDuration = Duration(milliseconds: 1600);

  bool _isScanningAadhaar = false;

  // The captured photo, kept in memory only while the scan overlay shows it.
  Uint8List? _aadhaarPhoto;

  // ============================================================
  // LOCAL UI ROLE SELECTION
  // ============================================================
  //
  // This stores the role selected by the user before login.
  //
  // This role is now passed to AppState and then to the backend
  // during login.
  UserRoleType _selectedRole = UserRoleType.artisan;

  // Auth screen text in the language chosen at first launch (see
  // AuthStrings); set at the start of every build, so the handlers always
  // use the current one.
  late AuthStrings _strings;

  @override
  void dispose() {
    _phoneController.dispose();
    _otpController.dispose();
    super.dispose();
  }

  // ============================================================
  // SEND OTP
  // ============================================================

  void _handleSendOtp() async {
    final phoneText = _phoneController.text.trim();

    if (phoneText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterMobileNumber),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSendingOtp = true);

    try {
      final phone = '+91 $phoneText';

      final res = await ApiService.requestOtp(phone);

      final otpCode = res['debug_otp']?.toString();
      final isSms = res['sms_sent'] == true;

      if (!mounted) return;

      setState(() {
        _isSendingOtp = false;

        // Only auto-fill if backend actually provided
        // a debug OTP.
        if (otpCode != null && otpCode.isNotEmpty) {
          _otpController.text = otpCode;
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isSms
                ? _strings.smsOtpSent(phone, '${res["provider"] ?? _strings.smsProviderFallback}')
                : otpCode != null
                    ? _strings.otpSentWithCode(phone, otpCode)
                    : _strings.otpSent(phone),
          ),
          backgroundColor: AppTheme.forestGreen,
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() => _isSendingOtp = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.unableToSendOtp(e.toString()),
          ),
          backgroundColor: Colors.redAccent,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  // ============================================================
  // AADHAAR DEMO SCAN (camera icon)
  // ============================================================
  //
  // Front-end demo: the camera photo stays on the device (shown only in
  // the scan overlay, never uploaded, no OCR). After a short scan the phone
  // field gets [DemoConfig.aadhaarPhone] and the OTP field the fresh random OTP
  // the existing /auth/request-otp returns, so the existing Continue/login
  // flow accepts it. Nothing logs in or navigates here.

  Future<void> _handleScanAadhaarDemo() async {
    // Built without demo_config.json: there is no demo number to fill in.
    final phoneText = DemoConfig.aadhaarPhone;
    if (phoneText.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Demo phone number not configured: run with '
            '--dart-define-from-file=demo_config.json',
          ),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    final XFile? photo;
    try {
      photo = await ImagePicker().pickImage(source: ImageSource.camera);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.documentCaptureFailed(e.toString())),
          backgroundColor: AppTheme.terracotta,
        ),
      );
      return;
    }

    // The user backed out of the camera.
    if (photo == null || !mounted) return;

    final bytes = await photo.readAsBytes();
    _deleteLocalPhoto(photo);
    if (!mounted) return;

    setState(() {
      _isScanningAadhaar = true;
      _aadhaarPhoto = bytes;
    });

    String? otp;
    Object? otpError;

    await Future.wait([
      Future<void>.delayed(_aadhaarScanDuration),
      ApiService.requestOtp('+91 $phoneText').then<void>(
        (res) => otp = res['debug_otp']?.toString(),
        onError: (Object e) => otpError = e,
      ),
    ]);

    if (!mounted) return;

    final validOtp = otp != null && RegExp(r'^\d{6}$').hasMatch(otp!);

    setState(() {
      _isScanningAadhaar = false;
      _aadhaarPhoto = null;
      _phoneController.text = phoneText;
      _otpController.text = validOtp ? otp! : '';
    });

    if (otpError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.unableToSendOtp(otpError.toString())),
          backgroundColor: Colors.redAccent,
          duration: const Duration(seconds: 4),
        ),
      );
    } else if (!validOtp) {
      // An SMS provider sent the code instead: the user types it.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.otpSent('+91 $phoneText')),
          backgroundColor: AppTheme.forestGreen,
        ),
      );
    }
  }

  /// Removes the camera's temporary copy of the photo (none on web).
  static void _deleteLocalPhoto(XFile photo) {
    if (kIsWeb) return;
    File(photo.path).delete().ignore();
  }

  // ============================================================
  // PEHCHAN ID
  // ============================================================

  // Kept unchanged, but the login camera icon now runs the Aadhaar demo
  // scan above instead, so nothing calls this during the demo.
  // ignore: unused_element
  void _handleScanPehchanId() async {
    // The camera icon opens the device camera directly (no choice sheet).
    final result = await CameraPickerService.captureWithCamera(
      context,
      documentStrings: _strings,
      isDocumentScan: true,
    );

    if (result == null || !mounted) return;

    setState(() {
      _isVerifyingPehchan = true;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _strings.documentCaptured(
            result.sourceDescription ?? _strings.documentSourceFallback,
          ),
        ),
        backgroundColor: AppTheme.forestGreen,
        duration: const Duration(seconds: 2),
      ),
    );

    try {
      final verifyRes = await ApiService.verifyPehchanId(
        documentUrl: result.imageUrl,
        pehchanId: result.documentId ?? 'ID-ART-8821',
        artisanName: 'Asha Devi',
        phone: '+91 ${_phoneController.text.trim()}',
      );

      if (!mounted) return;

      setState(() {
        _isVerifyingPehchan = false;
        _isPehchanVerified = true;
        _pehchanIdCode =
            verifyRes['pehchan_id']?.toString() ?? 'ID-ART-8821';
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(
                Icons.verified,
                color: Colors.white,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _strings.pehchanVerifiedMessage('$_pehchanIdCode'),
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: AppTheme.forestGreen,
          duration: const Duration(seconds: 3),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isVerifyingPehchan = false;
        _isPehchanVerified = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.pehchanVerificationFailed(e.toString()),
          ),
          backgroundColor: Colors.redAccent,
          duration: const Duration(seconds: 4),
        ),
      );
    }
  }

  // ============================================================
  // VOICE HELP
  // ============================================================

  void _handleVoiceHelp() async {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _strings.voiceHelpListening,
        ),
        backgroundColor: AppTheme.forestGreen,
        duration: const Duration(seconds: 2),
      ),
    );

    final transcript =
        await AiSimulationService.transcribeVoice(
      languageCode: 'hi',
    );

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.voiceHelpRecognized(transcript),
          ),
          backgroundColor: AppTheme.forestGreen,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  // ============================================================
  // CONTINUE / LOGIN
  // ============================================================

  Future<void> _handleContinue() async {
    final phone = '+91 ${_phoneController.text.trim()}';
    final otp = _otpController.text.trim();

    if (_phoneController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterMobileNumber),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    if (otp.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_strings.enterOtp),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isLoading = true);

    final appState = Provider.of<AppState>(
      context,
      listen: false,
    );

    // ==========================================================
    // IMPORTANT:
    //
    // Pass the role selected by the user to AppState.
    //
    // AppState will convert it into:
    // "artisan" or "customer"
    //
    // and send it to the backend.
    // ==========================================================

    final loginSuccessful = await appState.loginWithOtp(
      phone,
      otp,
      _selectedRole,
    );

    if (!mounted) return;

    setState(() => _isLoading = false);

    // ==========================================================
    // LOGIN FAILED
    // ==========================================================

    if (!loginSuccessful) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            appState.authError ?? _strings.loginFailed,
          ),
          backgroundColor: Colors.redAccent,
          duration: const Duration(seconds: 4),
        ),
      );

      return;
    }

    // ==========================================================
    // BACKEND ROLE IS NOW AUTHORITATIVE
    // ==========================================================

    final user = appState.currentUser;

    if (user == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _strings.loginNoUser,
          ),
          backgroundColor: Colors.redAccent,
        ),
      );

      return;
    }

    // ==========================================================
    // NAVIGATE USING BACKEND USER ROLE
    // ==========================================================

    switch (user.role) {
      case UserRoleType.artisan:
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (context) =>
                const ArtisanDashboardScreen(),
          ),
        );
        break;

      case UserRoleType.customer:
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (context) =>
                const CustomerHomeScreen(),
          ),
        );
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    _strings = AuthStrings.of(context);

    // The pre-login role selection is controlled by _selectedRole.
    //
    // AppState.currentRole represents the authenticated role
    // after login.

    final isArtisanSelected =
        _selectedRole == UserRoleType.artisan;

    return Scaffold(
      body: Stack(
        children: [
      DecorativeBackground(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(
            horizontal: 28,
            vertical: 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 16),

              // ==================================================
              // TOP ROW / ACCESSIBILITY
              // ==================================================

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  NarrationHighlightTarget(
                    id: NarrationTargets.speaker,
                    shape: BoxShape.circle,
                    child: NarrationSpeakerButton(
                      segments: ArtisanNarration.loginSegments,
                      tooltip: _strings.welcomeTooltip,
                      size: 38,
                      glowColor: AppTheme.terracotta,
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // ==================================================
              // ROLE SELECTION
              // ==================================================

              Text(
                _strings.joiningAs,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textDark,
                ),
              ),

              const SizedBox(height: 16),

              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // ARTISAN
                  _buildRoleCircle(
                    highlightId: NarrationTargets.roleArtisan,
                    title: _strings.roleArtisan,
                    icon: Icons.gavel_rounded,
                    isSelected: isArtisanSelected,
                    onTap: () {
                      setState(() {
                        _selectedRole =
                            UserRoleType.artisan;
                      });
                    },
                  ),

                  const SizedBox(width: 24),

                  // CUSTOMER
                  _buildRoleCircle(
                    highlightId: NarrationTargets.roleCustomer,
                    title: _strings.roleCustomer,
                    icon: Icons.shopping_cart_outlined,
                    isSelected: !isArtisanSelected,
                    onTap: () {
                      setState(() {
                        _selectedRole =
                            UserRoleType.customer;
                      });
                    },
                  ),
                ],
              ),

              const SizedBox(height: 28),

              // ==================================================
              // PEHCHAN ID
              // ==================================================

              if (isArtisanSelected) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _isPehchanVerified
                        ? const Color(0xFFEFF8F1)
                        : const Color(0xFFFDF7F3),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: _isPehchanVerified
                          ? const Color(0xFF70B888)
                          : const Color(0xFFE4AE9B),
                      width: 1.3,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment:
                        CrossAxisAlignment.start,
                    children: [
                      Text(
                        _strings.pehchanTitle,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark,
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Only the camera icon: it starts the Aadhaar demo
                      // scan; a check mark once verified.
                      Center(
                        child: NarrationHighlightTarget(
                        id: NarrationTargets.idPhoto,
                        shape: BoxShape.circle,
                        child: IconButton(
                          key: const Key('pehchan-scan-camera'),
                          onPressed:
                              _isVerifyingPehchan || _isScanningAadhaar
                                  ? null
                                  : _handleScanAadhaarDemo,
                          iconSize: 40,
                          tooltip: _isPehchanVerified
                              ? _strings.pehchanRescanButton
                              : _strings.pehchanScanButton,
                          color: _isPehchanVerified
                              ? AppTheme.forestGreen
                              : AppTheme.terracotta,
                          icon: _isVerifyingPehchan
                              ? const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child:
                                      CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : Icon(
                                  _isPehchanVerified
                                      ? Icons
                                          .check_circle_outline
                                      : Icons
                                          .camera_alt_outlined,
                                ),
                        ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 20),
              ],

              // ==================================================
              // MOBILE NUMBER
              // ==================================================

              Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment:
                        MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _strings.mobileNumberLabel,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textDark,
                        ),
                      ),
                      GestureDetector(
                        onTap: _handleVoiceHelp,
                        child: Row(
                          children: [
                            const Icon(
                              Icons.mic,
                              size: 14,
                              color: AppTheme.forestGreen,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              _strings.speakBhashini,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color:
                                    AppTheme.forestGreen,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 8),

                  NarrationHighlightTarget(
                    id: NarrationTargets.phone,
                    child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius:
                          BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.borderLight,
                        width: 1.2,
                      ),
                    ),
                    padding:
                        const EdgeInsets.symmetric(
                      horizontal: 14,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.smartphone_outlined,
                          color: AppTheme.textMuted,
                          size: 20,
                        ),

                        const SizedBox(width: 10),

                        const Text(
                          '+91 ',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textDark,
                          ),
                        ),

                        Expanded(
                          child: TextField(
                            controller: _phoneController,
                            keyboardType:
                                TextInputType.phone,
                            style: const TextStyle(
                              fontSize: 15,
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.w500,
                            ),
                            decoration:
                                const InputDecoration(
                              hintText: '98765 43210',
                              border: InputBorder.none,
                              enabledBorder:
                                  InputBorder.none,
                              focusedBorder:
                                  InputBorder.none,
                              contentPadding:
                                  EdgeInsets.symmetric(
                                vertical: 14,
                              ),
                            ),
                          ),
                        ),

                        SizedBox(
                          height: 36,
                          child: ElevatedButton(
                            onPressed: _isSendingOtp
                                ? null
                                : _handleSendOtp,
                            style:
                                ElevatedButton.styleFrom(
                              backgroundColor:
                                  AppTheme.terracotta,
                              foregroundColor:
                                  Colors.white,
                              elevation: 0,
                              padding:
                                  const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              shape:
                                  RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(10),
                              ),
                            ),
                            child: _isSendingOtp
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child:
                                        CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    _strings.sendOtp,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight:
                                          FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              // ==================================================
              // OTP
              // ==================================================

              Column(
                crossAxisAlignment:
                    CrossAxisAlignment.start,
                children: [
                  Text(
                    _strings.otpLabel,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textDark,
                    ),
                  ),

                  const SizedBox(height: 8),

                  NarrationHighlightTarget(
                    id: NarrationTargets.otp,
                    child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius:
                          BorderRadius.circular(16),
                      border: Border.all(
                        color: AppTheme.borderLight,
                        width: 1.2,
                      ),
                    ),
                    padding:
                        const EdgeInsets.symmetric(
                      horizontal: 16,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.shield_outlined,
                          color: AppTheme.textMuted,
                          size: 20,
                        ),

                        const SizedBox(width: 12),

                        Expanded(
                          child: TextField(
                            controller: _otpController,
                            keyboardType:
                                TextInputType.number,
                            style: const TextStyle(
                              fontSize: 16,
                              letterSpacing: 4.0,
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                            ),
                            decoration:
                                const InputDecoration(
                              hintText: '••••••',
                              border: InputBorder.none,
                              enabledBorder:
                                  InputBorder.none,
                              focusedBorder:
                                  InputBorder.none,
                              contentPadding:
                                  EdgeInsets.symmetric(
                                vertical: 14,
                              ),
                            ),
                          ),
                        ),

                        TextButton(
                          onPressed: _isSendingOtp
                              ? null
                              : _handleSendOtp,
                          child: Text(
                            _strings.resendOtp,
                            style: const TextStyle(
                              color: AppTheme.terracotta,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                ],
              ),

              const SizedBox(height: 28),

              // ==================================================
              // CONTINUE
              // ==================================================

              NarrationHighlightTarget(
                id: NarrationTargets.continueButton,
                child: SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed:
                      _isLoading ? null : _handleContinue,
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        AppTheme.terracotta,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(16),
                    ),
                    elevation: 1,
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child:
                              CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.2,
                          ),
                        )
                      : Text(
                          _strings.continueSecurely,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                          ),
                        ),
                ),
              ),
              ),

              const SizedBox(height: 22),

              Text(
                _strings.termsNotice,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textMuted,
                ),
                textAlign: TextAlign.center,
              ),

              const SizedBox(height: 20),
            ],
          ),
        ),
      ),

          // Aadhaar demo scan overlay (between capture and auto-fill).
          if (_isScanningAadhaar)
            _AadhaarScanOverlay(
              photo: _aadhaarPhoto,
              label: _strings.aadhaarScanning,
            ),
        ],
      ),
    );
  }

  // ============================================================
  // ROLE CIRCLE
  // ============================================================

  Widget _buildRoleCircle({
    required String highlightId,
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return NarrationHighlightTarget(
      id: highlightId,
      shape: BoxShape.circle,
      child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 110,
        height: 110,
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.terracotta
              : Colors.white,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected
                ? AppTheme.terracotta
                : AppTheme.borderLight,
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? AppTheme.terracotta.withValues(
                      alpha: 0.35,
                    )
                  : Colors.black.withValues(
                      alpha: 0.04,
                    ),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Column(
          mainAxisAlignment:
              MainAxisAlignment.center,
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isSelected
                    ? Colors.white
                    : AppTheme.textDark,
                letterSpacing: 0.5,
              ),
            ),

            const SizedBox(height: 8),

            Icon(
              icon,
              size: 28,
              color: isSelected
                  ? Colors.white
                  : AppTheme.textDark,
            ),
          ],
        ),
      ),
      ),
    );
  }
}
// ============================================================
// AADHAAR DEMO SCAN OVERLAY
// ============================================================

/// Dims the login screen and shows the captured photo in a card frame with
/// a moving scan line and the "Scanning Aadhaar..." label. Blocks taps
/// while visible.
class _AadhaarScanOverlay extends StatefulWidget {
  const _AadhaarScanOverlay({
    required this.photo,
    required this.label,
  });

  final Uint8List? photo;
  final String label;

  @override
  State<_AadhaarScanOverlay> createState() => _AadhaarScanOverlayState();
}

class _AadhaarScanOverlayState extends State<_AadhaarScanOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanLine = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _scanLine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const placeholder = Center(
      child: Icon(
        Icons.badge_outlined,
        size: 56,
        color: AppTheme.textMuted,
      ),
    );

    return Positioned.fill(
      key: const Key('aadhaar-scan-overlay'),
      child: ColoredBox(
        color: Colors.black.withValues(alpha: 0.55),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Aadhaar card proportions (85.6 x 54 mm).
              Container(
                width: 280,
                height: 177,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppTheme.terracotta,
                    width: 2,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (widget.photo != null)
                        Image.memory(
                          widget.photo!,
                          fit: BoxFit.cover,
                          cacheWidth: 600,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => placeholder,
                        )
                      else
                        placeholder,
                      AnimatedBuilder(
                        animation: _scanLine,
                        builder: (context, _) => Align(
                          alignment: Alignment(0, -1 + 2 * _scanLine.value),
                          child: Container(
                            height: 3,
                            decoration: BoxDecoration(
                              color: AppTheme.terracotta,
                              boxShadow: [
                                BoxShadow(
                                  color: AppTheme.terracotta
                                      .withValues(alpha: 0.6),
                                  blurRadius: 12,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    widget.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
