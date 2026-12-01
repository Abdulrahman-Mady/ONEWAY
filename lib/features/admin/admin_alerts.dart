import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/features/admin/pending_review_badge.dart';

/// Admin alerts written by the app to `admin_notifications` (new community
/// suggestion, new owner application, ownership claim, owner edits, field
/// audit request), shown as an inbox behind a bell in the admin dashboard.
class AdminAlerts {
  AdminAlerts._();

  static CollectionReference<Map<String, dynamic>> get _col =>
      FirebaseFirestore.instance.collection('admin_notifications');

  static Stream<int> unreadCount() => _col
      .where('is_read', isEqualTo: false)
      .limit(99)
      .snapshots()
      .map((s) => s.docs.length);

  static Stream<QuerySnapshot<Map<String, dynamic>>> latest() =>
      _col.orderBy('created_at', descending: true).limit(50).snapshots();

  static Future<void> markRead(DocumentReference<Map<String, dynamic>> ref) =>
      ref.update({'is_read': true});

  static Future<void> markAllRead() async {
    final unread = await _col.where('is_read', isEqualTo: false).limit(200).get();
    if (unread.docs.isEmpty) return;
    final batch = FirebaseFirestore.instance.batch();
    for (final d in unread.docs) {
      batch.update(d.reference, {'is_read': true});
    }
    await batch.commit();
  }

  /// Segment of the Places tab that handles this alert type:
  /// 2 = community suggestions, 1 = place owners (and field audits).
  static int placesSegmentFor(String type) =>
      type == 'new_place_submission' ? 2 : 1;

  static IconData iconFor(String type) => switch (type) {
        'new_place_submission' => Icons.add_location_alt_rounded,
        'new_business_application' => Icons.storefront_rounded,
        'place_ownership_claim' => Icons.key_rounded,
        'business_place_updated' => Icons.edit_note_rounded,
        'field_assessment_request' => Icons.engineering_rounded,
        _ => Icons.notifications_rounded,
      };
}

/// "2 min ago"-style Arabic time label.
String adminTimeAgo(DateTime? time, {DateTime? now}) {
  if (time == null) return 'الآن';
  final diff = (now ?? DateTime.now()).difference(time);
  if (diff.inMinutes < 1) return 'الآن';
  if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
  if (diff.inDays < 30) return 'منذ ${diff.inDays} يوم';
  return '${time.year}/${time.month}/${time.day}';
}

/// Bell with the unread count; opens the alerts inbox.
class AdminAlertsBell extends StatelessWidget {
  const AdminAlertsBell({super.key, required this.onOpenAlert});

  /// Called with the alert type after the admin taps an alert.
  final void Function(String type) onOpenAlert;

  @override
  Widget build(BuildContext context) {
    return PendingCountBadge(
      stream: AdminAlerts.unreadCount,
      child: IconButton(
        key: const Key('admin_alerts_bell'),
        tooltip: 'التنبيهات',
        icon: const Icon(Icons.notifications_rounded, color: Colors.white),
        onPressed: () => showAdminAlertsSheet(context, onOpenAlert),
      ),
    );
  }
}

