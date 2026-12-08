import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '/core/theme/oneway_theme.dart';
import '/features/discovery/discovery_pages.dart' show PlaceDetailPage;
import '../../domain/assistant_message.dart';

/// Accessible place result card rendered inside the Live Assistant feed.
class PlaceResultCard extends StatelessWidget {
  const PlaceResultCard({
    super.key,
    required this.item,
    required this.isEnglish,
  });

  final AssistantPlaceItem item;
  final bool isEnglish;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final place = item.place;
    final f = place.accessibilityFeatures;
    final distance = item.formattedDistance(isEnglish: isEnglish);

    final features = <String>[
      if (f.ramp) (isEnglish ? 'Ramp' : 'منحدر'),
      if (f.suitableElevator) (isEnglish ? 'Elevator' : 'مصعد'),
      if (f.accessibleRestroom) (isEnglish ? 'Restroom' : 'حمام مجهز'),
      if (f.wheelchairEntrance) (isEnglish ? 'Wide Entrance' : 'مدخل واسع'),
      if (f.accessibleParking) (isEnglish ? 'Parking' : 'موقف سيارات'),
    ];

    return Card(
      margin: const EdgeInsets.only(top: 8),
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        place.name,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (place.category.isNotEmpty) place.category,
                          ?distance,
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: item.compatibility.softBackground,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '${item.compatibility.scorePercent}%',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: item.compatibility.color,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
            if (place.isGenuinelyVerified) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.verified_rounded,
                    size: 16,
                    color: OnewayPalette.primaryLightMode,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    isEnglish
                        ? 'Field-visited by ONEWAY'
                        : 'تمت زيارة المكان بواسطة OneWay',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: OnewayPalette.primaryLightMode,
                    ),
                  ),
                ],
              ),
            ],
            if (features.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: features
                    .map(
                      (label) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => PlaceDetailPage(place: place),
                      ),
                    );
                  },
                  icon: const Icon(Icons.info_outline_rounded, size: 18),
                  label: Text(isEnglish ? 'Details' : 'التفاصيل'),
                ),
                if (place.hasLocation())
                  FilledButton.tonalIcon(
                    onPressed: () {
                      final loc = place.location!;
                      final uri = Uri.parse(
                        'https://www.google.com/maps/dir/?api=1&destination=${loc.latitude},${loc.longitude}&travelmode=walking',
                      );
                      launchUrl(uri, mode: LaunchMode.externalApplication);
                    },
                    icon: const Icon(Icons.directions_rounded, size: 18),
                    label: Text(isEnglish ? 'Directions' : 'الاتجاهات'),
                  ),
                if (place.phoneNumber.trim().isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () {
                      final num = place.phoneNumber.replaceAll(RegExp(r'\s+'), '');
                      launchUrl(Uri(scheme: 'tel', path: num));
                    },
                    icon: const Icon(Icons.phone_rounded, size: 18),
                    label: Text(isEnglish ? 'Call' : 'اتصال'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
