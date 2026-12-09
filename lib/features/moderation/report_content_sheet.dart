import 'package:material_ui/material_ui.dart';

import '/auth/firebase_auth/auth_util.dart';
import '/l10n/app_strings.dart';
import 'moderation_service.dart';

/// Localised label for a report reason.
String reportReasonLabel(BuildContext context, ReportReason reason) {
  switch (reason) {
    case ReportReason.spam:
      return S.t(context, 'محتوى مزعج أو إعلان (سبام)', 'Spam or advertising');
    case ReportReason.offensive:
      return S.t(context, 'كلام مسيء أو خطاب كراهية',
          'Offensive language or hate speech');
    case ReportReason.harassment:
      return S.t(context, 'تحرش أو تنمر أو تهديد',
          'Harassment, bullying or threats');
    case ReportReason.sexual:
      return S.t(context, 'محتوى جنسي أو غير لائق',
          'Sexual or inappropriate content');
    case ReportReason.violence:
      return S.t(
          context, 'عنف أو محتوى خطير', 'Violence or dangerous content');
    case ReportReason.falseInfo:
      return S.t(context, 'معلومات كاذبة أو مضللة',
          'False or misleading information');
    case ReportReason.personalInfo:
      return S.t(context, 'نشر بيانات شخصية لشخص آخر',
          "Shares someone's personal information");
    case ReportReason.other:
      return S.t(context, 'سبب آخر', 'Something else');
  }
}

String _sheetTitle(BuildContext context, ReportTargetType type) {
  switch (type) {
    case ReportTargetType.review:
      return S.t(context, 'الإبلاغ عن تقييم', 'Report review');
    case ReportTargetType.user:
      return S.t(context, 'الإبلاغ عن مستخدم', 'Report user');
    case ReportTargetType.place:
      return S.t(context, 'الإبلاغ عن محتوى المكان', 'Report place content');
    case ReportTargetType.aiResponse:
      return S.t(context, 'الإبلاغ عن رد المساعد الذكي', 'Report AI answer');
  }
}

typedef ReportSubmitter = Future<void> Function(
    ReportReason reason, String details);

/// Opens the report sheet. Returns true when a report was sent.
///
/// [reporterId] and [submit] exist for tests; the app uses the signed-in
/// user and [ModerationService].
Future<bool> showReportContentSheet(
  BuildContext context,
  ReportTarget target, {
  String? reporterId,
  ReportSubmitter? submit,
}) async {
  final uid = reporterId ?? currentUserUid;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (uid.isEmpty || (reporterId == null && currentUserIsAnonymous)) {
    messenger?.showSnackBar(SnackBar(
      content: Text(S.t(context, 'سجّل الدخول بحسابك أولاً لتتمكن من الإبلاغ.',
          'Please sign in to report content.')),
    ));
    return false;
  }

  final thanks = target.type == ReportTargetType.review
      ? S.t(context, 'شكراً لك، وصل بلاغك وسيراجعه فريق ONEWAY. تم إخفاء هذا التقييم عندك.',
          'Thanks, your report was sent to the ONEWAY team. This review is now hidden for you.')
      : S.t(context, 'شكراً لك، وصل بلاغك وسيراجعه فريق ONEWAY.',
          'Thanks, your report was sent to the ONEWAY team.');

  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => ReportContentSheet(
      target: target,
      submit: submit ??
          (reason, details) => ModerationService.instance.submitReport(
                reporterId: uid,
                target: target,
                reason: reason,
                details: details,
              ),
    ),
  );
  if (sent == true) {
    messenger?.showSnackBar(SnackBar(content: Text(thanks)));
  }
  return sent == true;
}

class ReportContentSheet extends StatefulWidget {
  const ReportContentSheet({
    super.key,
    required this.target,
    required this.submit,
  });

  final ReportTarget target;
  final ReportSubmitter submit;

  @override
  State<ReportContentSheet> createState() => _ReportContentSheetState();
}

