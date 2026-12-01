// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/backend/schema/structs/accessibility_features_struct.dart';
import 'package:one_way_egypt/core/theme/oneway_theme.dart';
import 'package:one_way_egypt/features/discovery/nearby_place_card.dart';
import 'package:one_way_egypt/features/discovery/place_card_info.dart';
import 'package:one_way_egypt/flutter_flow/flutter_flow_theme.dart';

class _FakePlaceRef implements DocumentReference<Map<String, dynamic>> {
  _FakePlaceRef(this.id);

  @override
  final String id;

  @override
  String get path => 'places/$id';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlacesRecord _place(Map<String, dynamic> extra) =>
    PlacesRecord.getDocumentFromData({
      'name': 'مستشفى السلام الدولي – المعادي',
      'category': 'طبي ومستشفيات',
      'city': 'المعادي',
      'governorate': 'القاهرة',
      'verification_status': 'verified',
      'location': const GeoPoint(29.98, 31.23),
      ...extra,
    }, _FakePlaceRef('p1'));

Future<void> _pumpCard(
  WidgetTester tester,
  PlacesRecord place, {
  double? distanceKm,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('ar'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('ar'), Locale('en')],
      theme: buildOnewayTheme(LightModeTheme(), Brightness.light),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          textScaler: TextScaler.linear(textScale),
        ),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                // Same height the home screen gives the row.
                height: 292 * textScale.clamp(1.0, 1.5),
                child: Builder(
                  builder: (context) => NearbyPlaceCard(
                    place: place,
                    theme: FlutterFlowTheme.of(context),
                    distanceKm: distanceKm,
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
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('place card info', () {
    test('feature labels follow the accessibility features', () {
      expect(
        placeFeatureLabels(
          AccessibilityFeaturesStruct(
            wheelchairEntrance: true,
            accessibleParking: true,
          ),
        ),
        ['مدخل بدون درجات', 'موقف سيارات'],
      );
      expect(placeFeatureLabels(AccessibilityFeaturesStruct()), isEmpty);
    });

    test('distance is short and readable', () {
      expect(formatDistanceKm(0.004), '10 م');
      expect(formatDistanceKm(0.853), '850 م');
      expect(formatDistanceKm(3.24), '3.2 كم');
      expect(formatDistanceKm(27.4), '27 كم');
    });

    test('directions open Google Maps to the place', () {
      expect(
        directionsUri(29.98, 31.23).toString(),
        'https://www.google.com/maps/dir/?api=1&destination=29.98,31.23&travelmode=walking',
      );
    });
  });

  group('NearbyPlaceCard', () {
    testWidgets('shows status, features, distance, directions and call', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _place({
          'phone_number': '16000',
          'opening_hours': '24 ساعة طوال أيام الأسبوع',
          'address': 'كورنيش النيل، المعادي',
          'accessibility_features': {
            'wheelchairEntrance': true,
            'ramp': true,
            'accessibleParking': true,
          },
        }),
        distanceKm: 3.24,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('مستشفى السلام الدولي – المعادي'), findsOneWidget);
      expect(find.text('طبي ومستشفيات · المعادي'), findsOneWidget);
      expect(find.text('بانتظار فحص ميداني'), findsOneWidget);
      expect(find.text('مدخل بدون درجات'), findsOneWidget);
      expect(find.text('منحدر'), findsOneWidget);
      expect(find.text('‎+1'), findsOneWidget);
      expect(find.text('24 ساعة طوال أيام الأسبوع'), findsOneWidget);
      expect(find.text('3.2 كم'), findsOneWidget);
      expect(find.text('الاتجاهات'), findsOneWidget);
      expect(find.byIcon(Icons.call_rounded), findsOneWidget);
    });

    testWidgets('field-verified place without features or phone', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _place({
          'verification_evidence': 'فحص ميداني بواسطة فريق ONEWAY',
          'address': 'كورنيش النيل، المعادي',
        }),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('كورنيش النيل، المعادي'), findsOneWidget);
      expect(find.text('تم التحقق ميدانياً'), findsOneWidget);
      expect(find.text('لم تُسجَّل تجهيزات الإتاحة بعد'), findsOneWidget);
      expect(find.byIcon(Icons.call_rounded), findsNothing);
      expect(find.byIcon(Icons.near_me_rounded), findsNothing);
    });

    testWidgets('no overflow at the largest supported text size', (
      tester,
    ) async {
      await _pumpCard(
        tester,
        _place({
          'phone_number': '16000',
          'accessibility_features': {'wheelchairEntrance': true, 'ramp': true},
        }),
        distanceKm: 0.85,
        textScale: 1.5,
      );
      expect(tester.takeException(), isNull);
      expect(find.text('الاتجاهات'), findsOneWidget);
    });
  });
}
