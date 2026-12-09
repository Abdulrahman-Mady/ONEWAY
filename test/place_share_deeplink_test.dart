// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:one_way_egypt/auth/user_profile_service.dart';
import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/backend/schema/users_record.dart';
import 'package:one_way_egypt/core/analytics/analytics_service.dart';
import 'package:one_way_egypt/core/constants/app_constants.dart';
import 'package:one_way_egypt/core/theme/oneway_theme.dart';
import 'package:one_way_egypt/features/discovery/nearby_place_card.dart';
import 'package:one_way_egypt/features/discovery/place_share_service.dart';
import 'package:one_way_egypt/flutter_flow/flutter_flow_theme.dart';
import 'package:one_way_egypt/flutter_flow/nav/auth_router.dart';
import 'package:one_way_egypt/pages/place_details/place_details_widget.dart';

class _FakePlaceRef implements DocumentReference<Map<String, dynamic>> {
  _FakePlaceRef(this.id);

  @override
  final String id;

  @override
  String get path => 'places/$id';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CapturingAnalyticsSink implements AnalyticsSink {
  final List<({String name, Map<String, Object>? params})> events = [];

  @override
  Future<void> logEvent(String name, Map<String, Object>? parameters) async {
    events.add((name: name, params: parameters));
  }

  @override
  Future<void> setCollectionEnabled(bool enabled) async {}
  @override
  Future<void> logAppOpen() async {}
  @override
  Future<void> logSignUp(String method) async {}
  @override
  Future<void> logLogin(String method) async {}
  @override
  Future<void> setUserProperty(String name, String? value) async {}
  @override
  Future<void> setUserId(String? userId) async {}
  @override
  Future<void> recordError(
    dynamic exception,
    StackTrace? stack, {
    String? reason,
    bool fatal = false,
    Map<String, Object>? context,
  }) async {}
  @override
  Future<void> logMessage(String message) async {}
  @override
  Future<void> setCustomKeys(Map<String, Object> keys) async {}
}

PlacesRecord _samplePlace({
  String id = 'nmec_cairo',
  String entrancePhotoUrl = 'https://cdn.onewayegypt.org/entrance_ramp.jpg',
  bool verifiedWithEvidence = true,
}) =>
    PlacesRecord.getDocumentFromData(
      {
        'name': 'المتحف القومي للحضارة المصرية',
        'category': 'سياحة وثقافة',
        'city': 'الفسطاط',
        'governorate': 'القاهرة',
        'address': 'عين الصيرة، الفسطاط، القاهرة',
        'photo_url': 'https://cdn.onewayegypt.org/main.jpg',
        'entrance_photo_url': entrancePhotoUrl,
        'elevator_photo_url': 'https://cdn.onewayegypt.org/elevator.jpg',
        'location': const GeoPoint(30.0082, 31.2484),
        'verification_status': 'verified',
        'verification_evidence':
            verifiedWithEvidence ? 'تم الفحص الميداني بواسطة فريق ONEWAY' : '',
        'accessibility_features': {
          'wheelchairEntrance': true,
          'ramp': true,
          'suitableElevator': true,
          'accessibleRestroom': true,
          'accessibleParking': true,
          'corridorWidth': 'أكثر من 150 سم',
          'entranceObstacles': 'لا توجد درجات عند البوابة الرئيسية',
        },
      },
      _FakePlaceRef(id),
    );

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('PlaceShareService deep link & WhatsApp message', () {
    test('builds canonical HTTPS and custom-scheme deep links', () {
      expect(
        PlaceShareService.buildPlaceDeepLink('nmec_cairo').toString(),
        'https://onewayegypt.org/place/nmec_cairo',
      );
      expect(
        PlaceShareService.buildPlaceDeepLink('place with space').toString(),
        'https://onewayegypt.org/place/place%20with%20space',
      );
      expect(
        PlaceShareService.buildPlaceDeepLink('  ').toString(),
        AppConstants.officialWebsiteUrl,
      );
      expect(
        PlaceShareService.buildCustomSchemeDeepLink('nmec_cairo').toString(),
        'onewayegypt://onewayegypt.org/place/nmec_cairo',
      );
    });

    test(
      'companion WhatsApp message places ONEWAY deep link BEFORE Google Maps so WhatsApp previews entrance/ramp photo',
      () {
        final place = _samplePlace();
        final msg = PlaceShareService.buildCompanionShareMessage(place);

        expect(msg, contains('المتحف القومي للحضارة المصرية'));
        expect(msg, contains('مدخل مناسب للكراسي'));
        expect(msg, contains('منحدر (رامب)'));
        expect(msg, contains('موثّق ومفحوص ميدانياً'));
        expect(msg, contains('صور المدخل والمنحدر'));
        expect(msg, contains('أكثر من 150 سم'));
        expect(msg, contains('لا توجد درجات عند البوابة الرئيسية'));

        final onewayIdx =
            msg.indexOf('https://onewayegypt.org/place/nmec_cairo');
        final mapsIdx = msg.indexOf('https://maps.google.com/?q=');
        expect(onewayIdx, greaterThan(-1));
        expect(mapsIdx, greaterThan(onewayIdx));
      },
    );

    test('supports English companion share message', () {
      final place = _samplePlace();
      final msg = PlaceShareService.buildCompanionShareMessage(
        place,
        isEnglish: true,
      );

      expect(msg, contains('Accessibility details'));
      expect(msg, contains('Wheelchair-accessible entrance'));
      expect(msg, contains('View entrance & ramp photos'));
      expect(msg, contains('https://onewayegypt.org/place/nmec_cairo'));
    });

    test('tries native whatsapp:// first on mobile then falls back to wa.me',
        () async {
      final place = _samplePlace();
      final sink = _CapturingAnalyticsSink();
      final analytics = AnalyticsService.forTesting(sink);
      final triedUris = <Uri>[];

      final outcome = await PlaceShareService.shareOnWhatsApp(
        place: place,
        source: 'companion_cta',
        isWebOverride: false,
        analytics: analytics,
        launcher: (uri, {LaunchMode mode = LaunchMode.externalApplication}) async {
          triedUris.add(uri);
          // Simulate native whatsapp:// unavailable, wa.me succeeds.
          return uri.scheme == 'https';
        },
        clipboardWriter: (_) async {},
      );

      expect(outcome, PlaceShareOutcome.openedWhatsApp);
      expect(triedUris.length, 2);
      expect(triedUris[0].scheme, 'whatsapp');
      expect(triedUris[1].host, 'wa.me');
      expect(
        triedUris[1].queryParameters['text'] ?? '',
        contains('https://onewayegypt.org/place/nmec_cairo'),
      );
      expect(sink.events.single.name, AnalyticsEvents.placeShared);
      expect(sink.events.single.params?['method'],
          'whatsapp_deeplink_companion_cta');
    });

    test('copies message with deep link to clipboard when launchers fail',
        () async {
      final place = _samplePlace();
      final sink = _CapturingAnalyticsSink();
      final analytics = AnalyticsService.forTesting(sink);
      String? copiedText;

      final outcome = await PlaceShareService.shareOnWhatsApp(
        place: place,
        source: 'map_sheet',
        isWebOverride: false,
        analytics: analytics,
        launcher: (_, {LaunchMode mode = LaunchMode.externalApplication}) async =>
            false,
        clipboardWriter: (text) async => copiedText = text,
      );

      expect(outcome, PlaceShareOutcome.copiedToClipboard);
      expect(copiedText, contains('https://onewayegypt.org/place/nmec_cairo'));
      expect(sink.events.single.params?['method'],
          'clipboard_deeplink_map_sheet');
    });
  });

