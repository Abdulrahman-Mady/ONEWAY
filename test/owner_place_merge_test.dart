import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/admin/owner_place_merge.dart';

void main() {
  // A community place already on the map (e.g. one of the suggested places).
  final listed = <String, dynamic>{
    'name': 'مول العرب',
    'category': 'تسوق',
    'governorate': 'الجيزة',
    'city': 'الشيخ زايد',
    'opening_hours': '10 ص - 12 م',
    'website': 'https://mallofarabia.example',
    'description': 'مول كبير في الشيخ زايد',
    'accessibility_features': {
      'wheelchairEntrance': true,
      'ramp': false,
      'suitableElevator': true,
      'corridorWidth': 'أكثر من 120 سم',
    },
    'amenities': ['مدخل بدون درجات'],
  };

  group('owner claims a listed place', () {
    test('empty owner fields keep the place details', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(name: 'مول العرب', phone: '16000'),
        existing: listed,
      );
      expect(fields['phone_number'], '16000');
      for (final kept in ['opening_hours', 'website', 'description', 'address']) {
        expect(fields.containsKey(kept), isFalse, reason: kept);
      }
    });

    test('nothing is invented: no default governorate, city or category', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(name: 'مول العرب'),
        existing: listed,
      );
      expect(fields.containsKey('governorate'), isFalse);
      expect(fields.containsKey('city'), isFalse);
      expect(fields.containsKey('category'), isFalse);
      expect(fields.containsKey('accessibility_features'), isFalse);
    });

    test('features: owner adds what is present, unticked keeps the place value', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(
          name: 'مول العرب',
          accessibilityFeatures: {
            'wheelchairEntrance': false, // unticked: keep listed true
            'ramp': true, // owner adds a ramp
            'accessibleRestroom': false, // new key: recorded as false
          },
        ),
        existing: listed,
      );
      expect(fields['accessibility_features'], {
        'wheelchairEntrance': true,
        'ramp': true,
        'suitableElevator': true,
        'corridorWidth': 'أكثر من 120 سم',
        'accessibleRestroom': false,
      });
    });

    test('amenities are combined without duplicates', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(name: 'مول العرب', amenities: ['مدخل بدون درجات', 'مصعد']),
        existing: listed,
      );
      expect(fields['amenities'], ['مدخل بدون درجات', 'مصعد']);
    });

    test('filled owner fields update the place, location refreshes the geohash', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(
          name: 'مول العرب (Mall of Arabia)',
          governorate: 'الجيزة',
          openingHours: 'يومياً 10 ص - 1 ص',
          location: GeoPoint(30.0, 31.0),
        ),
        existing: listed,
      );
      expect(fields['name'], 'مول العرب (Mall of Arabia)');
      expect(fields['opening_hours'], 'يومياً 10 ص - 1 ص');
      expect(fields['location'], const GeoPoint(30.0, 31.0));
      expect((fields['geo'] as Map)['geohash'], isA<String>());
    });
  });

  group('owner registers a new place', () {
    test('uses the owner data only, with a category fallback', () {
      final fields = ownerPlaceFields(
        const OwnerPlaceInput(
          name: 'مركز النور',
          accessibilityFeatures: {'wheelchairEntrance': true, 'ramp': false},
        ),
      );
      expect(fields['name'], 'مركز النور');
      expect(fields['category'], ownerPlaceFallbackCategory);
      expect(fields['accessibility_features'], {'wheelchairEntrance': true, 'ramp': false});
      expect(fields.containsKey('governorate'), isFalse);
    });

    test('no invented accessibility features when the owner gave none', () {
      final fields = ownerPlaceFields(const OwnerPlaceInput(name: 'مركز النور'));
      expect(fields.containsKey('accessibility_features'), isFalse);
    });
  });
}
