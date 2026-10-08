import 'package:flutter/material.dart';

import '../l10n/artisan_narration.dart';
import '../models/b2b_voice_turn_model.dart';
import '../theme/app_theme.dart';
import 'accessible_speaker_button.dart';
import 'active_voice_ripple.dart';
import 'narration_highlight.dart';

/// Where the artisan is in the B2B / bulk-selling voice setup.
enum B2BSetupPhase { offer, collecting, preview, confirmed }

/// "💼 थोक में बेचें?" — the B2B voice-setup card shown after the retail
/// pricing boxes. Purely presentational: every value comes from the
/// backend's B2B voice-turn responses, held by the parent screen, and every
/// action is a callback, so the parent owns the (shared) mic lifecycle.
class B2BSetupCard extends StatelessWidget {
  final B2BSetupPhase phase;
  final String productName;

  final int? availableQty;
  final int? productionDays;
  final int? minOrderQty;
  final double? bulkPrice;
  final bool? unitCostKnown;

  /// The retail price was edited after the bulk price was calculated.
  final bool priceStale;

  /// The fixed Hindi question currently being asked (from the backend).
  final String? currentQuestion;

  /// Why the last answer was not accepted (backend's Hindi message).
  final String? answerErrorMessage;

  /// The request itself failed (network/server) — shows a retry button.
  final String? requestErrorMessage;

  final bool isRecording;
  final bool isBusy;
  final bool isSpeaking;
  final bool micEnabled;

  final String summaryToRead;

  final VoidCallback onEnable;
  final VoidCallback onMicTap;
  final VoidCallback onRetry;
  final VoidCallback onCancel;
  final ValueChanged<String> onChangeField;
  final VoidCallback onConfirm;
  final VoidCallback onEditAgain;
  final VoidCallback onRefreshPrice;
  final VoidCallback onListenSummary;

