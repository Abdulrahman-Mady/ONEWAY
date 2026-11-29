import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_way_egypt/core/geo/geohash.dart';

void main() {
  group('Geohash', () {
    test('encodes the reference coordinate from the geohash spec', () {
      expect(Geohash.encode(57.64911, 10.40744, precision: 11), 'u4pruydqqvj');
      expect(Geohash.encode(57.64911, 10.40744), 'u4pruydqq');
    });

    test('decoded bounds contain the encoded point', () {
      const lat = 30.0444, lng = 31.2357; // Cairo
      final hash = Geohash.encode(lat, lng);
      final b = Geohash.bounds(hash);
      expect(lat, inInclusiveRange(b.latMin, b.latMax));
      expect(lng, inInclusiveRange(b.lngMin, b.lngMax));
    });

    test('cellAndNeighbors returns the cell plus 8 distinct neighbours', () {
      final hash = Geohash.encode(30.0444, 31.2357, precision: 5);
      final cells = Geohash.cellAndNeighbors(hash);
      expect(cells, contains(hash));
      expect(cells.toSet().length, 9);
      expect(cells.every((c) => c.length == 5), isTrue);
    });

    test('handles the antimeridian without throwing', () {
      final hash = Geohash.encode(0, 179.99, precision: 4);
      expect(Geohash.cellAndNeighbors(hash).length, 9);
    });

    test('precision table matches radius thresholds', () {
      expect(Geohash.precisionForRadiusKm(30), 4);
      expect(Geohash.precisionForRadiusKm(1), 6);
      expect(Geohash.precisionForRadiusKm(5000), 1);
    });

    test('geoField stores geopoint and 9-char geohash', () {
      final field = Geohash.geoField(30.0444, 31.2357);
      expect(field['geopoint'], const GeoPoint(30.0444, 31.2357));
      expect((field['geohash'] as String).length, Geohash.storedPrecision);
    });

    test('distanceKm Cairo -> Giza pyramids is about 12 km', () {
      final d = Geohash.distanceKm(30.0444, 31.2357, 29.9792, 31.1342);
      expect(d, closeTo(12.5, 3));
    });
  });
}
