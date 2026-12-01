import '/backend/schema/structs/accessibility_features_struct.dart';

/// Short Arabic labels of the accessibility features a place has, in the order
/// a wheelchair user checks them first.
List<String> placeFeatureLabels(AccessibilityFeaturesStruct f) => [
  if (f.wheelchairEntrance) 'مدخل بدون درجات',
  if (f.ramp) 'منحدر',
  if (f.suitableElevator) 'مصعد',
  if (f.accessibleRestroom) 'حمام مجهز',
  if (f.accessibleParking) 'موقف سيارات',
];

/// Distance for a place card: "850 م", "3.2 كم", "27 كم".
String formatDistanceKm(double km) {
  if (km < 1) {
    final meters = (km * 1000 / 10).round() * 10;
    return '${meters < 10 ? 10 : meters} م';
  }
  if (km < 10) return '${km.toStringAsFixed(1)} كم';
  return '${km.round()} كم';
}

/// Google Maps directions to a point (opens the Maps app when installed).
Uri directionsUri(double latitude, double longitude) => Uri.parse(
  'https://www.google.com/maps/dir/?api=1&destination=$latitude,$longitude&travelmode=walking',
);
