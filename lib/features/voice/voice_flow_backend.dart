import 'dart:async';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

import '/app_state.dart';
import '/auth/firebase_auth/auth_util.dart';
import '/backend/schema/places_record.dart';
import '/backend/schema/reviews_record.dart';
import '/core/analytics/analytics_service.dart';
import '/core/utils/arabic_normalizer.dart';
import '/core/utils/image_compression_service.dart';
import '/features/discovery/places_repository.dart';
import '/features/emergency/emergency_service.dart';
import 'voice_flows.dart';

/// Ranks published places by how well their name matches what was said.
/// Exposed for tests.
List<VoiceFlowPlace> rankPlacesByName(String spoken, List<VoiceFlowPlace> places) {
  String n(String s) => ArabicNormalizer.normalize(s)
      .replaceAll(RegExp(r'[^\p{L}\p{N} ]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  const filler = {'في', 'عن', 'اللي', 'ال', 'مكان', 'المكان', 'اسمه', 'عند', 'the', 'at', 'in'};
  final query = n(spoken);
  final words = query.split(' ').where((w) => w.length >= 2 && !filler.contains(w)).toList();
  if (words.isEmpty) return const [];
  final scored = <(VoiceFlowPlace, double)>[];
  for (final p in places) {
    final name = n(p.name);
    if (name.isEmpty) continue;
    double score;
    if (name == query || query.contains(name)) {
      score = 100;
    } else {
      final nameWords = name.split(' ');
      final hits = words.where((w) => nameWords.any((nw) =>
          nw == w || (w.length >= 3 && (nw.startsWith(w) || w.startsWith(nw)) && nw.length >= 3))).length;
      score = hits == 0 ? 0 : 100 * hits / nameWords.length.clamp(1, 99);
    }
    if (score >= 50) scored.add((p, score));
  }
  scored.sort((a, b) => b.$2.compareTo(a.$2));
  return scored.map((e) => e.$1).toList();
}

/// Saves voice flows with exactly the same document shapes the screens use,
/// so the same security rules and admin screens apply.
class FirebaseVoiceFlowBackend implements VoiceFlowBackend {
  List<VoiceFlowPlace>? _placesCache;

  @override
  Future<List<VoiceFlowPlace>> findPlaces(String spokenName) async {
    _placesCache ??= (await PlacesRecord.collection
            .where('verification_status', isEqualTo: 'verified')
            .limit(800)
            .get()
            .timeout(const Duration(seconds: 15)))
        .docs
        .map((d) => PlacesRecord.fromSnapshot(d))
        .map((p) => VoiceFlowPlace(
              id: p.reference.id,
              name: p.name,
              businessId: p.businessId,
              lat: p.location?.latitude,
              lng: p.location?.longitude,
            ))
        .toList();
    return rankPlacesByName(spokenName, _placesCache!);
  }

  @override
  Future<({double lat, double lng})?> currentLocation() async {
    final pos = await EmergencyService.determineCurrentPosition();
    return pos == null ? null : (lat: pos.latitude, lng: pos.longitude);
  }

  @override
  String get profileGovernorate =>
      (currentUserDocument?.snapshotData['governorate'] as String?) ?? '';

  String get _userName => currentUserDisplayName.isNotEmpty
      ? currentUserDisplayName
      : (currentUserEmail.isNotEmpty ? currentUserEmail : 'مستخدم ONEWAY');

  Future<String?> _upload(String path, Uint8List? bytes) async {
    if (bytes == null || bytes.isEmpty) return null;
    try {
      final compressed = await ImageCompressionService.compressForUpload(bytes);
      final ref = FirebaseStorage.instance.ref(path);
      await ref
          .putData(compressed, SettableMetadata(contentType: 'image/jpeg'))
          .timeout(const Duration(seconds: 20));
      return await ref.getDownloadURL().timeout(const Duration(seconds: 10));
    } catch (_) {
      // A missing photo must never lose the report itself.
      return null;
    }
  }

  @override
  Future<void> submitReport(VoiceReportDraft d) async {
    final uid = currentUserUid;
    final reportRef = FirebaseFirestore.instance.collection('accessibilityReports').doc();
    final photoUrl = await _upload('reports/$uid/${reportRef.id}/photo_0.jpg', d.photo);
    await reportRef.set({
      'place_id': d.place.id,
      'place_name': d.place.name,
      if (d.place.businessId.trim().isNotEmpty) 'business_id': d.place.businessId.trim(),
      'createdBy': uid,
      'user_name': _userName,
      'problemCategory': d.category,
      'description': d.description,
      'photo_urls': [?photoUrl],
      if (d.place.lat != null && d.place.lng != null)
        'location': GeoPoint(d.place.lat!, d.place.lng!),
      'status': 'new',
      'created_at': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 15));
    AnalyticsService.instance.logAccessibilityReportSubmitted(
      placeId: d.place.id,
      reportedFeatures: [d.category],
      hasPhotos: photoUrl != null,
    );
    try {
      await FirebaseFirestore.instance.collection('notifications').add({
        'userId': uid,
        'title': 'تم استلام بلاغك بنجاح',
        'body': 'شكراً لمساهمتك! بلاغك عن (${d.place.name}) قيد المراجعة لدى فريق التوثيق.',
        'type': 'report_status',
        'report_id': reportRef.id,
        'is_read': false,
        'created_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
  }

  @override
  Future<void> submitReview(VoiceReviewDraft d) async {
    await ReviewsRecord.collection.add({
      'place_id': d.place.id,
      'createdBy': currentUserUid,
      'user_name': currentUserDisplayName.isNotEmpty ? currentUserDisplayName : 'مستخدم ONEWAY',
      'rating': d.rating,
      'comment': d.comment,
      'status': 'published',
      'created_at': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 15));
    AnalyticsService.instance.logReviewSubmitted(placeId: d.place.id, rating: d.rating.toDouble());
  }

  @override
  Future<void> submitSuggestion(VoiceSuggestionDraft d) async {
    final created = await FirebaseFirestore.instance.collection('placeSubmissions').add({
      'place_name': d.name,
      'category': d.category,
      'governorate': d.governorate,
      'address': '',
      'description': 'اقتراح بالصوت من المساعد',
      'location': GeoPoint(d.lat, d.lng),
      'geo': PlacesRepository.buildGeoField(d.lat, d.lng),
      'accessibility_features': d.features,
      'submittedBy': currentUserUid,
      if (currentUserDisplayName.isNotEmpty) 'submitter_name': currentUserDisplayName,
      'source': 'voice_assistant',
      'status': 'pending',
      'created_at': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 15));
    try {
      await FirebaseFirestore.instance.collection('admin_notifications').add({
        'type': 'new_place_submission',
        'submission_id': created.id,
        'business_name': d.name,
        'title': 'اقتراح مكان جديد من المجتمع',
        'body': 'اقترح مستخدم بالصوت إضافة «${d.name}» (${d.category} - ${d.governorate}).',
        'is_read': false,
        'created_at': FieldValue.serverTimestamp(),
      });
    } catch (_) {}
    AnalyticsService.instance.logPlaceSuggested(category: d.category, hasAccessibilityInfo: true);
  }

  @override
  Future<void> updateProfile(VoiceProfileDraft d) async {
    await FirebaseFirestore.instance.collection('users').doc(currentUserUid).update({
      'display_name': d.name,
      'governorate': d.governorate,
      'mobility_type': d.mobilityType,
      'updated_time': FieldValue.serverTimestamp(),
    }).timeout(const Duration(seconds: 15));
    await FFAppState().setMobilityType(d.mobilityType);
  }
}
