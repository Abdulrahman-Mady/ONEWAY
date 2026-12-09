// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/features/admin/field_visit_sheet.dart';

class _Ref implements DocumentReference<Map<String, dynamic>> {
  _Ref(this.id);
  @override
  final String id;
  @override
  String get path => 'places/$id';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final _place = PlacesRecord.getDocumentFromData({
  'name': 'مكتبة القاهرة',
  'category': 'ثقافة',
  'verification_status': 'verified',
  'accessibility_features': {'ramp': true, 'suitableElevator': false},
}, _Ref('p1'));

Widget _host(void Function(BuildContext) open) => MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => open(context),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('record sheet starts from the place features, dated today',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
        _host((c) => showRecordFieldVisitSheet(c, _place)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('تسجيل زيارة ميدانية: مكتبة القاهرة'), findsOneWidget);
    final today = FieldVisitService.dateOnly(DateTime.now());
    expect(find.text(today), findsOneWidget);

    SwitchListTile tile(String key) =>
        tester.widget<SwitchListTile>(find.byKey(Key('field_visit_$key')));
    expect(tile('ramp').value, isTrue);
    expect(tile('suitableElevator').value, isFalse);
    expect(find.byKey(const Key('field_visit_notes')), findsOneWidget);
    expect(find.byKey(const Key('field_visit_save')), findsOneWidget);
    // The badge is described honestly: a ONEWAY visit, not accreditation.
    expect(find.textContaining('ليست اعتماداً حكومياً'), findsOneWidget);
  });

  testWidgets('revoking requires a reason before anything is sent',
      (tester) async {
    await tester.pumpWidget(
        _host((c) => showRevokeFieldVisitDialog(c, _place)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('field_visit_revoke_confirm')));
    await tester.pump();
    expect(find.text('اكتب سبب الإلغاء.'), findsOneWidget);
    // Still open: nothing was sent to the server.
    expect(find.text('إلغاء شارة الزيارة الميدانية'), findsOneWidget);
  });

  test('dates are sent as YYYY-MM-DD', () {
    expect(FieldVisitService.dateOnly(DateTime(2026, 3, 7)), '2026-03-07');
  });
}
