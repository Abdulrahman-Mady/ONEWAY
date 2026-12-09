import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

/// What a user can report from inside the app.
/// `aiResponse`: an answer of the AI assistant, reportable as Google Play's
/// AI-Generated Content policy requires.
enum ReportTargetType { review, user, place, aiResponse }

/// Reasons offered in the report sheet.
///
/// The wire values are stored in `contentReports.reason` and validated by
/// `firestore.rules` (`isValidContentReport`): keep both lists in sync.
enum ReportReason {
  spam('spam'),
  offensive('offensive'),
  harassment('harassment'),
  sexual('sexual'),
  violence('violence'),
  falseInfo('false_info'),
  personalInfo('personal_info'),
  other('other');

  const ReportReason(this.wire);
  final String wire;

  static ReportReason? fromWire(String? value) {
    for (final r in values) {
      if (r.wire == value) return r;
    }
    return null;
  }
}

/// The piece of user-generated content (or the user) being reported.
@immutable
class ReportTarget {
  const ReportTarget({
    required this.type,
    required this.id,
    this.ownerId = '',
    this.placeId = '',
    this.snapshot = '',
    this.label = '',
  });

  /// A published review on a place.
  factory ReportTarget.review({
    required String reviewId,
    required String authorId,
    required String placeId,
    required String comment,
    String authorName = '',
  }) =>
      ReportTarget(
        type: ReportTargetType.review,
        id: reviewId,
        ownerId: authorId,
        placeId: placeId,
        snapshot: comment,
        label: authorName,
      );

  /// The author of a review, reported as a user.
  factory ReportTarget.user({
    required String userId,
    String displayName = '',
    String placeId = '',
  }) =>
      ReportTarget(
        type: ReportTargetType.user,
        id: userId,
        ownerId: userId,
        placeId: placeId,
        label: displayName,
      );

  /// A place's public content (photos, name or description).
  factory ReportTarget.place({required String placeId, String name = ''}) =>
      ReportTarget(
        type: ReportTargetType.place,
        id: placeId,
        placeId: placeId,
        snapshot: name,
        label: name,
      );

  /// An answer of the AI assistant (no author; the text is kept as the
  /// snapshot so moderators see exactly what was said).
  factory ReportTarget.aiResponse({
    required String messageId,
    required String text,
  }) =>
      ReportTarget(
        type: ReportTargetType.aiResponse,
        id: messageId,
        snapshot: text,
        label: 'رد المساعد الذكي',
      );

  final ReportTargetType type;

  /// Review id, user uid, place id or assistant message id.
  final String id;

  /// Uid of the person who wrote the content ('' for places).
  final String ownerId;
  final String placeId;

  /// Copy of the reported text so moderators see it even if it is edited.
  final String snapshot;

  /// Human-readable name for the UI (author or place name).
  final String label;
}

/// What the signed-in user has chosen not to see.
@immutable
class HiddenContent {
  const HiddenContent({
    this.blockedUserIds = const <String>{},
    this.reportedReviewIds = const <String>{},
  });

  static const empty = HiddenContent();

  final Set<String> blockedUserIds;
  final Set<String> reportedReviewIds;

  /// True when a review must be hidden for this user: its author is blocked
  /// or the user already reported it.
  bool hidesReview({required String reviewId, required String authorId}) =>
      blockedUserIds.contains(authorId) || reportedReviewIds.contains(reviewId);

  bool isBlocked(String userId) => blockedUserIds.contains(userId);
}

/// Reporting and blocking for user-generated content (Google Play UGC policy).
///
/// Firestore layout (see `firestore.rules`):
/// - `contentReports/{autoId}`: one report, readable by its reporter and by
///   admins/moderators; only moderators change `status`.
/// - `userBlocks/{blockerUid}_{blockedUid}`: owner-scoped block list.
class ModerationService {
  ModerationService({FirebaseFirestore? firestore}) : _firestore = firestore;

  static final ModerationService instance = ModerationService();

  static const String reportsCollection = 'contentReports';
  static const String blocksCollection = 'userBlocks';

  static const int maxDetailsLength = 1000;
  static const int maxSnapshotLength = 2000;
  static const int maxNameLength = 120;

  final FirebaseFirestore? _firestore;
  FirebaseFirestore get _db => _firestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get reports =>
      _db.collection(reportsCollection);
  CollectionReference<Map<String, dynamic>> get blocks =>
      _db.collection(blocksCollection);

  static String blockDocId(String blockerId, String blockedId) =>
      '${blockerId}_$blockedId';

  static String _clip(String value, int max) =>
      value.length <= max ? value : value.substring(0, max);

