import '/backend/schema/places_record.dart';
import '/features/accessibility/accessibility_score.dart';
import 'assistant_state.dart';

/// Verified place result enriched with personalized accessibility compatibility
/// and optional distance from the user's current GPS position.
class AssistantPlaceItem {
  const AssistantPlaceItem({
    required this.place,
    required this.compatibility,
    this.distanceKm,
  });

  final PlacesRecord place;
  final CompatibilityResult compatibility;
  final double? distanceKm;

  String? formattedDistance({required bool isEnglish}) {
    if (distanceKm == null) return null;
    if (distanceKm! < 1.0) {
      final meters = (distanceKm! * 1000).round();
      return isEnglish ? '${meters}m away' : 'على بُعد $meters متر';
    }
    final km = distanceKm!.toStringAsFixed(1);
    return isEnglish ? '$km km away' : 'على بُعد $km كم';
  }
}

/// Represents a write/create/sensitive tool call paused until the user reviews
/// the summary and explicitly confirms it.
class PendingActionConfirmation {
  const PendingActionConfirmation({
    required this.id,
    required this.toolCallId,
    required this.toolName,
    required this.tier,
    required this.titleAr,
    required this.titleEn,
    required this.summaryAr,
    required this.summaryEn,
    required this.details,
    required this.payload,
  });

  final String id;
  final String toolCallId;
  final String toolName;
  final ActionSecurityTier tier;
  final String titleAr;
  final String titleEn;
  final String summaryAr;
  final String summaryEn;

  /// Human-readable key/value rows displayed on the confirmation card.
  final Map<String, String> details;

  /// Sanitized structured arguments committed only upon confirmation.
  final Map<String, dynamic> payload;

  String title({required bool isEnglish}) => isEnglish ? titleEn : titleAr;
  String summary({required bool isEnglish}) => isEnglish ? summaryEn : summaryAr;
}

/// A single turn in the live conversation transcript.
class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.isUser,
    required this.text,
    required this.timestamp,
    this.places = const [],
    this.isStreaming = false,
  });

  final String id;
  final bool isUser;
  final String text;
  final DateTime timestamp;
  final List<AssistantPlaceItem> places;
  final bool isStreaming;

  AssistantMessage copyWith({
    String? text,
    List<AssistantPlaceItem>? places,
    bool? isStreaming,
  }) {
    return AssistantMessage(
      id: id,
      isUser: isUser,
      text: text ?? this.text,
      timestamp: timestamp,
      places: places ?? this.places,
      isStreaming: isStreaming ?? this.isStreaming,
    );
  }
}
