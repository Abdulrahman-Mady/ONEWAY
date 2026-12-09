// ignore_for_file: subtype_of_sealed_class

import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/core/notifications/push_notification_service.dart';
import 'package:one_way_egypt/core/utils/image_compression_service.dart';
import 'package:one_way_egypt/features/discovery/places_repository.dart';

class _FakeRef implements DocumentReference<Map<String, dynamic>> {
  _FakeRef(this.id);

  @override
  final String id;

  @override
  String get path => 'places/$id';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('PlacesRepository — Geohashing & TTL Caching', () {
    setUp(() {
      PlacesRepository.instance.invalidateCache();
      PlacesRepository.instance.testFetcher = null;
    });

    tearDown(() {
      PlacesRepository.instance.testFetcher = null;
    });

    test('buildGeoField generates standard 9-character geohash and geopoint', () {
      final geo = PlacesRepository.buildGeoField(30.0444, 31.2357);
      expect(geo['geohash'], isA<String>());
      expect((geo['geohash'] as String).length, 9);
      expect(geo['geopoint'], isA<GeoPoint>());
      final gp = geo['geopoint'] as GeoPoint;
      expect(gp.latitude, closeTo(30.0444, 0.0001));
      expect(gp.longitude, closeTo(31.2357, 0.0001));
    });

    test('haversineKm computes accurate distance between Cairo and Mall of Egypt', () {
      final km = PlacesRepository.haversineKm(
        30.0444,
        31.2357, // Downtown Cairo
        29.9722,
        31.0163, // Mall of Egypt
      );
      expect(km, inInclusiveRange(21.0, 24.0));
      expect(PlacesRepository.haversineKm(30.0, 31.0, 30.0, 31.0), 0.0);
    });

    test('getVerifiedPlaces returns cached results without touching Firestore', () async {
      final fakeDocs = <PlacesRecord>[];
      PlacesRepository.instance.seedCacheForTest(fakeDocs);

      final result = await PlacesRepository.instance.getVerifiedPlaces(limit: 10);
      expect(result, isEmpty);
    });

    test('getVerifiedPlaces expands cache when a later screen requests a larger limit than HomeDashboard', () async {
      final fetchedLimits = <int>[];
      PlacesRepository.instance.testFetcher = (limit) async {
        fetchedLimits.add(limit);
        // Simulate a database with 25 places total.
        final count = limit < 25 ? limit : 25;
        return List.generate(
          count,
          (i) => PlacesRecord.getDocumentFromData(
            {'name': 'Place $i', 'verification_status': 'verified'},
            _FakeRef('p_$i'),
          ),
        );
      };

      // 1. HomeDashboard requests 10 places -> not exhausted (10 == 10).
      final homeList = await PlacesRepository.instance.getVerifiedPlaces(limit: 10);
      expect(homeList.length, 10);
      expect(fetchedLimits, [10]);
      expect(PlacesRepository.instance.hasLoadedAllVerifiedPlaces, isFalse);

      // 2. PlaceExplorerPage requests 60 places -> MUST fetch beyond the 10 cached!
      final explorerList = await PlacesRepository.instance.getVerifiedPlaces(limit: 60);
      expect(explorerList.length, 25);
      expect(fetchedLimits, [10, 60]);
      expect(PlacesRepository.instance.hasLoadedAllVerifiedPlaces, isTrue);

      // 3. VoiceAssistant requests 200 -> cache is exhausted, zero extra reads!
      final voiceList = await PlacesRepository.instance.getVerifiedPlaces(limit: 200);
      expect(voiceList.length, 25);
      expect(fetchedLimits, [10, 60]);
    });
  });

  group('ImageCompressionService — Safe On-Device Optimization', () {
    test('returns empty and tiny payloads safely without throwing', () async {
      final empty = await ImageCompressionService.compressForUpload(Uint8List(0));
      expect(empty, isEmpty);

      final tiny = Uint8List.fromList(List<int>.filled(1024, 42));
      final out = await ImageCompressionService.compressForUpload(tiny);
      expect(out.length, 1024);
    });
  });

  group('PushNotificationService — Deduplication', () {
    setUp(() {
      PushNotificationService.instance.resetDeduplicationForTest();
    });

    test('shouldDeliverOnce prevents duplicate OS banners from FCM + Firestore bridge', () {
      final svc = PushNotificationService.instance;
      expect(svc.shouldDeliverOnce('notif_123'), isTrue);
      expect(svc.shouldDeliverOnce('notif_123'), isFalse);
      expect(svc.shouldDeliverOnce('notif_456'), isTrue);
      expect(svc.shouldDeliverOnce(''), isTrue);
    });
  });
}
