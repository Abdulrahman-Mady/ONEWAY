import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/discovery/place_categories.dart';

String? _id(String raw) => PlaceCategoryCatalog.resolve(raw)?.id;

void main() {
  group('physiotherapy category', () {
    test('is offered right after hospitals', () {
      final ids = PlaceCategoryCatalog.presets.map((s) => s.id).toList();
      expect(ids.indexOf('physio'), ids.indexOf('medical') + 1);
    });

    test('physio places resolve to physiotherapy, not hospitals', () {
      expect(_id('مراكز العلاج الطبيعي'), 'physio');
      expect(_id('علاج طبيعي'), 'physio');
      expect(_id('مركز تأهيل حركي'), 'physio');
      expect(_id('Physiotherapy clinic'), 'physio');
    });

    test('medical queries still resolve to hospitals', () {
      expect(_id('طبي ومستشفيات'), 'medical');
      expect(_id('مستشف'), 'medical');
      expect(_id('علاج'), 'medical');
      expect(_id('عيادة'), 'medical');
    });

    test('"natural" alone is not physiotherapy', () {
      expect(_id('محمية طبيعية'), isNot('physio'));
    });
  });
}
