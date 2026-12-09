import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/moderation/moderation_service.dart';

/// Google Play's AI-Generated Content policy: users can report AI answers.
/// The document must match firestore.rules (contentReports, 'aiResponse').
void main() {
  test('an AI answer report carries the answer text and no author', () {
    final data = ModerationService.buildReportData(
      reporterId: 'u1',
      target: ReportTarget.aiResponse(messageId: 'm_12', text: 'رد غير لائق'),
      reason: ReportReason.values.first,
      createdAt: 'now',
    );
    expect(data['target_type'], 'aiResponse');
    expect(data['target_id'], 'm_12');
    expect(data['target_owner_id'], '');
    expect(data['content_snapshot'], 'رد غير لائق');
    expect(data['status'], 'open');
    expect(data.containsKey('place_id'), isFalse);
  });
}
