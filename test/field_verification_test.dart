// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/core/constants/feature_flags.dart';
import 'package:one_way_egypt/features/admin/field_verification.dart';
import 'package:one_way_egypt/features/admin/pending_review_badge.dart';

class _Ref implements DocumentReference<Map<String, dynamic>> {
  _Ref(this.id);
  @override
  final String id;
  @override
  String get path => 'places/$id';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlacesRecord _place(String status, String evidence) =>
    PlacesRecord.getDocumentFromData({
      'name': 'مكان',
      'category': 'تسوق',
      'verification_status': status,
      'verification_evidence': evidence,
    }, _Ref('p'));

void main() {
  group('field verification switch', () {
    final at = DateTime(2026, 12, 7);

    test('turning it on writes a dated evidence line', () {
      expect(fieldVerificationEvidence(at: at),
          'تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-07');
      expect(fieldVerificationEvidence(notes: '  المصعد يعمل ', at: at),
          'تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-07 — المصعد يعمل');
    });

    test('notes come back for editing, older free text is kept', () {
      expect(fieldVerificationNotes(fieldVerificationEvidence(at: at)), '');
      expect(
          fieldVerificationNotes(
              fieldVerificationEvidence(notes: 'المصعد يعمل', at: at)),
          'المصعد يعمل');
      expect(fieldVerificationNotes('فحص قديم مكتوب يدوياً'),
          'فحص قديم مكتوب يدوياً');
    });

    test('badge follows publish + switch', () {
      final evidence = fieldVerificationEvidence(at: at);
      expect(_place('verified', evidence).effectiveVerificationStatus, 'verified');
      expect(_place('verified', '').effectiveVerificationStatus, 'pendingFieldAudit');
      expect(_place('needsUpdate', '').isGenuinelyVerified, isFalse);
    });
  });

  group('Visited by ONEWAY badge expiry (12 months)', () {
    PlacesRecord visited({DateTime? visitAt, DateTime? lastCheck}) =>
        PlacesRecord.getDocumentFromData({
          'name': 'مكان',
          'category': 'تسوق',
          'verification_status': 'verified',
          'verification_evidence':
              'تم الفحص الميداني بواسطة فريق ONEWAY بتاريخ 2026-12-01',
          'field_visit_id': ?(visitAt == null ? null : 'visit_1'),
          'field_visit_at': ?visitAt,
          'last_verified_at': ?lastCheck,
        }, _Ref('p'));

    final now = DateTime(2026, 12, 8);

    test('a recorded visit under 12 months shows the badge', () {
      final p = visited(visitAt: DateTime(2026, 12, 1));
      expect(p.hasFieldVisit(), isTrue);
      expect(p.isFieldVisitValidAt(now), isTrue);
    });

    test('a visit older than 12 months no longer shows it', () {
      expect(visited(visitAt: DateTime(2025, 11, 30)).isFieldVisitValidAt(now),
          isFalse);
    });

    test('the recorded visit wins over an older last-check date', () {
      final p = visited(
          visitAt: DateTime(2026, 11, 1), lastCheck: DateTime(2024, 1, 1));
      expect(p.fieldCheckedAt, DateTime(2026, 11, 1));
      expect(p.isFieldVisitValidAt(now), isTrue);
    });

    test('places checked before visit records use their last check', () {
      expect(visited(lastCheck: DateTime(2026, 6, 1)).isFieldVisitValidAt(now),
          isTrue);
      expect(visited(lastCheck: DateTime(2025, 6, 1)).isFieldVisitValidAt(now),
          isFalse);
      // No date at all (oldest 1.0.6 data): badge kept.
      expect(visited().isFieldVisitValidAt(now), isTrue);
    });

    test('an unpublished place never shows it', () {
      final p = PlacesRecord.getDocumentFromData({
        'name': 'مكان',
        'category': 'تسوق',
        'verification_status': 'needsUpdate',
        'verification_evidence': 'تم الفحص',
        'field_visit_at': DateTime(2026, 12, 1),
      }, _Ref('p'));
      expect(p.isFieldVisitValidAt(now), isFalse);
    });
  });

  test('community suggestions list shows only those waiting for review', () {
    expect(PendingReviewCounts.pendingSubmissionStatuses,
        isNot(contains('approved')));
    expect(PendingReviewCounts.pendingSubmissionStatuses,
        isNot(contains('rejected')));
  });

  test('government information is hidden in this release', () {
    expect(FeatureFlags.governmentInfo, isFalse);
  });
}