  /// The document written for a new report. Pure so it can be unit-tested.
  @visibleForTesting
  static Map<String, dynamic> buildReportData({
    required String reporterId,
    required ReportTarget target,
    required ReportReason reason,
    String details = '',
    Object? createdAt,
  }) {
    final trimmedDetails = details.trim();
    final snapshot = target.snapshot.trim();
    return {
      'reporter_id': reporterId,
      'target_type': target.type.name,
      'target_id': target.id,
      'target_owner_id': target.ownerId,
      if (target.placeId.isNotEmpty) 'place_id': target.placeId,
      'reason': reason.wire,
      if (trimmedDetails.isNotEmpty)
        'details': _clip(trimmedDetails, maxDetailsLength),
      if (snapshot.isNotEmpty)
        'content_snapshot': _clip(snapshot, maxSnapshotLength),
      'status': 'open',
      'created_at': createdAt ?? FieldValue.serverTimestamp(),
    };
  }

  Future<void> submitReport({
    required String reporterId,
    required ReportTarget target,
    required ReportReason reason,
    String details = '',
  }) async {
    await reports.add(buildReportData(
      reporterId: reporterId,
      target: target,
      reason: reason,
      details: details,
    ));
  }

  Future<void> blockUser({
    required String blockerId,
    required String blockedId,
    String blockedName = '',
  }) async {
    await blocks.doc(blockDocId(blockerId, blockedId)).set({
      'blocker_id': blockerId,
      'blocked_id': blockedId,
      if (blockedName.trim().isNotEmpty)
        'blocked_name': _clip(blockedName.trim(), maxNameLength),
      'created_at': FieldValue.serverTimestamp(),
    });
  }

  Future<void> unblockUser({
    required String blockerId,
    required String blockedId,
  }) =>
      blocks.doc(blockDocId(blockerId, blockedId)).delete();

  /// The signed-in user's block list, newest first.
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> blockedUsers(
      String uid) {
    if (uid.isEmpty) return Stream.value(const []);
    return blocks.where('blocker_id', isEqualTo: uid).snapshots().map((s) {
      final docs = s.docs.toList();
      docs.sort((a, b) {
        final ta = a.data()['created_at'];
        final tb = b.data()['created_at'];
        if (ta is Timestamp && tb is Timestamp) return tb.compareTo(ta);
        return 0;
      });
      return docs;
    });
  }

  /// Blocked authors and already-reported reviews, combined into one stream.
  /// Errors (offline, rules) degrade to "nothing hidden" instead of breaking
  /// the review list.
  Stream<HiddenContent> hiddenContent(String uid) {
    if (uid.isEmpty) return Stream.value(HiddenContent.empty);

    final blocked = blocks
        .where('blocker_id', isEqualTo: uid)
        .snapshots()
        .map((s) => s.docs
            .map((d) => (d.data()['blocked_id'] as String?) ?? '')
            .where((id) => id.isNotEmpty)
            .toSet());
    final reported = reports
        .where('reporter_id', isEqualTo: uid)
        .where('target_type', isEqualTo: ReportTargetType.review.name)
        .snapshots()
        .map((s) => s.docs
            .map((d) => (d.data()['target_id'] as String?) ?? '')
            .where((id) => id.isNotEmpty)
            .toSet());
    return combineHidden(blocked, reported);
  }

  /// Merges the two id streams; emits once both have produced a value.
  @visibleForTesting
  static Stream<HiddenContent> combineHidden(
    Stream<Set<String>> blocked,
    Stream<Set<String>> reported,
  ) {
    late StreamController<HiddenContent> controller;
    StreamSubscription<Set<String>>? subBlocked;
    StreamSubscription<Set<String>>? subReported;
    Set<String>? lastBlocked;
    Set<String>? lastReported;

    void emit() {
      if (lastBlocked == null || lastReported == null) return;
      controller.add(HiddenContent(
        blockedUserIds: lastBlocked!,
        reportedReviewIds: lastReported!,
      ));
    }

    controller = StreamController<HiddenContent>(
      onListen: () {
        subBlocked = blocked.listen(
          (v) {
            lastBlocked = v;
            emit();
          },
          onError: (_) {
            lastBlocked ??= const <String>{};
            emit();
          },
        );
        subReported = reported.listen(
          (v) {
            lastReported = v;
            emit();
          },
          onError: (_) {
            lastReported ??= const <String>{};
            emit();
          },
        );
      },
      onCancel: () async {
        await subBlocked?.cancel();
        await subReported?.cancel();
      },
    );
    return controller.stream;
  }

  /// Removes the user's own blocks and reports (account deletion).
  Future<void> deleteUserModerationData(String uid) async {
    if (uid.isEmpty) return;
    final ownBlocks =
        await blocks.where('blocker_id', isEqualTo: uid).limit(200).get();
    for (final doc in ownBlocks.docs) {
      await doc.reference.delete();
    }
    final ownReports =
        await reports.where('reporter_id', isEqualTo: uid).limit(200).get();
    for (final doc in ownReports.docs) {
      await doc.reference.delete();
    }
  }
}
