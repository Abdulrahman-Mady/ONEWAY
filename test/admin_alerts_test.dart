import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:one_way_egypt/core/analytics/analytics_service.dart';
import 'package:one_way_egypt/features/admin/admin_alerts.dart';
import 'package:one_way_egypt/features/admin/pending_review_badge.dart';
import 'package:one_way_egypt/features/business/b2b_portal_models.dart';
import 'package:one_way_egypt/features/business/b2b_verification_dashboard.dart';

import 'analytics_service_test.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('admin alerts', () {
    test('each alert opens the list that handles it', () {
      expect(AdminAlerts.placesSegmentFor('new_place_submission'), 2);
      for (final type in [
        'new_business_application',
        'place_ownership_claim',
        'business_place_updated',
        'field_assessment_request',
      ]) {
        expect(AdminAlerts.placesSegmentFor(type), 1, reason: type);
      }
    });

    test('time labels are short Arabic phrases', () {
      final now = DateTime(2026, 12, 1, 12);
      expect(adminTimeAgo(null), 'الآن');
      expect(adminTimeAgo(now.subtract(const Duration(seconds: 20)), now: now), 'الآن');
      expect(adminTimeAgo(now.subtract(const Duration(minutes: 5)), now: now), 'منذ 5 دقيقة');
      expect(adminTimeAgo(now.subtract(const Duration(hours: 3)), now: now), 'منذ 3 ساعة');
      expect(adminTimeAgo(now.subtract(const Duration(days: 2)), now: now), 'منذ 2 يوم');
    });

    test('badge totals add the counts and treat a failed count as zero', () async {
      final totals = await PendingReviewCounts.sumOf([
        Stream<int>.fromIterable([2]),
        Stream<int>.fromIterable([3]),
        Stream<int>.error(Exception('permission-denied')),
      ]).take(3).toList(); // one emission per source; live sources never close
      expect(totals.last, 5);
    });
  });

  group('owner field audit request', () {
    Future<bool> pumpOwnerView(WidgetTester tester, {String? businessId}) async {
      var registerTapped = false;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: B2bVerificationDashboardView(
              snapshot: B2bPortalSnapshot(
                businessId: businessId,
                businessName: businessId == null ? '' : 'مركز النور',
                category: 'مراكز العلاج الطبيعي',
                businessStatus: businessId == null ? 'none' : 'active',
                subscriptionTier: 'free',
                branches: const [],
                reportsCount: 0,
              ),
              analytics: AnalyticsService.forTesting(InMemoryAnalyticsSink()),
              onRegisterBusiness: () => registerTapped = true,
              onRequestFieldAudit: (_) async {},
              onContactSales: (_) {},
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('b2b_tab_verification')));
      await tester.pumpAndSettle();
      return registerTapped;
    }

    Future<void> scrollTo(WidgetTester tester, Key key) =>
        tester.scrollUntilVisible(
          find.byKey(key),
          200,
          scrollable: find.descendant(
            of: find.byKey(const Key('b2b_verification_list')),
            matching: find.byType(Scrollable),
          ),
        );

    testWidgets('without a registered place it asks to register first',
        (tester) async {
      await pumpOwnerView(tester);
      await scrollTo(tester, const Key('b2b_register_first_btn'));
      expect(find.byKey(const Key('b2b_request_audit_btn')), findsNothing);
      expect(find.text('سجّل مكانك أولاً لطلب الفحص الميداني'), findsOneWidget);
    });

    testWidgets('with a registered place the audit can be requested',
        (tester) async {
      await pumpOwnerView(tester, businessId: 'biz_1');
      await scrollTo(tester, const Key('b2b_request_audit_btn'));
      expect(find.byKey(const Key('b2b_register_first_btn')), findsNothing);
    });
  });
}