Future<void> showAdminAlertsSheet(
  BuildContext context,
  void Function(String type) onOpenAlert,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => Directionality(
      textDirection: TextDirection.rtl,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        maxChildSize: 0.95,
        builder: (context, scrollController) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'التنبيهات',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await AdminAlerts.markAllRead();
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('تعذر تحديث التنبيهات: $e')),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.done_all_rounded, size: 18),
                    label: const Text('تحديد الكل كمقروء'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: AdminAlerts.latest(),
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text('تعذر تحميل التنبيهات: ${snapshot.error}',
                            textAlign: TextAlign.center),
                      ),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final docs = snapshot.data!.docs;
                  if (docs.isEmpty) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'لا توجد تنبيهات بعد. ستظهر هنا الاقتراحات وطلبات أصحاب الأماكن والفحص الميداني الجديدة.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    controller: scrollController,
                    itemCount: docs.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final doc = docs[i];
                      final data = doc.data();
                      final type = (data['type'] as String?) ?? '';
                      final unread = data['is_read'] != true;
                      final created = (data['created_at'] as Timestamp?)?.toDate();
                      return ListTile(
                        tileColor: unread
                            ? Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.06)
                            : null,
                        leading: CircleAvatar(
                          child: Icon(AdminAlerts.iconFor(type), size: 20),
                        ),
                        title: Text(
                          (data['title'] as String?) ?? 'تنبيه',
                          style: TextStyle(
                            fontWeight:
                                unread ? FontWeight.w800 : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          '${(data['body'] as String?) ?? ''}\n${adminTimeAgo(created)}',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        isThreeLine: true,
                        trailing: unread
                            ? const Icon(Icons.circle,
                                size: 10, color: Color(0xFFEF4444))
                            : null,
                        onTap: () async {
                          if (unread) {
                            try {
                              await AdminAlerts.markRead(doc.reference);
                            } catch (_) {}
                          }
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                          onOpenAlert(type);
                        },
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Field audit requests that still need action, shown above the place-owner
/// requests. Hidden when there are none.
class FieldAssessmentRequestsSection extends StatelessWidget {
  const FieldAssessmentRequestsSection({super.key});

  static const openStatuses = ['pending', 'scheduled', 'in_progress'];

  static String statusLabel(String status) => switch (status) {
        'pending' => 'جديد',
        'scheduled' => 'تم تحديد موعد',
        'in_progress' => 'جارٍ الفحص',
        'completed' => 'تم الفحص',
        'rejected' => 'مرفوض',
        _ => status,
      };

  Future<void> _setStatus(
    BuildContext context,
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
    String status,
  ) async {
    final data = doc.data();
    final ownerId = (data['owner_id'] as String?) ?? '';
    final name = (data['business_name'] as String?) ?? 'مكانك';
    final messenger = ScaffoldMessenger.of(context);
    try {
      await doc.reference.update({
        'status': status,
        'reviewed_by': currentUserEmail,
        'updated_at': FieldValue.serverTimestamp(),
      });
      if (ownerId.isNotEmpty) {
        final (title, body) = switch (status) {
          'scheduled' => (
              'تم تحديد موعد الفحص الميداني',
              'سيتواصل معك فريق ONEWAY لتأكيد موعد زيارة «$name».'
            ),
          'completed' => (
              'تم الفحص الميداني لمكانك',
              'شكراً لتعاونك. تم فحص «$name» ميدانياً وستظهر نتيجة التوثيق على صفحة المكان.'
            ),
          _ => (
              'بخصوص طلب الفحص الميداني',
              'تعذر تنفيذ طلب الفحص الميداني لـ«$name» حالياً. تواصل مع فريق ONEWAY للتفاصيل.'
            ),
        };
        await FirebaseFirestore.instance.collection('notifications').add({
          'userId': ownerId,
          'title': title,
          'body': body,
          'type': 'business_assessment',
          'is_read': false,
          'created_at': FieldValue.serverTimestamp(),
        });
      }
      messenger.showSnackBar(SnackBar(
        content: Text(status == 'completed'
            ? 'تم. لا تنسَ كتابة «إثبات الفحص الميداني» في بيانات المكان لتظهر شارة التحقق.'
            : 'تم تحديث الطلب وإبلاغ صاحب المكان.'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('تعذر تحديث الطلب: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: FirebaseFirestore.instance
          .collection('field_assessment_requests')
          .where('status', whereIn: openStatuses)
          .limit(50)
          .snapshots(),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? const [];
        if (snapshot.hasError || docs.isEmpty) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          clipBehavior: Clip.antiAlias,
          child: ExpansionTile(
            key: const Key('field_audit_requests'),
            leading: CountBadge(
              count: docs.where((d) => d.data()['status'] == 'pending').length,
              child: const Icon(Icons.engineering_rounded),
            ),
            title: const Text(
              'طلبات الفحص الميداني',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text('${docs.length} طلب بانتظار المتابعة'),
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: docs.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final doc = docs[i];
                    final data = doc.data();
                    final status = (data['status'] as String?) ?? 'pending';
                    final readiness = data['readiness_percent'];
                    final created = (data['created_at'] as Timestamp?)?.toDate();
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (data['business_name'] as String?)?.trim().isNotEmpty ==
                                    true
                                ? data['business_name'] as String
                                : 'مكان بدون اسم',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            [
                              statusLabel(status),
                              if (readiness is num) 'جاهزية ${readiness.round()}%',
                              adminTimeAgo(created),
                            ].join(' • '),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: [
                              if (status == 'pending')
                                OutlinedButton(
                                  onPressed: () =>
                                      _setStatus(context, doc, 'scheduled'),
                                  child: const Text('تم تحديد موعد'),
                                ),
                              FilledButton.tonal(
                                onPressed: () =>
                                    _setStatus(context, doc, 'completed'),
                                child: const Text('تم الفحص'),
                              ),
                              TextButton(
                                onPressed: () =>
                                    _setStatus(context, doc, 'rejected'),
                                child: const Text('رفض'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
