import 'package:cached_network_image/cached_network_image.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/backend/schema/places_record.dart';
import '/core/analytics/analytics_service.dart';
import '/features/accessibility/accessibility_score.dart';
import '/features/discovery/discovery_pages.dart' show PlaceDetailPage;
import '/features/discovery/place_card_info.dart';
import '/features/discovery/place_share_service.dart';
import '/flutter_flow/flutter_flow_theme.dart';

/// Card of the home screen's "nearby places" row: photo with distance,
/// name, category and city, field-audit status, accessibility features,
/// and quick actions (directions, call).
class NearbyPlaceCard extends StatelessWidget {
  const NearbyPlaceCard({
    super.key,
    required this.place,
    required this.theme,
    this.distanceKm,
  });

  final PlacesRecord place;
  final FlutterFlowTheme theme;

  /// Distance from the user, when their location is already known.
  final double? distanceKm;

  void _open(BuildContext context) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => PlaceDetailPage(place: place)));

  Future<void> _openDirections(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final loc = place.location;
    if (loc == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('إحداثيات هذا المكان غير متوفرة بعد.')),
      );
      return;
    }
    try {
      AnalyticsService.instance.logNavigationStarted(
        placeId: place.reference.id,
        navigationMode: 'maps',
      );
      final ok = await launchUrl(
        directionsUri(loc.latitude, loc.longitude),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) {
        messenger.showSnackBar(
          const SnackBar(content: Text('تعذر فتح تطبيق الخرائط.')),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('تعذر فتح تطبيق الخرائط.')),
      );
    }
  }

  Future<void> _call(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri(scheme: 'tel', path: place.phoneNumber.replaceAll(' ', ''));
    try {
      if (!await launchUrl(uri)) {
        messenger.showSnackBar(
          const SnackBar(content: Text('تعذر إجراء الاتصال.')),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('تعذر إجراء الاتصال.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final features = placeFeatureLabels(place.accessibilityFeatures);
    final shownFeatures = features.take(2).toList();
    final hiddenFeatures = features.length - shownFeatures.length;
    final subtitleParts = <String>[
      if (place.category.isNotEmpty) place.category,
      if (place.city.isNotEmpty)
        place.city
      else if (place.governorate.isNotEmpty)
        place.governorate,
    ];
    final fieldVerified = place.isGenuinelyVerified;
    final statusColor = fieldVerified ? theme.success : theme.warning;
    final photoUrl = place.photoUrl;
    final fallbackAsset = fallbackPlacePhoto(place.category);
    final hasPhone = place.phoneNumber.trim().isNotEmpty;
    // One practical line under the status: opening hours, else the address.
    final hours = place.openingHours.trim();
    final infoLine = hours.isNotEmpty ? hours : place.address.trim();
    final infoIcon = hours.isNotEmpty
        ? Icons.access_time_rounded
        : Icons.location_on_outlined;

    return Material(
      color: theme.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => _open(context),
        child: Container(
          width: 236,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: theme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 100,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    photoUrl.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: photoUrl,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) =>
                                Image.asset(fallbackAsset, fit: BoxFit.cover),
                          )
                        : Image.asset(fallbackAsset, fit: BoxFit.cover),
                    Positioned(
                      top: 8,
                      right: 8,
                      child: CompatibilityBadge(
                        compact: true,
                        result: AccessibilityScorer.evaluatePlace(
                          place,
                          mobilityType:
                              currentUserDocument?.snapshotData['mobility_type']
                                  as String?,
                        ),
                      ),
                    ),
                    if (distanceKm != null)
                      Positioned(
                        bottom: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.near_me_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                formatDistanceKm(distanceKm!),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Details clip instead of overflowing (long names, many
                      // features, large text) so the actions always fit.
                      Expanded(
                        child: ClipRect(
                          child: SingleChildScrollView(
                            physics: const NeverScrollableScrollPhysics(),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  place.name.isEmpty
                                      ? 'مكان بدون اسم'
                                      : place.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.titleSmall.copyWith(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: theme.primaryText,
                                  ),
                                ),
                                if (subtitleParts.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitleParts.join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.bodySmall.copyWith(
                                      fontSize: 12,
                                      color: theme.secondaryText,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Row(
                                  children: [
                                    Icon(
                                      fieldVerified
                                          ? Icons.verified_rounded
                                          : Icons.hourglass_top_rounded,
                                      size: 14,
                                      color: statusColor,
                                    ),
                                    const SizedBox(width: 4),
                                    Flexible(
                                      child: Text(
                                        fieldVerified
                                            ? 'تم التحقق ميدانياً'
                                            : 'بانتظار فحص ميداني',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.bodySmall.copyWith(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: statusColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (infoLine.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Icon(
                                        infoIcon,
                                        size: 14,
                                        color: theme.secondaryText,
                                      ),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          infoLine,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.bodySmall.copyWith(
                                            fontSize: 11.5,
                                            color: theme.secondaryText,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                const SizedBox(height: 8),
                                if (features.isEmpty)
                                  Text(
                                    'لم تُسجَّل تجهيزات الإتاحة بعد',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.bodySmall.copyWith(
                                      fontSize: 11,
                                      color: theme.tertiaryText,
                                    ),
                                  )
                                else
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    clipBehavior: Clip.hardEdge,
                                    children: [
                                      for (final f in shownFeatures)
                                        _FeatureChip(label: f, theme: theme),
                                      if (hiddenFeatures > 0)
                                        _FeatureChip(
                                          // LRM keeps "+2" from flipping to "2+" in RTL.
                                          label: '‎+$hiddenFeatures',
                                          theme: theme,
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.tonalIcon(
                              onPressed: () => _openDirections(context),
                              icon: const Icon(
                                Icons.directions_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'الاتجاهات',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                          if (hasPhone) ...[
                            const SizedBox(width: 6),
                            IconButton.filledTonal(
                              tooltip: 'اتصال',
                              visualDensity: VisualDensity.compact,
                              onPressed: () => _call(context),
                              icon: const Icon(Icons.call_rounded, size: 18),
                            ),
                          ],
                          const SizedBox(width: 6),
                          IconButton.filledTonal(
                            tooltip: 'ابعت تفاصيل الإتاحة لصاحبك/مرافقك',
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              backgroundColor:
                                  const Color(0xFF0E7A46).withValues(alpha: 0.14),
                              foregroundColor: const Color(0xFF0E7A46),
                            ),
                            onPressed: () => PlaceShareService.shareFromContext(
                              context,
                              place,
                              source: 'nearby_card',
                            ),
                            icon: const FaIcon(
                              FontAwesomeIcons.whatsapp,
                              size: 17,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Category-matched local photo used when a place has no photo URL.
String fallbackPlacePhoto(String category) {
  final c = category.toLowerCase();
  if (c.contains('مول') ||
      c.contains('تسوق') ||
      c.contains('mall') ||
      c.contains('shop')) {
    return 'assets/images/place_mall.jpg';
  }
  if (c.contains('مترو') ||
      c.contains('محطة') ||
      c.contains('مواصلات') ||
      c.contains('metro') ||
      c.contains('transport')) {
    return 'assets/images/place_metro.jpg';
  }
  if (c.contains('متحف') ||
      c.contains('ثقاف') ||
      c.contains('museum') ||
      c.contains('culture')) {
    return 'assets/images/place_museum.jpg';
  }
  return 'assets/images/hero_pyramids.jpg';
}

class _FeatureChip extends StatelessWidget {
  const _FeatureChip({required this.label, required this.theme});

  final String label;
  final FlutterFlowTheme theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.tertiaryLight,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: theme.bodySmall.copyWith(
          fontSize: 11,
          color: theme.secondaryDark,
        ),
      ),
    );
  }
}
