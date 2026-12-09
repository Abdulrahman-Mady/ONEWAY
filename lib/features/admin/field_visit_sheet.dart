import 'package:cloud_functions/cloud_functions.dart';
import 'package:material_ui/material_ui.dart';

import '/backend/schema/places_record.dart';

/// "Visited by ONEWAY" field visits, recorded and revoked through the
/// recordFieldVisit / revokeFieldVisit Cloud Functions (audit BIZ-01).
///
/// The server takes the inspector from the admin's sign-in, checks the date
/// and writes the visit record and the place in one transaction; the app
/// cannot write either directly (firestore.rules).
class FieldVisitService {
  FieldVisitService._();
  static final FieldVisitService instance = FieldVisitService._();

  /// Checklist items shown to the inspector, in the order of the place form.
  static const checklistLabels = <String, String>{
    'wheelchairEntrance': 'مدخل مناسب للكرسي المتحرك',
    'ramp': 'منحدر (رامب)',
    'suitableElevator': 'مصعد مناسب',
    'accessibleRestroom': 'حمام مجهز',
    'accessibleParking': 'موقف سيارات مخصص',
    'handrails': 'درابزين',
    'staffAssistance': 'مساعدة من الموظفين',
  };

  /// How far back a visit may be recorded (server: MAX_RECORDING_DELAY_DAYS).
  static const maxRecordingDelay = Duration(days: 90);

  static String dateOnly(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> record({
    required String placeId,
    required DateTime visitedOn,
    required Map<String, bool> checklist,
    String notes = '',
  }) async {
    await FirebaseFunctions.instance.httpsCallable('recordFieldVisit').call({
      'placeId': placeId,
      'visitedOn': dateOnly(visitedOn),
      'checklist': checklist,
      'notes': notes.trim(),
    });
  }

  Future<void> revoke({required String placeId, required String reason}) async {
    await FirebaseFunctions.instance.httpsCallable('revokeFieldVisit').call({
      'placeId': placeId,
      'reason': reason.trim(),
    });
  }

  /// A short Arabic message for a failed call.
  static String errorMessage(Object error) {
    if (error is FirebaseFunctionsException) {
      switch (error.code) {
        case 'permission-denied':
          return 'تسجيل الزيارات الميدانية متاح لأدمن ONEWAY فقط.';
        case 'failed-precondition':
          return 'انشر المكان أولاً قبل تسجيل زيارة ميدانية.';
        case 'invalid-argument':
          return 'بيانات الزيارة غير مكتملة: ${error.message ?? ''}';
        case 'not-found':
          return 'المكان غير موجود.';
        case 'unavailable':
        case 'deadline-exceeded':
          return 'تعذر الاتصال بالخادم. تحقق من الإنترنت وحاول مرة أخرى.';
      }
    }
    return 'تعذر حفظ الزيارة: $error';
  }
}

/// Bottom sheet to record a field visit. Returns true when it was saved.
Future<bool?> showRecordFieldVisitSheet(
  BuildContext context,
  PlacesRecord place,
) {
  final features = place.accessibilityFeatures;
  final checklist = <String, bool>{
    'wheelchairEntrance': features.wheelchairEntrance,
    'ramp': features.ramp,
    'suitableElevator': features.suitableElevator,
    'accessibleRestroom': features.accessibleRestroom,
    'accessibleParking': features.accessibleParking,
    'handrails': false,
    'staffAssistance': false,
  };
  final notesCtrl = TextEditingController();
  final today = DateTime.now();
  DateTime visitedOn = DateTime(today.year, today.month, today.day);
  bool saving = false;
  String? error;

  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: StatefulBuilder(
        builder: (ctx, setState) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'تسجيل زيارة ميدانية: ${place.name}',
                    style: Theme.of(ctx).textTheme.titleMedium,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'سجّل زيارة حقيقية قام بها فريق ONEWAY للمكان. الشارة تظهر للمستخدمين 12 شهراً من تاريخ الزيارة، وهي ليست اعتماداً حكومياً.',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                ListTile(
                  key: const Key('field_visit_date'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_rounded),
                  title: const Text('تاريخ الزيارة'),
                  subtitle: Text(FieldVisitService.dateOnly(visitedOn)),
                  trailing: const Icon(Icons.edit_calendar_rounded),
                  onTap: saving
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: ctx,
                            initialDate: visitedOn,
                            firstDate: today
                                .subtract(FieldVisitService.maxRecordingDelay),
                            lastDate: today,
                            helpText: 'تاريخ الزيارة الميدانية',
                          );
                          if (picked != null) {
                            setState(() => visitedOn = picked);
                          }
                        },
                ),
                const Divider(),
                const Text(
                  'ما تم التحقق منه في الزيارة:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                for (final entry in FieldVisitService.checklistLabels.entries)
                  SwitchListTile(
                    key: Key('field_visit_${entry.key}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(entry.value),
                    value: checklist[entry.key] ?? false,
                    onChanged: saving
                        ? null
                        : (v) => setState(() => checklist[entry.key] = v),
                  ),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('field_visit_notes'),
                  controller: notesCtrl,
                  maxLines: 3,
                  maxLength: 1000,
                  decoration: const InputDecoration(
                    labelText: 'ملاحظات الزيارة (اختياري)',
                    hintText: 'مثال: المنحدر بميل مناسب والمصعد يعمل',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('field_visit_save'),
                  icon: saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.verified_rounded),
                  label: Text(saving ? 'جاري الحفظ...' : 'حفظ الزيارة'),
                  onPressed: saving
                      ? null
                      : () async {
                          setState(() {
                            saving = true;
                            error = null;
                          });
                          try {
                            await FieldVisitService.instance.record(
                              placeId: place.reference.id,
                              visitedOn: visitedOn,
                              checklist: checklist,
                              notes: notesCtrl.text,
                            );
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          } catch (e) {
                            setState(() {
                              saving = false;
                              error = FieldVisitService.errorMessage(e);
                            });
                          }
                        },
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// Dialog to revoke the badge, with a required reason. Returns true when done.
Future<bool?> showRevokeFieldVisitDialog(
  BuildContext context,
  PlacesRecord place,
) {
  final reasonCtrl = TextEditingController();
  bool saving = false;
  String? error;

  return showDialog<bool>(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('إلغاء شارة الزيارة الميدانية'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('المكان: ${place.name}'),
              const SizedBox(height: 10),
              TextField(
                key: const Key('field_visit_revoke_reason'),
                controller: reasonCtrl,
                maxLines: 2,
                maxLength: 500,
                decoration: const InputDecoration(
                  labelText: 'سبب الإلغاء (مطلوب)',
                  hintText: 'مثال: المنحدر اتشال أثناء التجديدات',
                  border: OutlineInputBorder(),
                ),
              ),
              if (error != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx, false),
              child: const Text('رجوع'),
            ),
            FilledButton(
              key: const Key('field_visit_revoke_confirm'),
              onPressed: saving
                  ? null
                  : () async {
                      if (reasonCtrl.text.trim().isEmpty) {
                        setState(() => error = 'اكتب سبب الإلغاء.');
                        return;
                      }
                      setState(() {
                        saving = true;
                        error = null;
                      });
                      try {
                        await FieldVisitService.instance.revoke(
                          placeId: place.reference.id,
                          reason: reasonCtrl.text,
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        setState(() {
                          saving = false;
                          error = FieldVisitService.errorMessage(e);
                        });
                      }
                    },
              child: const Text('إلغاء الشارة'),
            ),
          ],
        ),
      ),
    ),
  );
}
