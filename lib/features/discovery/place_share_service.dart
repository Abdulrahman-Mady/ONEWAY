import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '/backend/schema/places_record.dart';
import '/core/analytics/analytics_service.dart';
import '/core/constants/app_constants.dart';
import '/l10n/app_strings.dart';

/// Outcome of sharing a place card with a friend or companion.
enum PlaceShareOutcome {
  openedWhatsApp,
  copiedToClipboard,
}

typedef UrlLauncherFn = Future<bool> Function(Uri uri, {LaunchMode mode});
typedef ClipboardWriterFn = Future<void> Function(String text);

/// Builds canonical deep links (`https://onewayegypt.org/place/<id>`) and
/// launches WhatsApp with a companion-friendly accessibility summary.
///
/// The ONEWAY deep link is intentionally placed as the FIRST URL in the message
/// so WhatsApp generates its rich link-preview card from ONEWAY (featuring the
/// place's entrance & ramp photo via OpenGraph metadata) rather than a generic
/// map preview.
class PlaceShareService {
  PlaceShareService._();

  /// Canonical HTTPS deep link that opens the place directly in ONEWAY (via
  /// Android App Links / iOS Universal Links) or renders the rich web fallback
  /// page with entrance & ramp photos for friends who haven't installed the app.
  static Uri buildPlaceDeepLink(String placeId) {
    final trimmed = placeId.trim();
    if (trimmed.isEmpty) {
      return Uri.parse(AppConstants.officialWebsiteUrl);
    }
    return Uri.parse(
      '${AppConstants.placeShareBaseUrl}/${Uri.encodeComponent(trimmed)}',
    );
  }

  /// Custom-scheme fallback deep link (`onewayegypt://onewayegypt.org/place/<id>`).
  static Uri buildCustomSchemeDeepLink(String placeId) {
    final trimmed = placeId.trim();
    if (trimmed.isEmpty) {
      return Uri.parse('${AppConstants.customDeepLinkScheme}://onewayegypt.org');
    }
    return Uri.parse(
      '${AppConstants.customDeepLinkScheme}://onewayegypt.org/place/${Uri.encodeComponent(trimmed)}',
    );
  }

  /// Builds a concise, high-value WhatsApp message for sending a place's
  /// accessibility details and entrance/ramp photos to a friend or companion.
  static String buildCompanionShareMessage(
    PlacesRecord place, {
    bool isEnglish = false,
  }) {
    final f = place.accessibilityFeatures;
    final placeId = place.reference.id;
    final deepLink = buildPlaceDeepLink(placeId).toString();

    final features = <String>[
      if (f.wheelchairEntrance)
        isEnglish ? 'Wheelchair-accessible entrance' : 'مدخل مناسب للكراسي',
      if (f.ramp) isEnglish ? 'Ramp available' : 'منحدر (رامب)',
      if (f.suitableElevator)
        isEnglish ? 'Accessible elevator' : 'مصعد مجهز',
      if (f.accessibleRestroom)
        isEnglish ? 'Accessible restroom' : 'حمام مجهز لذوي الإعاقة',
      if (f.accessibleParking)
        isEnglish ? 'Accessible parking' : 'موقف سيارات مخصص',
    ];

    final locationParts = <String>[
      if (place.category.trim().isNotEmpty) place.category.trim(),
      if (place.city.trim().isNotEmpty) place.city.trim(),
      if (place.governorate.trim().isNotEmpty &&
          place.governorate.trim() != place.city.trim())
        place.governorate.trim(),
    ];

    final hasEntrancePhoto = place.hasEntrancePhotoUrl();
    final hasAnyDetailedPhoto = hasEntrancePhoto ||
        place.hasElevatorPhotoUrl() ||
        place.hasRestroomPhotoUrl();

    final lines = <String>[
      isEnglish
          ? '♿ Accessibility details for "${place.name}"'
          : '♿ تفاصيل الإتاحة في «${place.name}»',
      if (locationParts.isNotEmpty) '📍 ${locationParts.join(' • ')}',
      if (place.isGenuinelyVerified)
        isEnglish
            ? '✅ Field-verified by ONEWAY'
            : '✅ موثّق ومفحوص ميدانياً على ONEWAY',
      if (place.address.trim().isNotEmpty) '📌 ${place.address.trim()}',
      if (features.isNotEmpty)
        isEnglish
            ? '✨ Features: ${features.join(' • ')}'
            : '✨ التجهيزات: ${features.join(' • ')}',
      if (f.corridorWidth.trim().isNotEmpty)
        isEnglish
            ? '📏 Corridors: ${f.corridorWidth.trim()}'
            : '📏 الممرات: ${f.corridorWidth.trim()}',
      if (f.entranceObstacles.trim().isNotEmpty)
        isEnglish
            ? '⚠️ Entrance note: ${f.entranceObstacles.trim()}'
            : '⚠️ ملاحظة المدخل: ${f.entranceObstacles.trim()}',
      '',
      // Keep the ONEWAY deep link as the FIRST URL so WhatsApp renders ONEWAY's
      // OpenGraph card (entrance/ramp photo + accessibility highlights).
      if (hasEntrancePhoto)
        isEnglish
            ? '📸 View entrance & ramp photos and full details:'
            : '📸 شوف صور المدخل والمنحدر وتفاصيل الإتاحة مباشرة:'
      else if (hasAnyDetailedPhoto)
        isEnglish
            ? '📸 View accessibility photos and full details:'
            : '📸 شوف صور الإتاحة وتفاصيل المكان مباشرة:'
      else
        isEnglish
            ? '🔗 Open full accessibility card & photos:'
            : '🔗 افتح بطاقة المكان وتفاصيل الإتاحة مباشرة:',
      deepLink,
      if (place.location != null) ...[
        '',
        isEnglish
            ? '🗺️ Google Maps: https://maps.google.com/?q=${place.location!.latitude},${place.location!.longitude}'
            : '🗺️ الاتجاهات على الخريطة: https://maps.google.com/?q=${place.location!.latitude},${place.location!.longitude}',
      ],
      '',
      isEnglish
          ? 'Shared via ONEWAY — Know Before You Go'
          : '— عبر تطبيق ONEWAY (اعرف المكان قبل ما تروح)',
    ];

    return lines.join('\n');
  }

