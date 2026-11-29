import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';

/// Minimal, dependency-free geohash + Firestore radius query helper.
///
/// It replaces `geoflutterfire_plus`, whose last release pins
/// `cloud_firestore ^6` and so blocked upgrading the whole Firebase suite.
/// The stored format is identical (`{geopoint: GeoPoint, geohash: String}`
/// with 9-character hashes), so existing `places.geo` documents keep working.
class Geohash {
  Geohash._();

  static const String _base32 = '0123456789bcdefghjkmnpqrstuvwxyz';

  /// Precision used for stored hashes (matches geoflutterfire_plus).
  static const int storedPrecision = 9;

  /// Encodes a coordinate into a geohash of [precision] characters.
  static String encode(double latitude, double longitude,
      {int precision = storedPrecision}) {
    var latMin = -90.0, latMax = 90.0;
    var lngMin = -180.0, lngMax = 180.0;
    final buffer = StringBuffer();
    var bit = 0;
    var ch = 0;
    var evenBit = true;
    while (buffer.length < precision) {
      if (evenBit) {
        final mid = (lngMin + lngMax) / 2;
        if (longitude >= mid) {
          ch = (ch << 1) | 1;
          lngMin = mid;
        } else {
          ch <<= 1;
          lngMax = mid;
        }
      } else {
        final mid = (latMin + latMax) / 2;
        if (latitude >= mid) {
          ch = (ch << 1) | 1;
          latMin = mid;
        } else {
          ch <<= 1;
          latMax = mid;
        }
      }
      evenBit = !evenBit;
      if (++bit == 5) {
        buffer.write(_base32[ch]);
        bit = 0;
        ch = 0;
      }
    }
    return buffer.toString();
  }

  /// Decodes [hash] into its bounding box `(latMin, latMax, lngMin, lngMax)`.
  static ({double latMin, double latMax, double lngMin, double lngMax})
      bounds(String hash) {
    var latMin = -90.0, latMax = 90.0;
    var lngMin = -180.0, lngMax = 180.0;
    var evenBit = true;
    for (final c in hash.toLowerCase().split('')) {
      final idx = _base32.indexOf(c);
      if (idx < 0) throw ArgumentError.value(hash, 'hash', 'Invalid geohash');
      for (var n = 4; n >= 0; n--) {
        final bitN = (idx >> n) & 1;
        if (evenBit) {
          final mid = (lngMin + lngMax) / 2;
          if (bitN == 1) {
            lngMin = mid;
          } else {
            lngMax = mid;
          }
        } else {
          final mid = (latMin + latMax) / 2;
          if (bitN == 1) {
            latMin = mid;
          } else {
            latMax = mid;
          }
        }
        evenBit = !evenBit;
      }
    }
    return (latMin: latMin, latMax: latMax, lngMin: lngMin, lngMax: lngMax);
  }

  /// The cell itself plus its (up to) 8 surrounding cells, de-duplicated.
  static List<String> cellAndNeighbors(String hash) {
    final b = bounds(hash);
    final latStep = b.latMax - b.latMin;
    final lngStep = b.lngMax - b.lngMin;
    final centerLat = (b.latMin + b.latMax) / 2;
    final centerLng = (b.lngMin + b.lngMax) / 2;
    final result = <String>{};
    for (final dLat in const [-1, 0, 1]) {
      final lat = centerLat + dLat * latStep;
      if (lat > 90 || lat < -90) continue;
      for (final dLng in const [-1, 0, 1]) {
        var lng = centerLng + dLng * lngStep;
        if (lng > 180) lng -= 360;
        if (lng < -180) lng += 360;
        result.add(encode(lat, lng, precision: hash.length));
      }
    }
    return result.toList(growable: false);
  }

  /// Geohash length whose cell is just large enough to cover [radiusKm]
  /// (same table as geoflutterfire_plus).
  static int precisionForRadiusKm(double radiusKm) {
    if (radiusKm <= 0.00477) return 9;
    if (radiusKm <= 0.0382) return 8;
    if (radiusKm <= 0.153) return 7;
    if (radiusKm <= 1.22) return 6;
    if (radiusKm <= 4.89) return 5;
    if (radiusKm <= 39.1) return 4;
    if (radiusKm <= 156) return 3;
    if (radiusKm <= 1250) return 2;
    return 1;
  }

  /// Great-circle distance in kilometers.
  static double distanceKm(
      double lat1, double lng1, double lat2, double lng2) {
    const earthRadiusKm = 6371.0;
    double rad(double d) => d * math.pi / 180.0;
    final dLat = rad(lat2 - lat1);
    final dLng = rad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Firestore map stored under a place's `geo` field.
  static Map<String, dynamic> geoField(double latitude, double longitude) => {
        'geopoint': GeoPoint(latitude, longitude),
        'geohash': encode(latitude, longitude),
      };
}

/// A document returned by [GeoRadiusQuery] with its distance from the center.
class GeoDocument<T> {
  const GeoDocument(this.snapshot, this.distanceKm);
  final DocumentSnapshot<T> snapshot;
  final double distanceKm;
}

/// Runs a radius query against documents that carry a `{field}.geohash`.
class GeoRadiusQuery {
  GeoRadiusQuery._();

  /// Fetches documents within [radiusKm] of ([latitude], [longitude]),
  /// sorted by distance. [queryBuilder] can add equality filters (a composite
  /// index on those fields + `{field}.geohash` is required in Firestore).
  static Future<List<GeoDocument<Map<String, dynamic>>>> fetchWithin({
    required CollectionReference<Map<String, dynamic>> collection,
    required double latitude,
    required double longitude,
    required double radiusKm,
    required GeoPoint? Function(Map<String, dynamic> data) geopointFrom,
    String field = 'geo',
    Query<Map<String, dynamic>> Function(Query<Map<String, dynamic>> query)?
        queryBuilder,
    bool cacheFirst = true,
    Duration serverTimeout = const Duration(seconds: 6),
  }) async {
    final precision = Geohash.precisionForRadiusKm(radiusKm);
    final centerHash =
        Geohash.encode(latitude, longitude, precision: precision);
    final cells = Geohash.cellAndNeighbors(centerHash);

    Future<QuerySnapshot<Map<String, dynamic>>> runCell(String cell) async {
      Query<Map<String, dynamic>> query = collection;
      if (queryBuilder != null) query = queryBuilder(query);
      query = query
          .orderBy('$field.geohash')
          .startAt([cell]).endAt(['$cell~']);
      if (cacheFirst) {
        try {
          final cached =
              await query.get(const GetOptions(source: Source.cache));
          if (cached.docs.isNotEmpty) return cached;
        } catch (_) {
          // Cache miss / cache unavailable: go to the server.
        }
      }
      return query.get().timeout(serverTimeout);
    }

    final snapshots = await Future.wait(cells.map(runCell));
    final seen = <String>{};
    final results = <GeoDocument<Map<String, dynamic>>>[];
    for (final snapshot in snapshots) {
      for (final doc in snapshot.docs) {
        if (!seen.add(doc.reference.path)) continue;
        final point = geopointFrom(doc.data());
        if (point == null) continue;
        final distance = Geohash.distanceKm(
            latitude, longitude, point.latitude, point.longitude);
        if (distance <= radiusKm) results.add(GeoDocument(doc, distance));
      }
    }
    results.sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
    return results;
  }
}
