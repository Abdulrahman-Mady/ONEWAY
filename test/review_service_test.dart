import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/discovery/review_service.dart';

void main() {
  test('one review id per person per place', () {
    expect(ReviewService.reviewId('place1', 'uid9'), 'place1_uid9');
  });

  test('public names never fall back to the email', () {
    expect(ReviewService.publicName('  سارة  '), 'سارة');
    expect(ReviewService.publicName(''), 'مستخدم ONEWAY');
    expect(ReviewService.publicName('   '), 'مستخدم ONEWAY');
  });
}
