// Typed client model for the backend's stateless
// `POST /api/ai/kalasathi/turn` (KalaSathi voice assistant).
//
// The backend stores no conversation: the client keeps the recent messages
// and sends them back on every turn.

/// One message in the KalaSathi conversation, kept in memory by the screen.
class KalaSathiMessage {
  static const String user = 'user';
  static const String assistant = 'assistant';

  final String role;

  /// What was actually said (user) or will be spoken (assistant), in Hindi.
  final String textHi;

  /// English reference transcript returned by the backend (display only).
  final String? textEn;

  const KalaSathiMessage({
    required this.role,
    required this.textHi,
    this.textEn,
  });

  /// The wire shape of one `history` item. The English reference never goes
  /// back to the model.
  Map<String, dynamic> toHistoryJson() => {'role': role, 'text_hi': textHi};
}

class KalaSathiTurnResult {
  final String replyHi;
  final String replyEn;
  final String userTextEn;

  const KalaSathiTurnResult({
    required this.replyHi,
    required this.replyEn,
    required this.userTextEn,
  });

  /// Throws [FormatException] unless the backend reported success with all
  /// three non-empty strings — a partial reply is never shown as an answer.
  factory KalaSathiTurnResult.fromJson(Map<String, dynamic> json) {
    String required(String key) {
      final value = json[key];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('KalaSathi response missing "$key"');
      }
      return value.trim();
    }

    if (json['status'] != 'success') {
      throw const FormatException('KalaSathi response is not a success');
    }
    return KalaSathiTurnResult(
      replyHi: required('reply_hi'),
      replyEn: required('reply_en'),
      userTextEn: required('user_text_en'),
    );
  }
}

/// Success with a [result], or a failure with an honest [errorMessage].
class KalaSathiTurnOutcome {
  final KalaSathiTurnResult? result;
  final String? errorMessage;

  const KalaSathiTurnOutcome.success(KalaSathiTurnResult this.result)
      : errorMessage = null;

  const KalaSathiTurnOutcome.failed(String this.errorMessage) : result = null;

  bool get isSuccess => result != null;
}