class _ReportContentSheetState extends State<ReportContentSheet> {
  final TextEditingController _details = TextEditingController();
  ReportReason? _reason;
  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final reason = _reason;
    if (reason == null) {
      setState(() => _error =
          S.t(context, 'اختر سبب البلاغ أولاً.', 'Please choose a reason.'));
      return;
    }
    if (reason == ReportReason.other && _details.text.trim().isEmpty) {
      setState(() => _error = S.t(context, 'اكتب وصفاً مختصراً للمشكلة.',
          'Please briefly describe the problem.'));
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.submit(reason, _details.text);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = S.t(
            context,
            'تعذر إرسال البلاغ. تحقق من الاتصال وحاول مرة أخرى.',
            'Could not send the report. Check your connection and try again.');
      });
    }
  }

  String? _subtitle(BuildContext context) {
    final label = widget.target.label.trim();
    if (label.isEmpty) return null;
    switch (widget.target.type) {
      case ReportTargetType.review:
        return S.t(context, 'تقييم كتبه: $label', 'Review by: $label');
      case ReportTargetType.user:
        return S.t(context, 'المستخدم: $label', 'User: $label');
      case ReportTargetType.place:
        return S.t(context, 'المكان: $label', 'Place: $label');
      case ReportTargetType.aiResponse:
        return S.t(context, 'رد تم توليده بالذكاء الاصطناعي',
            'An answer generated by AI');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final subtitle = _subtitle(context);
    final quoted = widget.target.type == ReportTargetType.review
        ? widget.target.snapshot.trim()
        : '';

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(Icons.flag_outlined, color: scheme.error),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      _sheetTitle(context, widget.target.type),
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 4),
              Text(subtitle, style: theme.textTheme.bodyMedium),
            ],
            if (quoted.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '«$quoted»',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              S.t(context, 'ما سبب البلاغ؟', 'Why are you reporting this?'),
              style: theme.textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            RadioGroup<ReportReason>(
              groupValue: _reason,
              onChanged: (value) {
                if (_sending) return;
                setState(() {
                  _reason = value;
                  _error = null;
                });
              },
              child: Column(
                children: [
                  for (final reason in ReportReason.values)
                    RadioListTile<ReportReason>(
                      key: Key('report_reason_${reason.wire}'),
                      value: reason,
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(reportReasonLabel(context, reason)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('report_details_field'),
              controller: _details,
              enabled: !_sending,
              maxLines: 3,
              maxLength: ModerationService.maxDetailsLength,
              decoration: InputDecoration(
                labelText: _reason == ReportReason.other
                    ? S.t(context, 'وصف المشكلة', 'Describe the problem')
                    : S.t(context, 'تفاصيل إضافية (اختياري)',
                        'More details (optional)'),
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 4),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: TextStyle(
                      color: scheme.error, fontWeight: FontWeight.w600),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              S.t(
                context,
                'بلاغك سري، ولن يعرف صاحب المحتوى من أبلغ عنه. يراجع فريق ONEWAY البلاغات ويتخذ الإجراء المناسب، مثل حذف المحتوى أو إيقاف الحساب.',
                'Reports are confidential: the author will not know who reported them. The ONEWAY team reviews every report and takes action, such as removing the content or suspending the account.',
              ),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 14),
            FilledButton.icon(
              key: const Key('report_submit_btn'),
              onPressed: _sending ? null : _send,
              style: FilledButton.styleFrom(
                backgroundColor: scheme.error,
                foregroundColor: scheme.onError,
                minimumSize: const Size.fromHeight(48),
              ),
              icon: _sending
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: scheme.onError),
                    )
                  : const Icon(Icons.send_rounded),
              label: Text(_sending
                  ? S.t(context, 'جارٍ الإرسال...', 'Sending...')
                  : S.t(context, 'إرسال البلاغ', 'Send report')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Asks for confirmation, then blocks [userId]. Returns true when blocked.
Future<bool> confirmAndBlockUser(
  BuildContext context, {
  required String userId,
  String displayName = '',
  String? blockerId,
  Future<void> Function()? block,
}) async {
  final uid = blockerId ?? currentUserUid;
  if (uid.isEmpty || userId.isEmpty || uid == userId) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final name = displayName.trim().isEmpty
      ? S.t(context, 'هذا المستخدم', 'this user')
      : displayName.trim();
  final blockedMsg = S.t(context, 'تم حظر $name.', '$name has been blocked.');
  final failedMsg = S.t(context, 'تعذر الحظر. تحقق من الاتصال وحاول مرة أخرى.',
      'Could not block. Check your connection and try again.');

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return AlertDialog(
        icon: Icon(Icons.block_rounded, color: scheme.error),
        title: Text(S.t(ctx, 'حظر $name؟', 'Block $name?')),
        content: Text(S.t(
          ctx,
          'لن تظهر لك تقييماته ومساهماته بعد الآن، ولن يتم إخطاره بالحظر. يمكنك إلغاء الحظر في أي وقت من الإعدادات ← المستخدمون المحظورون.',
          "You won't see their reviews and contributions any more, and they won't be notified. You can unblock them any time in Settings → Blocked users.",
        )),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(S.t(ctx, 'إلغاء', 'Cancel')),
          ),
          FilledButton(
            key: const Key('confirm_block_btn'),
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(S.t(ctx, 'حظر', 'Block')),
          ),
        ],
      );
    },
  );
  if (confirmed != true) return false;

  try {
    await (block?.call() ??
        ModerationService.instance.blockUser(
          blockerId: uid,
          blockedId: userId,
          blockedName: displayName,
        ));
    messenger?.showSnackBar(SnackBar(content: Text(blockedMsg)));
    return true;
  } catch (_) {
    messenger?.showSnackBar(SnackBar(content: Text(failedMsg)));
    return false;
  }
}

enum _ReviewAction { reportReview, reportUser, blockUser }

/// Overflow menu shown on someone else's review: report the review, report
/// its author, or block the author.
class ReviewModerationMenu extends StatelessWidget {
  const ReviewModerationMenu({
    super.key,
    required this.reviewId,
    required this.authorId,
    required this.authorName,
    required this.placeId,
    required this.comment,
  });

  final String reviewId;
  final String authorId;
  final String authorName;
  final String placeId;
  final String comment;

  @override
  Widget build(BuildContext context) {
    final error = Theme.of(context).colorScheme.error;
    return PopupMenuButton<_ReviewAction>(
      tooltip: S.t(context, 'خيارات التقييم', 'Review options'),
      icon: const Icon(Icons.more_vert_rounded, size: 20),
      onSelected: (action) {
        switch (action) {
          case _ReviewAction.reportReview:
            showReportContentSheet(
              context,
              ReportTarget.review(
                reviewId: reviewId,
                authorId: authorId,
                placeId: placeId,
                comment: comment,
                authorName: authorName,
              ),
            );
          case _ReviewAction.reportUser:
            showReportContentSheet(
              context,
              ReportTarget.user(
                userId: authorId,
                displayName: authorName,
                placeId: placeId,
              ),
            );
          case _ReviewAction.blockUser:
            confirmAndBlockUser(
              context,
              userId: authorId,
              displayName: authorName,
            );
        }
      },
      itemBuilder: (ctx) => [
        PopupMenuItem(
          value: _ReviewAction.reportReview,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.flag_outlined, color: error),
            title: Text(S.t(ctx, 'الإبلاغ عن التقييم', 'Report review')),
          ),
        ),
        PopupMenuItem(
          value: _ReviewAction.reportUser,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.person_off_outlined),
            title: Text(S.t(ctx, 'الإبلاغ عن المستخدم', 'Report user')),
          ),
        ),
        PopupMenuItem(
          value: _ReviewAction.blockUser,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.block_rounded, color: error),
            title: Text(S.t(ctx, 'حظر المستخدم', 'Block user')),
          ),
        ),
      ],
    );
  }
}

