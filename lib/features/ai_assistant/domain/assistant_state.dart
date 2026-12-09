/// Visual & lifecycle states of the OneWay Live Voice Assistant.
///
/// Maps directly to the 4 primary user-facing states:
/// - [ready]: Tap and talk ("جاهز للاستماع")
/// - [listening]: User is speaking ("بيسمعك")
/// - [thinking]: Executing a tool or understanding ("بيفهم طلبك")
/// - [speaking]: Streaming Egyptian Arabic audio reply ("بيرد عليك")
/// Plus transient [connecting] and [error] states.
enum AssistantVisualState {
  ready,
  connecting,
  listening,
  thinking,
  speaking,
  error,
}

/// Security tier controlling how an AI tool call is executed.
enum ActionSecurityTier {
  /// Pure read/search query — executes immediately.
  read,

  /// Screen navigation or benign UI setting — executes immediately.
  navigate,

  /// Modifies or creates user/community data — requires explicit confirmation.
  confirmWrite,

  /// High-impact action (e.g. Emergency SOS) — guarded and audited.
  sensitive,
}

/// Session bootstrap returned by the Firebase Cloud Function
/// `createLiveAssistantSession`. Never contains the permanent Gemini API key.
class LiveSessionBootstrap {
  const LiveSessionBootstrap({
    required this.token,
    required this.wsUrl,
    required this.model,
    required this.apiVersion,
    required this.role,
    this.expiresAt,
    this.displayName = '',
    this.governorate = '',
    this.mobilityType = '',
  });

  final String token;
  final String wsUrl;
  final String model;
  final String apiVersion;
  final String role;
  final DateTime? expiresAt;
  final String displayName;
  final String governorate;
  final String mobilityType;

  bool get isAdmin => role == 'admin' || role == 'superAdmin';
  bool get isBusinessOwner => role == 'businessOwner' || isAdmin;

  factory LiveSessionBootstrap.fromMap(Map<String, dynamic> map) {
    final profile = map['userProfile'] is Map
        ? Map<String, dynamic>.from(map['userProfile'] as Map)
        : const <String, dynamic>{};
    final rawExpires = map['expiresAt'] as String?;
    return LiveSessionBootstrap(
      token: (map['token'] as String? ?? '').trim(),
      wsUrl: (map['wsUrl'] as String? ?? '').trim(),
      model: (map['model'] as String? ??
              'models/gemini-2.5-flash-native-audio-preview-12-2025')
          .trim(),
      apiVersion: (map['apiVersion'] as String? ?? 'v1alpha').trim(),
      role: (map['role'] as String? ?? 'user').trim(),
      expiresAt: rawExpires != null ? DateTime.tryParse(rawExpires) : null,
      displayName: (profile['displayName'] as String? ?? '').trim(),
      governorate: (profile['governorate'] as String? ?? '').trim(),
      mobilityType: (profile['mobilityType'] as String? ?? '').trim(),
    );
  }
}
