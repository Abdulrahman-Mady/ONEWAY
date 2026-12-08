import 'package:cloud_firestore/cloud_firestore.dart';

import '/backend/schema/reviews_record.dart';

/// One review per person per place (audit SEC-07).
///
/// The review id is `{placeId}_{uid}`: the first review creates it, and
/// reviewing the same place again updates it instead of adding another one.
/// (Ratings also count each person once on the server, which covers older
/// reviews that the 1.0.6 app added as separate documents.)
class ReviewService {
  ReviewService._();

  static String reviewId(String placeId, String uid) => '${placeId}_$uid';

  /// Returns true when an earlier review was updated, false when a new one
  /// was created.
  static Future<bool> submit({
    required String placeId,
    required String uid,
    required String userName,
    required num rating,
    required String comment,
    CollectionReference<Map<String, dynamic>>? collection,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final ref = (collection ?? ReviewsRecord.collection)
        .doc(reviewId(placeId, uid));
    try {
      // Creating fails when this review already exists (the rules allow the
      // author to change only rating, comment and updated_at), so a second
      // review of the same place falls through to the update below.
      await ref.set({
        'place_id': placeId,
        'createdBy': uid,
        'user_name': userName,
        'rating': rating,
        'comment': comment,
        'status': 'published',
        'created_at': FieldValue.serverTimestamp(),
      }).timeout(timeout);
      return false;
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      await ref.update({
        'rating': rating,
        'comment': comment,
        'updated_at': FieldValue.serverTimestamp(),
      }).timeout(timeout);
      return true;
    }
  }

  /// Display name for public posts. Never the email address: posts like
  /// verified barrier reports are readable without signing in.
  static String publicName(String displayName) =>
      displayName.trim().isNotEmpty ? displayName.trim() : 'مستخدم ONEWAY';
}
