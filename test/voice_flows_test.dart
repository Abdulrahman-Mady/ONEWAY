import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/voice/global_voice_button.dart';
import 'package:one_way_egypt/features/voice/spoken_text.dart';

void main() {
  group('Floating voice button & spoken dictation helpers', () {
    test('spoken digits become phone/numeric text', () {
      expect(SpokenText.digitsFromSpeech('صفر واحد صفر'), '010');
      expect(SpokenText.digitsFromSpeech('٠١٠١٢٣'), '010123');
      expect(appendDictation('', 'صفر واحد اتنين', numeric: true), '012');
      expect(appendDictation('01', 'تلاتة', numeric: true), '013');
    });

    test('dictation appends cleanly after existing text', () {
      expect(appendDictation('', 'المنحدر مقفول'), 'المنحدر مقفول');
      expect(appendDictation('المنحدر ', 'مقفول'), 'المنحدر مقفول');
      expect(appendDictation('abc', '   '), 'abc');
    });

    test('yes / no and cancel helpers', () {
      expect(SpokenText.yesNo('آه'), isTrue);
      expect(SpokenText.yesNo('ايوه ابعته'), isTrue);
      expect(SpokenText.yesNo('لأ'), isFalse);
      expect(SpokenText.isCancel('الغي'), isTrue);
    });
  });
}
