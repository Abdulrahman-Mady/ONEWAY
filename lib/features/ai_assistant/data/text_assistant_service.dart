import 'package:cloud_functions/cloud_functions.dart';
import 'package:flutter/foundation.dart' show debugPrint;

/// Text-only fallback for the assistant (audit A11Y-04).
///
/// Typed questions normally go through the Gemini Live session. When that
/// session cannot start (microphone not allowed, daily limit, weak network,
/// service down), they are answered by the `assistantQuery` Cloud Function,
/// which needs no microphone and no audio at all.
class TextAssistantService {
  TextAssistantService._();

  /// Returns the reply text, or null when the server has no answer
  /// (`fallback: true`) or cannot be reached.
  static Future<String?> ask(
    String query, {
    required bool isEnglish,
    List<Map<String, String>> history = const [],
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return null;
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable(
            'assistantQuery',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 25)),
          )
          .call<Map<String, dynamic>>({
        'query': trimmed.length > 500 ? trimmed.substring(0, 500) : trimmed,
        'locale': isEnglish ? 'en' : 'ar',
        'history': history,
      });
      final data = result.data;
      if (data['fallback'] == true) return null;
      final reply = data['reply'];
      return reply is String && reply.trim().isNotEmpty ? reply.trim() : null;
    } catch (e) {
      debugPrint('TextAssistantService.ask failed: $e');
      return null;
    }
  }
}
