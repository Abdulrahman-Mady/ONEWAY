import 'package:cloud_functions/cloud_functions.dart';

import '../domain/assistant_state.dart';

/// Requests a short-lived, single-use Gemini Live ephemeral token from our
/// Firebase Cloud Function (`createLiveAssistantSession`).
///
/// The permanent `GEMINI_API_KEY` stays strictly on the server in Firebase
/// Secret Manager and is never bundled in the Flutter app.
class LiveTokenService {
  LiveTokenService._();

  /// Injectable override for deterministic unit & widget tests.
  static Future<LiveSessionBootstrap> Function({required String locale})?
      testProvider;

  static Future<LiveSessionBootstrap> createSession({
    required String locale,
  }) async {
    if (testProvider != null) {
      return testProvider!(locale: locale);
    }

    final callable = FirebaseFunctions.instance.httpsCallable(
      'createLiveAssistantSession',
      options: HttpsCallableOptions(timeout: const Duration(seconds: 20)),
    );

    final result = await callable.call<dynamic>({'locale': locale});
    final raw = result.data;
    if (raw is! Map) {
      throw StateError('Invalid live session payload returned by server.');
    }

    final bootstrap = LiveSessionBootstrap.fromMap(
      Map<String, dynamic>.from(raw),
    );
    if (bootstrap.token.isEmpty || bootstrap.wsUrl.isEmpty) {
      throw StateError('Server did not return a valid live session token.');
    }
    return bootstrap;
  }
}
