import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:one_way_egypt/features/admin/pending_review_badge.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: Center(child: child)));

void main() {
  testWidgets('no badge when nothing is waiting for review', (tester) async {
    await tester.pumpWidget(_host(const CountBadge(count: 0, child: Icon(Icons.inbox_outlined))));
    expect(find.byType(Badge), findsNothing);
    expect(find.byIcon(Icons.inbox_outlined), findsOneWidget);
  });

  testWidgets('red badge shows how many items wait for review', (tester) async {
    await tester.pumpWidget(_host(const CountBadge(count: 7, child: Icon(Icons.inbox_outlined))));
    expect(find.byType(Badge), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('large counts are capped at 99+', (tester) async {
    await tester.pumpWidget(_host(const CountBadge(count: 250, child: Icon(Icons.inbox_outlined))));
    expect(find.text('99+'), findsOneWidget);
  });

  testWidgets('live badge follows the stream and hides on errors', (tester) async {
    await tester.pumpWidget(_host(PendingCountBadge(
      stream: () => Stream<int>.fromIterable([2, 5]),
      child: const Icon(Icons.storefront_outlined),
    )));
    await tester.pumpAndSettle();
    expect(find.text('5'), findsOneWidget);

    await tester.pumpWidget(_host(PendingCountBadge(
      key: const ValueKey('err'),
      stream: () => Stream<int>.error(Exception('permission-denied')),
      child: const Icon(Icons.storefront_outlined),
    )));
    await tester.pumpAndSettle();
    expect(find.byType(Badge), findsNothing);
  });

  test('pending statuses match the community suggestions list', () {
    expect(PendingReviewCounts.pendingSubmissionStatuses, ['new', 'pending', 'underReview']);
  });
}