  /// Universal WhatsApp share URI (`https://wa.me/?text=...`).
  static Uri buildWhatsAppWebShareUri(String message) =>
      Uri.parse('https://wa.me/?text=${Uri.encodeComponent(message)}');

  /// Native WhatsApp scheme URI (`whatsapp://send?text=...`) for direct mobile launch.
  static Uri buildNativeWhatsAppShareUri(String message) =>
      Uri.parse('whatsapp://send?text=${Uri.encodeComponent(message)}');

  /// Launches WhatsApp with the place's accessibility card & deep link.
  /// Falls back to copying the formatted message to clipboard if WhatsApp
  /// cannot be opened on this device.
  static Future<PlaceShareOutcome> shareOnWhatsApp({
    required PlacesRecord place,
    bool isEnglish = false,
    String source = 'place_details',
    UrlLauncherFn? launcher,
    ClipboardWriterFn? clipboardWriter,
    AnalyticsService? analytics,
    bool? isWebOverride,
  }) async {
    final launch = launcher ??
        (Uri uri, {LaunchMode mode = LaunchMode.externalApplication}) =>
            launchUrl(uri, mode: mode);
    final writeClipboard = clipboardWriter ??
        (String text) => Clipboard.setData(ClipboardData(text: text));
    final analyticsService = analytics ?? AnalyticsService.instance;
    final runningOnWeb = isWebOverride ?? kIsWeb;

    final message = buildCompanionShareMessage(place, isEnglish: isEnglish);
    final placeId = place.reference.id;

    // On mobile, try the native WhatsApp URI first (handles WhatsApp & WA Business
    // smoothly), then fall back to universal https://wa.me/.
    final candidateUris = <Uri>[
      if (!runningOnWeb) buildNativeWhatsAppShareUri(message),
      buildWhatsAppWebShareUri(message),
    ];

    for (final uri in candidateUris) {
      try {
        final launched = await launch(
          uri,
          mode: LaunchMode.externalApplication,
        );
        if (launched) {
          await analyticsService.logSharePlace(
            placeId: placeId,
            method: 'whatsapp_deeplink_$source',
          );
          return PlaceShareOutcome.openedWhatsApp;
        }
      } catch (_) {
        // Try next candidate URI or fall back to clipboard.
      }
    }

    await writeClipboard(message);
    await analyticsService.logSharePlace(
      placeId: placeId,
      method: 'clipboard_deeplink_$source',
    );
    return PlaceShareOutcome.copiedToClipboard;
  }

  /// Convenience UI wrapper that triggers WhatsApp sharing and shows a snackbar
  /// when falling back to clipboard.
  static Future<PlaceShareOutcome> shareFromContext(
    BuildContext context,
    PlacesRecord place, {
    String source = 'place_details',
  }) async {
    final isEn = S.isEn(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final outcome = await shareOnWhatsApp(
      place: place,
      isEnglish: isEn,
      source: source,
    );
    if (outcome == PlaceShareOutcome.copiedToClipboard && messenger != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            isEn
                ? 'Accessibility card & link copied — paste it in WhatsApp!'
                : 'تم نسخ بطاقة الإتاحة والرابط — الصقها في واتساب لمرافقك!',
          ),
        ),
      );
    }
    return outcome;
  }

  /// Copies just the canonical deep link to clipboard with confirmation feedback.
  static Future<void> copyDeepLinkFromContext(
    BuildContext context,
    PlacesRecord place, {
    String source = 'place_details',
  }) async {
    final isEn = S.isEn(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final link = buildPlaceDeepLink(place.reference.id).toString();
    await Clipboard.setData(ClipboardData(text: link));
    await AnalyticsService.instance.logSharePlace(
      placeId: place.reference.id,
      method: 'copy_deeplink_$source',
    );
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          isEn
              ? 'Place link copied! Opening it shows entrance & ramp photos directly.'
              : 'تم نسخ رابط المكان! يفتح صفحة المكان بصور المدخل والمنحدر مباشرة.',
        ),
      ),
    );
  }
}
