import 'package:cloud_firestore/cloud_firestore.dart';

import '/core/geo/geohash.dart';

/// What a place owner submitted in their application, as the admin approves it.
class OwnerPlaceInput {
  const OwnerPlaceInput({
    required this.name,
    this.category = '',
    this.description = '',
    this.address = '',
    this.governorate = '',
    this.city = '',
    this.phone = '',
    this.openingHours = '',
    this.website = '',
    this.photoUrl = '',
    this.entrancePhotoUrl = '',
    this.elevatorPhotoUrl = '',
    this.restroomPhotoUrl = '',
    this.location,
    this.accessibilityFeatures,
    this.amenities = const [],
  });

  final String name;
  final String category;
  final String description;
  final String address;
  final String governorate;
  final String city;
  final String phone;
  final String openingHours;
  final String website;
  final String photoUrl;
  final String entrancePhotoUrl;
  final String elevatorPhotoUrl;
  final String restroomPhotoUrl;
  final GeoPoint? location;
  final Map<String, dynamic>? accessibilityFeatures;
  final List<String> amenities;
}

/// Category used for a brand-new place whose owner left the category empty.
const String ownerPlaceFallbackCategory = 'مرافق عامة';

/// Place content fields from an owner's application.
///
/// [existing] is the current place document when the owner claimed a place
/// that is already listed (or the business already has a linked place); the
/// result is then written with `SetOptions(merge: true)`, so:
/// - an empty owner field is left out and the place keeps its current value;
/// - nothing is invented (no default governorate, city or features);
/// - accessibility features are combined: what the owner marks as present is
///   added, what the place already records stays;
/// - amenities are the union of both lists.
/// With [existing] null a new place is created from the owner's data alone.
Map<String, dynamic> ownerPlaceFields(
  OwnerPlaceInput input, {
  Map<String, dynamic>? existing,
}) {
  String t(String v) => v.trim();
  final isNew = existing == null;
  final category = t(input.category).isNotEmpty
      ? t(input.category)
      : (isNew ? ownerPlaceFallbackCategory : '');

  final fields = <String, dynamic>{
    if (t(input.name).isNotEmpty) 'name': t(input.name),
    if (category.isNotEmpty) 'category': category,
    if (t(input.description).isNotEmpty) 'description': t(input.description),
    if (t(input.address).isNotEmpty) 'address': t(input.address),
    if (t(input.governorate).isNotEmpty) 'governorate': t(input.governorate),
    if (t(input.city).isNotEmpty) 'city': t(input.city),
    if (t(input.phone).isNotEmpty) 'phone_number': t(input.phone),
    if (t(input.openingHours).isNotEmpty) 'opening_hours': t(input.openingHours),
    if (t(input.website).isNotEmpty) 'website': t(input.website),
    if (t(input.photoUrl).isNotEmpty) 'photo_url': t(input.photoUrl),
    if (t(input.entrancePhotoUrl).isNotEmpty)
      'entrance_photo_url': t(input.entrancePhotoUrl),
    if (t(input.elevatorPhotoUrl).isNotEmpty)
      'elevator_photo_url': t(input.elevatorPhotoUrl),
    if (t(input.restroomPhotoUrl).isNotEmpty)
      'restroom_photo_url': t(input.restroomPhotoUrl),
    if (input.location != null) ...{
      'location': input.location,
      'geo': Geohash.geoField(input.location!.latitude, input.location!.longitude),
    },
  };

  final features = _mergedFeatures(
    owner: input.accessibilityFeatures,
    existing: existing?['accessibility_features'] is Map
        ? Map<String, dynamic>.from(existing!['accessibility_features'] as Map)
        : null,
  );
  if (features != null) fields['accessibility_features'] = features;

  final ownerAmenities =
      input.amenities.map((a) => a.trim()).where((a) => a.isNotEmpty).toList();
  if (ownerAmenities.isNotEmpty) {
    final current = existing?['amenities'] is List
        ? (existing!['amenities'] as List).whereType<String>()
        : const <String>[];
    fields['amenities'] = {...current, ...ownerAmenities}.take(30).toList();
  }
  return fields;
}

Map<String, dynamic>? _mergedFeatures({
  Map<String, dynamic>? owner,
  Map<String, dynamic>? existing,
}) {
  if (owner == null || owner.isEmpty) return null; // keep whatever is there
  if (existing == null) return Map<String, dynamic>.from(owner);
  final merged = Map<String, dynamic>.from(existing);
  owner.forEach((key, value) {
    if (value is bool) {
      // "present" from the owner wins; an unticked box keeps the place's value.
      if (value || !merged.containsKey(key)) {
        merged[key] = value || merged[key] == true;
      }
    } else if (value is String) {
      if (value.trim().isNotEmpty) merged[key] = value.trim();
    } else if (value != null) {
      merged[key] = value;
    }
  });
  return merged;
}