  group('Deep link route & auth redirect safety', () {
    test('AuthRouter allows only shareable place deep links as post-auth redirect',
        () {
      expect(AuthRouter.isAllowedDeepLinkRedirect('/place/nmec_cairo'), isTrue);
      expect(
        AuthRouter.isAllowedDeepLinkRedirect('/place-details?id=nmec_cairo'),
        isTrue,
      );
      expect(AuthRouter.isAllowedDeepLinkRedirect('/home'), isFalse);
      expect(AuthRouter.isAllowedDeepLinkRedirect('/login'), isFalse);
      expect(AuthRouter.isAllowedDeepLinkRedirect('https://evil.com/place/1'),
          isFalse);
      expect(AuthRouter.isAllowedDeepLinkRedirect(null), isFalse);
      expect(PlaceDetailsWidget.deepLinkRoutePath, '/place/:id');
    });

    test('UserProfileService.isProfileComplete requires only name and mobility preference',
        () {
      final minimalUser = UsersRecord.getDocumentFromData(
        {
          'uid': 'u1',
          'display_name': 'أحمد علي',
          'mobility_type': 'كرسي متحرك',
        },
        _FakePlaceRef('u1'),
      );
      expect(UserProfileService.instance.isProfileComplete(minimalUser), isTrue);
      expect(UserProfileService.instance.getMissingFields(minimalUser), isEmpty);

      final missingMobility = UsersRecord.getDocumentFromData(
        {
          'uid': 'u2',
          'display_name': 'أحمد علي',
        },
        _FakePlaceRef('u2'),
      );
      expect(
        UserProfileService.instance.isProfileComplete(missingMobility),
        isFalse,
      );
      expect(
        UserProfileService.instance.getMissingFields(missingMobility),
        ['mobility_type'],
      );
    });
  });

  group('NearbyPlaceCard WhatsApp share button', () {
    testWidgets('renders WhatsApp companion share tooltip cleanly without overflow',
        (tester) async {
      final place = _samplePlace();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          theme: buildOnewayTheme(LightModeTheme(), Brightness.light),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(400, 800),
              textScaler: TextScaler.linear(1.5),
            ),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Scaffold(
                body: Center(
                  child: SizedBox(
                    height: 292 * 1.5,
                    child: Builder(
                      builder: (context) => NearbyPlaceCard(
                        place: place,
                        theme: FlutterFlowTheme.of(context),
                        distanceKm: 1.4,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.byTooltip('ابعت تفاصيل الإتاحة لصاحبك/مرافقك'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
