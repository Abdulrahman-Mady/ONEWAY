import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:material_ui/material_ui.dart';

import '/auth/firebase_auth/auth_util.dart';
import 'moderation_service.dart';
import 'report_content_sheet.dart' show reportReasonLabel;

/// Admin dashboard tab: reports about reviews, users and place content.
///
/// Moderators can hide a review, suspend its author from posting (the
/// `suspended` flag is enforced by `firestore.rules` on review writes), or
/// dismiss the report. Every action closes the report(s) with an audit trail
/// (`resolved_by`, `resolved_at`, `admin_action`).
class ContentModerationTab extends StatefulWidget {
  const ContentModerationTab({super.key});

  @override
  State<ContentModerationTab> createState() => _ContentModerationTabState();
}

class _ContentModerationTabState extends State<ContentModerationTab> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _stream =
      ModerationService.instance.reports
          .orderBy('created_at', descending: true)
          .limit(200)
          .snapshots();

  String _filter = 'open';
  final Set<String> _busy = <String>{};

  static const _filters = <String, String>{
    'open': 'بانتظار المراجعة',
    'actioned': 'تم اتخاذ إجراء',
    'dismissed': 'مرفوضة',
    'all': 'الكل',
  };

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(String reportId, Future<void> Function() action,
      String doneMessage) async {
    setState(() => _busy.add(reportId));
    try {
      await action();
      _toast(doneMessage);
    } on FirebaseException catch (e) {
      _toast(e.code == 'permission-denied'
          ? 'ليست لديك صلاحية لهذا الإجراء.'
          : 'تعذر تنفيذ الإجراء: ${e.message ?? e.code}');
    } catch (e) {
      _toast('تعذر تنفيذ الإجراء: $e');
    } finally {
      if (mounted) setState(() => _busy.remove(reportId));
    }
  }

  Map<String, dynamic> _resolution(String status, String action) => {
        'status': status,
        'admin_action': action,
        'resolved_by': currentUserUid,
        'resolved_at': FieldValue.serverTimestamp(),
      };

  /// Closes every open report about the same target.
  Future<void> _resolveAllFor(
      String type, String targetId, String status, String action) async {
    final snap = await ModerationService.instance.reports
        .where('target_id', isEqualTo: targetId)
        .get();
    final batch = FirebaseFirestore.instance.batch();
    var count = 0;
    for (final doc in snap.docs) {
      final d = doc.data();
      if (d['target_type'] == type && d['status'] == 'open') {
        batch.update(doc.reference, _resolution(status, action));
        count++;
      }
    }
    if (count > 0) await batch.commit();
  }

  Future<void> _hideReview(String reportId, Map<String, dynamic> data) =>
      _run(reportId, () async {
        final reviewId = data['target_id'] as String;
        await FirebaseFirestore.instance
            .collection('reviews')
            .doc(reviewId)
            .update({
          'status': 'hidden',
          'updated_at': FieldValue.serverTimestamp(),
        });
        await _resolveAllFor('review', reviewId, 'actioned', 'review_hidden');
      }, 'تم إخفاء التقييم عن جميع المستخدمين.');

  Future<void> _suspendOwner(String reportId, Map<String, dynamic> data) async {
    final ownerId = (data['target_owner_id'] as String?) ?? '';
    if (ownerId.isEmpty) return;
    final reason = ReportReason.fromWire(data['reason'] as String?);
    final reasonText =
        reason == null ? 'مخالفة' : reportReasonLabel(context, reason);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إيقاف صاحب المحتوى عن النشر؟'),
        content: Text(
          'لن يتمكن هذا الحساب من نشر أو تعديل التقييمات حتى ترفع الإيقاف من بيانات المستخدم.\nالسبب: $reasonText',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('إيقاف'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _run(reportId, () async {
      await FirebaseFirestore.instance.collection('users').doc(ownerId).update({
        'suspended': true,
        'suspension_reason': 'بلاغ محتوى: $reasonText',
        'updated_time': FieldValue.serverTimestamp(),
      });
      final reportRef = ModerationService.instance.reports.doc(reportId);
      await reportRef.update(_resolution('actioned', 'user_suspended'));
    }, 'تم إيقاف الحساب عن النشر.');
  }

  Future<void> _markHandled(String reportId) => _run(
        reportId,
        () => ModerationService.instance.reports
            .doc(reportId)
            .update(_resolution('actioned', 'handled_manually')),
        'تم تسجيل البلاغ كمُعالَج.',
      );

  Future<void> _dismiss(String reportId) => _run(
        reportId,
        () => ModerationService.instance.reports
            .doc(reportId)
            .update(_resolution('dismissed', 'no_violation')),
        'تم رفض البلاغ.',
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        SizedBox(
          height: 56,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            children: [
              for (final entry in _filters.entries)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(entry.value),
                    selected: _filter == entry.key,
                    onSelected: (_) => setState(() => _filter = entry.key),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _stream,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('تعذر تحميل البلاغات. تأكد من صلاحيات الحساب والاتصال.',
                        textAlign: TextAlign.center),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final docs = snapshot.data!.docs
                  .where((d) =>
                      _filter == 'all' || (d.data()['status'] ?? 'open') == _filter)
                  .toList();
              if (docs.isEmpty) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.verified_outlined,
                            size: 48, color: theme.colorScheme.primary),
                        const SizedBox(height: 12),
                        Text(
                          _filter == 'open'
                              ? 'لا توجد بلاغات محتوى بانتظار المراجعة.'
                              : 'لا توجد بلاغات في هذا القسم.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              }
              return ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                itemCount: docs.length,
                itemBuilder: (context, i) => _ReportCard(
                  id: docs[i].id,
                  data: docs[i].data(),
                  busy: _busy.contains(docs[i].id),
                  onHideReview: _hideReview,
                  onSuspendOwner: _suspendOwner,
                  onMarkHandled: _markHandled,
                  onDismiss: _dismiss,
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.id,
    required this.data,
    required this.busy,
    required this.onHideReview,
    required this.onSuspendOwner,
    required this.onMarkHandled,
    required this.onDismiss,
  });

  final String id;
  final Map<String, dynamic> data;
  final bool busy;
  final Future<void> Function(String, Map<String, dynamic>) onHideReview;
  final Future<void> Function(String, Map<String, dynamic>) onSuspendOwner;
  final Future<void> Function(String) onMarkHandled;
  final Future<void> Function(String) onDismiss;

  static String _short(String? uid) {
    final v = uid ?? '';
    return v.length <= 8 ? v : '${v.substring(0, 8)}…';
  }

  static String _date(Object? ts) {
    if (ts is! Timestamp) return '';
    final d = ts.toDate().toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.day}/${d.month}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }

  static const _actionLabels = <String, String>{
    'review_hidden': 'تم إخفاء التقييم',
    'user_suspended': 'تم إيقاف الحساب عن النشر',
    'handled_manually': 'تمت المعالجة يدوياً',
    'no_violation': 'لا توجد مخالفة',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final type = (data['target_type'] as String?) ?? '';
    final status = (data['status'] as String?) ?? 'open';
    final reason = ReportReason.fromWire(data['reason'] as String?);
    final details = ((data['details'] as String?) ?? '').trim();
    final snapshot = ((data['content_snapshot'] as String?) ?? '').trim();
    final isOpen = status == 'open';

    final (IconData icon, String typeLabel) = switch (type) {
      'review' => (Icons.rate_review_outlined, 'تقييم'),
      'user' => (Icons.person_outline, 'مستخدم'),
      'place' => (Icons.place_outlined, 'محتوى مكان'),
      'aiResponse' => (Icons.smart_toy_outlined, 'رد المساعد الذكي'),
      _ => (Icons.help_outline, type),
    };

    final statusColor = switch (status) {
      'open' => scheme.error,
      'actioned' => Colors.green.shade700,
      _ => scheme.outline,
    };
    final statusLabel = switch (status) {
      'open' => 'مفتوح',
      'actioned' => 'تم الإجراء',
      'dismissed' => 'مرفوض',
      _ => status,
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 20, color: scheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'بلاغ عن $typeLabel',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                        color: statusColor,
                        fontWeight: FontWeight.w700,
                        fontSize: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              reason == null
                  ? 'سبب غير معروف'
                  : reportReasonLabel(context, reason),
              style: TextStyle(
                  color: scheme.error, fontWeight: FontWeight.w700),
            ),
            if (snapshot.isNotEmpty) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('«$snapshot»'),
              ),
            ],
            if (details.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('تفاصيل المُبلِّغ: $details'),
            ],
            const SizedBox(height: 8),
            Text(
              'المُبلِّغ: ${_short(data['reporter_id'] as String?)}'
              '${(data['target_owner_id'] as String? ?? '').isNotEmpty ? ' • صاحب المحتوى: ${_short(data['target_owner_id'] as String?)}' : ''}'
              '${(data['place_id'] as String? ?? '').isNotEmpty ? ' • المكان: ${_short(data['place_id'] as String?)}' : ''}'
              ' • ${_date(data['created_at'])}',
              style: theme.textTheme.bodySmall,
            ),
            if (!isOpen) ...[
              const SizedBox(height: 6),
              Text(
                '${_actionLabels[data['admin_action']] ?? 'تمت المراجعة'} • ${_date(data['resolved_at'])}',
                style: theme.textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
            if (isOpen) ...[
              const SizedBox(height: 10),
              if (type == 'place')
                Text(
                  'راجع صور وبيانات المكان من تبويب "الأماكن"، ثم سجّل البلاغ كمُعالَج.',
                  style: theme.textTheme.bodySmall,
                ),
              if (type == 'aiResponse')
                Text(
                  'رد من المساعد الذكي أبلغ عنه مستخدم. راجع النص أعلاه، وعدّل تعليمات المساعد لو لزم، ثم سجّل البلاغ كمُعالَج.',
                  style: theme.textTheme.bodySmall,
                ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (type == 'review')
                    FilledButton.icon(
                      onPressed: busy ? null : () => onHideReview(id, data),
                      icon: const Icon(Icons.visibility_off_outlined, size: 18),
                      label: const Text('إخفاء التقييم'),
                    ),
                  if (type == 'review' || type == 'user')
                    OutlinedButton.icon(
                      onPressed: busy ? null : () => onSuspendOwner(id, data),
                      icon: Icon(Icons.gpp_bad_outlined,
                          size: 18, color: scheme.error),
                      label: Text('إيقاف الكاتب عن النشر',
                          style: TextStyle(color: scheme.error)),
                    ),
                  if (type == 'place' || type == 'aiResponse')
                    FilledButton.icon(
                      onPressed: busy ? null : () => onMarkHandled(id),
                      icon: const Icon(Icons.task_alt_rounded, size: 18),
                      label: const Text('تمت المعالجة'),
                    ),
                  TextButton(
                    onPressed: busy ? null : () => onDismiss(id),
                    child: const Text('رفض البلاغ'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Tab icon with a badge counting open content reports.
class ContentReportsTabIcon extends StatefulWidget {
  const ContentReportsTabIcon({super.key});

  @override
  State<ContentReportsTabIcon> createState() => _ContentReportsTabIconState();
}

class _ContentReportsTabIconState extends State<ContentReportsTabIcon> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _open =
      ModerationService.instance.reports
          .where('status', isEqualTo: 'open')
          .limit(100)
          .snapshots();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: _open,
      builder: (context, snapshot) {
        final count = snapshot.data?.docs.length ?? 0;
        const icon = Icon(Icons.flag_outlined, size: 20);
        if (count <= 0) return icon;
        return Badge(
          backgroundColor: const Color(0xFFEF4444),
          textColor: Colors.white,
          label: Text(
            count > 99 ? '99+' : '$count',
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
          ),
          child: icon,
        );
      },
    );
  }
}