/// Settings → Blocked users: list and unblock.
class BlockedUsersPage extends StatelessWidget {
  const BlockedUsersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = currentUserUid;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(S.t(context, 'المستخدمون المحظورون', 'Blocked users')),
      ),
      body: StreamBuilder(
        stream: ModerationService.instance.blockedUsers(uid),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  S.t(context, 'تعذر تحميل القائمة حالياً.',
                      'Could not load the list right now.'),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snapshot.data!;
          if (docs.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_user_outlined,
                        size: 48, color: theme.colorScheme.primary),
                    const SizedBox(height: 12),
                    Text(
                      S.t(
                        context,
                        'لم تحظر أي مستخدم. يمكنك حظر أي شخص من قائمة الخيارات بجوار تقييمه.',
                        "You haven't blocked anyone. You can block someone from the menu next to their review.",
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: docs.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, i) {
              final data = docs[i].data();
              final blockedId = (data['blocked_id'] as String?) ?? '';
              final name = (data['blocked_name'] as String?)?.trim() ?? '';
              return ListTile(
                leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                title: Text(name.isEmpty
                    ? S.t(context, 'مستخدم ONEWAY', 'ONEWAY user')
                    : name),
                trailing: OutlinedButton(
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    final done = S.t(context, 'تم إلغاء الحظر.', 'Unblocked.');
                    final failed = S.t(context, 'تعذر إلغاء الحظر.',
                        'Could not unblock.');
                    try {
                      await ModerationService.instance.unblockUser(
                        blockerId: uid,
                        blockedId: blockedId,
                      );
                      messenger.showSnackBar(SnackBar(content: Text(done)));
                    } catch (_) {
                      messenger.showSnackBar(SnackBar(content: Text(failed)));
                    }
                  },
                  child: Text(S.t(context, 'إلغاء الحظر', 'Unblock')),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
