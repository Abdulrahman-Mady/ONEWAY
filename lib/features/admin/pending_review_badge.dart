import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '/backend/backend.dart';

/// Live counts of items waiting for an admin's review, shown as red badges on
/// the admin dashboard so new work is visible without opening every list.
class PendingReviewCounts {
  PendingReviewCounts._();

  /// Statuses the community-suggestions list treats as still pending.
  static const pendingSubmissionStatuses = ['new', 'pending', 'underReview'];

  /// Community place suggestions not yet approved or rejected.
  static Stream<int> placeSubmissions() => FirebaseFirestore.instance
      .collection('placeSubmissions')
      .where('status', whereIn: pendingSubmissionStatuses)
      .limit(100)
      .snapshots()
      .map((s) => s.docs.length);

  /// Place-owner applications awaiting approval, or with edits to review.
  /// Same rule as the dashboard's "طلبات أصحاب الأماكن" card.
  static Stream<int> ownerRequests() =>
      BusinessesRecord.collection.limit(100).snapshots().map(
            (s) => s.docs.where((d) {
              final map = d.data() as Map<String, dynamic>?;
              final status = map?['status'] as String? ?? 'pending';
              return status == 'pending' || map?['has_pending_edits'] == true;
            }).length,
          );

  /// New field audit requests from place owners.
  static Stream<int> fieldAssessments() => FirebaseFirestore.instance
      .collection('field_assessment_requests')
      .where('status', isEqualTo: 'pending')
      .limit(100)
      .snapshots()
      .map((s) => s.docs.length);

  /// Owner applications and field audits (both live under "أصحاب الأماكن").
  static Stream<int> ownersTab() => sumOf([ownerRequests(), fieldAssessments()]);

  /// Everything the Places tab handles.
  static Stream<int> placesTab() =>
      sumOf([placeSubmissions(), ownerRequests(), fieldAssessments()]);

  /// Latest total of several counts; a stream that fails counts as zero.
  static Stream<int> sumOf(List<Stream<int>> streams) {
    final values = List<int>.filled(streams.length, 0);
    final subs = <StreamSubscription<int>>[];
    late final StreamController<int> controller;
    controller = StreamController<int>(
      onListen: () {
        for (var i = 0; i < streams.length; i++) {
          subs.add(streams[i].listen(
            (v) {
              values[i] = v;
              controller.add(values.fold(0, (a, b) => a + b));
            },
            onError: (Object _) {
              values[i] = 0;
              controller.add(values.fold(0, (a, b) => a + b));
            },
          ));
        }
      },
      onCancel: () async {
        for (final s in subs) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }
}

/// Red count badge over [child]; shows nothing extra when [count] is zero.
class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;
    return Badge(
      backgroundColor: const Color(0xFFEF4444),
      textColor: Colors.white,
      label: Text(
        count > 99 ? '99+' : '$count',
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
      ),
      child: child,
    );
  }
}

/// [CountBadge] driven by a live count. Errors (offline, not an admin) show
/// no badge.
class PendingCountBadge extends StatefulWidget {
  const PendingCountBadge({
    super.key,
    required this.stream,
    required this.child,
  });

  final Stream<int> Function() stream;
  final Widget child;

  @override
  State<PendingCountBadge> createState() => _PendingCountBadgeState();
}

class _PendingCountBadgeState extends State<PendingCountBadge> {
  // Created once so rebuilds of the parent never resubscribe.
  late final Stream<int> _stream = widget.stream();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: _stream,
      builder: (context, snapshot) => CountBadge(
        count: snapshot.hasError ? 0 : (snapshot.data ?? 0),
        child: widget.child,
      ),
    );
  }
}

/// "Places" tab icon: total of suggestions, owner requests and field audits.
class PlacesTabIcon extends StatelessWidget {
  const PlacesTabIcon({super.key});

  @override
  Widget build(BuildContext context) {
    return const PendingCountBadge(
      stream: PendingReviewCounts.placesTab,
      child: Icon(Icons.place_outlined, size: 20),
    );
  }
}
