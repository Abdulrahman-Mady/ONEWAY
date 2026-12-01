import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:one_way_egypt/features/moderation/moderation_service.dart';
import 'package:one_way_egypt/features/moderation/report_content_sheet.dart';

void main() {
  group('ModerationService.buildReportData', () {
    final review = ReportTarget.review(
      reviewId: 'r1',
      authorId: 'author',
      placeId: 'p1',
      comment: '  bad words  ',
      authorName: 'Ali',
    );

    test('writes wire values, owner and an open status', () {
      final data = ModerationService.buildReportData(
        reporterId: 'me',
        target: review,
        reason: ReportReason.falseInfo,
        details: '  wrong ramp ',
        createdAt: Timestamp(0, 0),
      );
      expect(data['reporter_id'], 'me');
      expect(data['target_type'], 'review');
      expect(data['target_id'], 'r1');
      expect(data['target_owner_id'], 'author');
      expect(data['place_id'], 'p1');
      expect(data['reason'], 'false_info');
      expect(data['details'], 'wrong ramp');
      expect(data['content_snapshot'], 'bad words');
      expect(data['status'], 'open');
    });

    test('omits empty optional fields and clips long text', () {
      final data = ModerationService.buildReportData(
        reporterId: 'me',
        target: ReportTarget.user(userId: 'u2'),
        reason: ReportReason.other,
        details: 'x' * 5000,
        createdAt: Timestamp(0, 0),
      );
      expect(data.containsKey('place_id'), isFalse);
      expect(data.containsKey('content_snapshot'), isFalse);
      expect(data['target_owner_id'], 'u2');
      expect((data['details'] as String).length,
          ModerationService.maxDetailsLength);
    });

    test('place reports carry no owner', () {
      final data = ModerationService.buildReportData(
        reporterId: 'me',
        target: ReportTarget.place(placeId: 'p9', name: 'Mall'),
        reason: ReportReason.sexual,
        createdAt: Timestamp(0, 0),
      );
      expect(data['target_type'], 'place');
      expect(data['target_owner_id'], '');
      expect(data['place_id'], 'p9');
    });
  });

  test('every reason round-trips through its wire value', () {
    for (final r in ReportReason.values) {
      expect(ReportReason.fromWire(r.wire), r);
    }
    expect(ReportReason.fromWire('nope'), isNull);
  });

  test('block document id is blocker_blocked', () {
    expect(ModerationService.blockDocId('a', 'b'), 'a_b');
  });

  test('HiddenContent hides blocked authors and reported reviews', () {
    const hidden = HiddenContent(
      blockedUserIds: {'troll'},
      reportedReviewIds: {'r7'},
    );
    expect(hidden.hidesReview(reviewId: 'r1', authorId: 'troll'), isTrue);
    expect(hidden.hidesReview(reviewId: 'r7', authorId: 'nice'), isTrue);
    expect(hidden.hidesReview(reviewId: 'r2', authorId: 'nice'), isFalse);
    expect(HiddenContent.empty.hidesReview(reviewId: 'r', authorId: 'a'),
        isFalse);
  });

  test('combineHidden waits for both lists and survives errors', () async {
    final blocked = StreamController<Set<String>>();
    final reported = StreamController<Set<String>>();
    final values = <HiddenContent>[];
    final sub = ModerationService.combineHidden(blocked.stream, reported.stream)
        .listen(values.add);

    blocked.add({'u1'});
    await Future<void>.delayed(Duration.zero);
    expect(values, isEmpty, reason: 'needs both lists before emitting');

    reported.addError(Exception('offline'));
    await Future<void>.delayed(Duration.zero);
    expect(values.single.blockedUserIds, {'u1'});
    expect(values.single.reportedReviewIds, isEmpty);

    reported.add({'r1'});
    await Future<void>.delayed(Duration.zero);
    expect(values.last.reportedReviewIds, {'r1'});

    await sub.cancel();
    await blocked.close();
    await reported.close();
  });

  group('report sheet', () {
    Future<void> openSheet(
      WidgetTester tester,
      ReportSubmitter submit, {
      List<bool>? results,
    }) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final sent = await showReportContentSheet(
                  context,
                  ReportTarget.review(
                    reviewId: 'r1',
                    authorId: 'author',
                    placeId: 'p1',
                    comment: 'some review text',
                    authorName: 'Ali',
                  ),
                  reporterId: 'me',
                  submit: submit,
                );
                results?.add(sent);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('lists every reason and requires one', (tester) async {
      var calls = 0;
      await openSheet(tester, (_, _) async => calls++);

      expect(find.text('Report review'), findsOneWidget);
      expect(find.text('Review by: Ali'), findsOneWidget);
      for (final r in ReportReason.values) {
        expect(find.byKey(Key('report_reason_${r.wire}')), findsOneWidget);
      }

      await tester.ensureVisible(find.byKey(const Key('report_submit_btn')));
      await tester.tap(find.byKey(const Key('report_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Please choose a reason.'), findsOneWidget);
      expect(calls, 0);
    });

    testWidgets('"other" needs a description', (tester) async {
      var calls = 0;
      await openSheet(tester, (_, _) async => calls++);

      await tester.ensureVisible(find.byKey(const Key('report_reason_other')));
      await tester.tap(find.byKey(const Key('report_reason_other')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_submit_btn')));
      await tester.tap(find.byKey(const Key('report_submit_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Please briefly describe the problem.'), findsOneWidget);
      expect(calls, 0);
    });

    testWidgets('sends the chosen reason and confirms', (tester) async {
      ReportReason? sentReason;
      String? sentDetails;
      final results = <bool>[];
      await openSheet(tester, (reason, details) async {
        sentReason = reason;
        sentDetails = details;
      }, results: results);

      await tester.tap(find.byKey(const Key('report_reason_harassment')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('report_details_field')), 'threatening');
      await tester.ensureVisible(find.byKey(const Key('report_submit_btn')));
      await tester.tap(find.byKey(const Key('report_submit_btn')));
      await tester.pumpAndSettle();

      expect(sentReason, ReportReason.harassment);
      expect(sentDetails, 'threatening');
      expect(results, [true]);
      expect(find.byType(ReportContentSheet), findsNothing);
      expect(find.textContaining('This review is now hidden for you'),
          findsOneWidget);
    });

    testWidgets('a failed send keeps the sheet open with an error',
        (tester) async {
      await openSheet(tester, (_, _) async => throw Exception('offline'));

      await tester.tap(find.byKey(const Key('report_reason_spam')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('report_submit_btn')));
      await tester.tap(find.byKey(const Key('report_submit_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(ReportContentSheet), findsOneWidget);
      expect(find.textContaining('Could not send the report'), findsOneWidget);
    });
  });

  testWidgets('blocking asks for confirmation first', (tester) async {
    var blocked = 0;
    final results = <bool>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(await confirmAndBlockUser(
              context,
              userId: 'troll',
              displayName: 'Troll',
              blockerId: 'me',
              block: () async => blocked++,
            )),
            child: const Text('block'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('block'));
    await tester.pumpAndSettle();
    expect(find.text('Block Troll?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(blocked, 0);

    await tester.tap(find.text('block'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_block_btn')));
    await tester.pumpAndSettle();
    expect(blocked, 1);
    expect(results, [false, true]);
    expect(find.text('Troll has been blocked.'), findsOneWidget);
  });

  testWidgets('you cannot block yourself', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) {
        ctx = context;
        return const SizedBox();
      }),
    ));
    expect(
      await confirmAndBlockUser(ctx, userId: 'me', blockerId: 'me'),
      isFalse,
    );
  });
}