  const B2BSetupCard({
    super.key,
    required this.phase,
    required this.productName,
    required this.summaryToRead,
    required this.onEnable,
    required this.onMicTap,
    required this.onRetry,
    required this.onCancel,
    required this.onChangeField,
    required this.onConfirm,
    required this.onEditAgain,
    required this.onRefreshPrice,
    required this.onListenSummary,
    this.availableQty,
    this.productionDays,
    this.minOrderQty,
    this.bulkPrice,
    this.unitCostKnown,
    this.priceStale = false,
    this.currentQuestion,
    this.answerErrorMessage,
    this.requestErrorMessage,
    this.isRecording = false,
    this.isBusy = false,
    this.isSpeaking = false,
    this.micEnabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: phase == B2BSetupPhase.confirmed ? AppTheme.sageGreen : AppTheme.goldLight,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: phase == B2BSetupPhase.confirmed
              ? AppTheme.forestGreen.withValues(alpha: 0.4)
              : AppTheme.mustardGold.withValues(alpha: 0.45),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(),
          const SizedBox(height: 12),
          switch (phase) {
            B2BSetupPhase.offer => _offer(),
            B2BSetupPhase.collecting => _collecting(),
            B2BSetupPhase.preview => _preview(),
            B2BSetupPhase.confirmed => _confirmed(),
          },
        ],
      ),
    );
  }

  Widget _header() {
    final title = phase == B2BSetupPhase.confirmed ? '💼 थोक बिक्री तैयार' : '💼 थोक में बेचें?';
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: AppTheme.textDark),
          ),
        ),
        if (phase == B2BSetupPhase.collecting || phase == B2BSetupPhase.preview)
          TextButton(
            onPressed: isBusy ? null : onCancel,
            child: const Text('रद्द करें'),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------- offer

  Widget _offer() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'दुकानदार और कंपनियाँ एक साथ कई पीस खरीद सकते हैं। बस तीन आसान सवाल।',
          style: TextStyle(fontSize: 12, color: AppTheme.textMuted, height: 1.4),
        ),
        const SizedBox(height: 12),
        NarrationHighlightTarget(
          id: NarrationTargets.b2bYes,
          child: SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: micEnabled ? onEnable : null,
              style: _primaryStyle(AppTheme.mustardGold),
              icon: const Icon(Icons.storefront, size: 20),
              label: const Text('हाँ, थोक में बेचें',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------- collecting

  Widget _collecting() {
    final micLabel = isRecording
        ? 'सुन रहे हैं... रुकने के लिए दबाएँ'
        : isSpeaking
            ? 'सवाल पूछा जा रहा है...'
            : isBusy
                ? 'समझ रहे हैं...'
                : 'जवाब बोलें';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (currentQuestion != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.record_voice_over, size: 18, color: AppTheme.mustardGold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    currentQuestion!,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textDark),
                  ),
                ),
              ],
            ),
          ),
        if (answerErrorMessage != null) ...[
          const SizedBox(height: 8),
          _notice(answerErrorMessage!, AppTheme.terracotta, Icons.info_outline),
        ],
        if (requestErrorMessage != null) ...[
          const SizedBox(height: 8),
          _notice(requestErrorMessage!, AppTheme.terracotta, Icons.wifi_off),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: isBusy ? null : onRetry,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('फिर से कोशिश करें'),
          ),
        ],
        if (availableQty != null || productionDays != null || minOrderQty != null) ...[
          const SizedBox(height: 10),
          if (availableQty != null) _collectedValue('कुल पीस', '$availableQty पीस'),
          if (productionDays != null) _collectedValue('तैयार होने में', '$productionDays दिन'),
          if (minOrderQty != null) _collectedValue('कम से कम ऑर्डर', '$minOrderQty पीस'),
        ],
        const SizedBox(height: 14),
        Center(
          child: ActiveVoiceRipple(
            isActive: isRecording,
            ringColor: AppTheme.mustardGold,
            child: SizedBox(
              width: 64,
              height: 64,
              child: ElevatedButton(
                onPressed: (micEnabled && !isBusy && !isSpeaking) || isRecording ? onMicTap : null,
                style: ElevatedButton.styleFrom(
                  shape: const CircleBorder(),
                  padding: EdgeInsets.zero,
                  backgroundColor: isRecording ? AppTheme.terracotta : AppTheme.forestGreen,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTheme.forestGreen.withValues(alpha: 0.45),
                ),
                child: Icon(
                  isRecording ? Icons.mic : (isBusy ? Icons.hourglass_top : Icons.mic_none),
                  size: 28,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(micLabel, style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
        ),
      ],
    );
  }

  Widget _collectedValue(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          const Icon(Icons.check_circle, size: 14, color: AppTheme.forestGreen),
          const SizedBox(width: 6),
          Text('$label: ', style: const TextStyle(fontSize: 12, color: AppTheme.textMuted)),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppTheme.textDark)),
        ],
      ),
    );
  }

  // -------------------------------------------------------------- preview

  Widget _preview() {
    final canConfirm = bulkPrice != null && !priceStale;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryTable(showChange: true),
        if (priceStale) ...[
          const SizedBox(height: 10),
          _notice('आपने दाम बदला है — थोक कीमत फिर से निकालें।', AppTheme.terracotta, Icons.price_change),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: isBusy ? null : onRefreshPrice,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('थोक कीमत फिर से निकालें'),
          ),
        ],
        if (requestErrorMessage != null) ...[
          const SizedBox(height: 8),
          _notice(requestErrorMessage!, AppTheme.terracotta, Icons.wifi_off),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            AccessibleSpeakerButton(
              textToRead: summaryToRead,
              tooltip: 'सुनें',
              size: 40,
              onSpeak: onListenSummary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: canConfirm && !isBusy ? onConfirm : null,
                  style: _primaryStyle(AppTheme.forestGreen),
                  icon: const Icon(Icons.check, size: 20),
                  label: const Text('ठीक है, पक्का करें',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _confirmed() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryTable(showChange: false),
        const SizedBox(height: 10),
        Row(
          children: [
            const Icon(Icons.check_circle, color: AppTheme.forestGreen, size: 22),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'पक्का हो गया। उत्पाद प्रकाशित करते समय जोड़ा जाएगा।',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.forestGreen),
              ),
            ),
            TextButton(onPressed: onEditAgain, child: const Text('बदलें')),
          ],
        ),
      ],
    );
  }

  Widget _summaryTable({required bool showChange}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            productName.isEmpty ? 'आपका उत्पाद' : productName,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTheme.textDark),
          ),
          const Divider(height: 16),
          _row('उपलब्ध (Available)', '${availableQty ?? '—'} पीस', 'आपने बताया',
              showChange ? B2BField.availableQty : null),
          _row('कम से कम ऑर्डर (Minimum order)', '${minOrderQty ?? '—'} पीस', 'आपने बताया',
              showChange ? B2BField.minOrderQty : null),
          _row('तैयार होने में (Production)', '${productionDays ?? '—'} दिन', 'आपने बताया',
              showChange ? B2BField.productionDays : null),
          _row(
            'थोक कीमत (Bulk price)',
            bulkPrice == null ? 'नहीं निकल सकी' : '₹${bulkPrice!.round()} / पीस',
            'हिसाब से',
            null,
            highlight: true,
          ),
          if (bulkPrice != null && unitCostKnown == false)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text(
                'लागत पता नहीं है, इसलिए थोक कीमत = आपका दाम (कोई छूट नहीं)।',
                style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(String label, String value, String source, String? changeField, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      value,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: highlight ? AppTheme.terracotta : AppTheme.textDark,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _sourceChip(source),
                  ],
                ),
              ],
            ),
          ),
          if (changeField != null)
            TextButton(
              onPressed: isBusy ? null : () => onChangeField(changeField),
              child: const Text('बदलें'),
            ),
        ],
      ),
    );
  }

  Widget _sourceChip(String source) {
    final artisan = source == 'आपने बताया';
    final color = artisan ? AppTheme.forestGreen : AppTheme.navyIndigo;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(source, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
    );
  }

  Widget _notice(String text, Color color, IconData icon) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
        ),
      ],
    );
  }

  ButtonStyle _primaryStyle(Color color) {
    return ElevatedButton.styleFrom(
      backgroundColor: color,
      foregroundColor: Colors.white,
      disabledBackgroundColor: color.withValues(alpha: 0.45),
      disabledForegroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      elevation: 0,
    );
  }
}
