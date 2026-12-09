// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';
import 'package:one_way_egypt/app_state.dart';
import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/core/constants/app_constants.dart';
import 'package:one_way_egypt/pages/explore_map/explore_map_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlaceRef implements DocumentReference<Map<String, dynamic>> {
  _FakePlaceRef(this.id);

  @override
  final String id;

  @override
  String get path => 'places/$id';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PlacesRecord _place(
  String id,
  String name,
  String category,
  double lat,
  double lng,
  Map<String, dynamic> features,
) {
  return PlacesRecord.getDocumentFromData(
    {
      'name': name,
      'category': category,
      'city': 'القاهرة',
      'location': GeoPoint(lat, lng),
      'accessibility_features': features,
      'verification_status': 'verified',
      'verification_evidence': 'field audit',
    },
    _FakePlaceRef(id),
  );
}

final _places = [
  _place('h1', 'مستشفى دار الفؤاد', 'طبي ومستشفيات', 30.05, 31.24, {
    'ramp': true,
    'wheelchairEntrance': true,
    'suitableElevator': true,
    'accessibleRestroom': true,
  }),
  _place('m1', 'سيتي ستارز مول', 'تسوق', 30.07, 31.34, {
    'ramp': false,
    'suitableElevator': true,
  }),
  // Nearest to the map centre, so its card comes first.
  _place('c1', 'المتحف المصري', 'ثقافة', 30.0478, 31.2336, {
    'ramp': true,
    'suitableElevator': true,
    'accessibleRestroom': true,
  }),
];

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<List<String>> pumpMap(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    Brightness brightness = Brightness.light,
  }) async {
    final errors = <String>[];
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final msg = details.exceptionAsString();
      if (msg.contains('HTTP request failed') ||
          msg.contains('statusCode: 400') ||
          msg.contains('NetworkImageLoadException')) {
        return;
      }
      errors.add(details.toString());
    };
    addTearDown(() => FlutterError.onError = previous);

    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ChangeNotifierProvider<FFAppState>.value(
        value: FFAppState(),
        child: MaterialApp(
          locale: const Locale('ar'),
          theme: ThemeData(brightness: brightness),
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const [Locale('ar'), Locale('en')],
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(textScale),
              ),
              child: ExploreMapWidget(placesOverride: _places),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    FlutterError.onError = previous;
    return errors;
  }

  List<String> overflows(List<String> errors) =>
      errors.where((e) => e.contains('overflowed')).toList();

  testWidgets('peek sheet lists places with levels and no percentages',
      (tester) async {
    final errors = await pumpMap(tester);

    expect(overflows(errors), isEmpty);
    expect(find.text('3 مكان متاح على الخريطة'), findsOneWidget);
    expect(find.text('مستشفى دار الفؤاد'), findsOneWidget);
    expect(find.text('مهيأ بالكامل'), findsWidgets);
    expect(find.textContaining('%'), findsNothing);
  });

  testWidgets('ramp filter narrows the places', (tester) async {
    await pumpMap(tester);

    await tester.ensureVisible(find.text('منحدر مجهز'));
    await tester.tap(find.text('منحدر مجهز'));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('2 مكان متاح على الخريطة'), findsOneWidget);
    expect(find.text('سيتي ستارز مول'), findsNothing);
  });

  testWidgets('tapping a card opens details with feature states',
      (tester) async {
    final errors = await pumpMap(tester);

    await tester.tap(find.text('المتحف المصري'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(overflows(errors), isEmpty);
    expect(find.text('الاتجاهات'), findsOneWidget);
    expect(find.text('تفاصيل الإتاحة'), findsOneWidget);
    expect(find.text('ابعت تفاصيل الإتاحة لصاحبك/مرافقك'), findsOneWidget);
    expect(find.text('تم التحقق ميدانيًا'), findsOneWidget);
    expect(find.bySemanticsLabel('منحدر: متوفر'), findsOneWidget);
    expect(find.bySemanticsLabel('مدخل كراسي: غير معروف'), findsOneWidget);
    expect(find.textContaining('%'), findsNothing);

    await tester.tap(find.byTooltip('إغلاق'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('الاتجاهات'), findsNothing);
  });

  for (final (name, size, scale, brightness) in <(String, Size, double, Brightness)>[
    ('small phone, max font', const Size(320, 640), AppConstants.maxFontScale, Brightness.light),
    ('dark mode', const Size(390, 844), 1.0, Brightness.dark),
  ]) {
    testWidgets('no overflow: $name', (tester) async {
      final errors = await pumpMap(
        tester,
        size: size,
        textScale: scale,
        brightness: brightness,
      );
      await tester.tap(find.text('المتحف المصري'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(overflows(errors), isEmpty);
    });
  }
}
