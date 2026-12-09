import '/core/utils/arabic_normalizer.dart';

/// Helpers that turn spoken Egyptian Arabic (as speech recognition writes it)
/// into values: yes/no, numbers, a rating, one option out of a list.
class SpokenText {
  SpokenText._();

  static String norm(String input) => ArabicNormalizer.normalize(input);

  static const _digitWords = <String, String>{
    'صفر': '0', 'زيرو': '0',
    'واحد': '1', 'وحده': '1', 'واحده': '1',
    'اتنين': '2', 'اثنين': '2', 'اثنان': '2',
    'تلاته': '3', 'ثلاثه': '3', 'تلات': '3',
    'اربعه': '4', 'اربع': '4',
    'خمسه': '5', 'خمس': '5',
    'سته': '6', 'ست': '6',
    'سبعه': '7', 'سبع': '7',
    'تمانيه': '8', 'ثمانيه': '8', 'تمن': '8',
    'تسعه': '9', 'تسع': '9',
    'zero': '0', 'one': '1', 'two': '2', 'three': '3', 'four': '4',
    'five': '5', 'six': '6', 'seven': '7', 'eight': '8', 'nine': '9',
  };

  /// Arabic-Indic digits become 0-9; spoken digit words become digits.
  /// "صفر واحد صفر" -> "010". Words that are not digits are kept.
  static String digitsFromSpeech(String input) {
    var s = input;
    const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    for (var i = 0; i < 10; i++) {
      s = s.replaceAll(arabicIndic[i], '$i').replaceAll(persian[i], '$i');
    }
    final words = s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final out = StringBuffer();
    for (final w in words) {
      final d = _digitWords[norm(w)];
      if (d != null) {
        out.write(d);
      } else {
        if (out.isNotEmpty && !RegExp(r'\d$').hasMatch(out.toString())) {
          out.write(' ');
        } else if (out.isNotEmpty && !RegExp(r'^\d+$').hasMatch(w)) {
          out.write(' ');
        }
        out.write(w);
      }
    }
    return out.toString().trim();
  }

  static bool _hasAny(String normalized, List<String> words) {
    final tokens = normalized.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true));
    return words.any((w) => w.contains(' ')
        ? normalized.contains(w)
        : tokens.contains(w));
  }

  static const _cancelWords = [
    'الغاء', 'الغي', 'الغيه', 'بطل', 'خلاص مش عايز', 'مش عايز', 'مش عاوز',
    'سيبك', 'cancel', 'stop',
  ];

  static bool isCancel(String input) => _hasAny(norm(input), _cancelWords);

  static const _yesWords = [
    'اه', 'ايوه', 'ايوا', 'ايوة', 'نعم', 'اكيد', 'تمام', 'موافق', 'ماشي',
    'ابعت', 'ابعته', 'ارسل', 'اوك', 'اوكي', 'صح', 'بالظبط', 'طبعا',
    'yes', 'yeah', 'ok', 'okay', 'sure', 'send',
  ];
  static const _noWords = [
    'لا', 'لأ', 'لاء', 'مش', 'مفيش', 'بلاش', 'غلط', 'no', 'nope', 'not',
  ];

  /// true for yes, false for no, null when the answer is neither.
  /// "مش عارف" counts as no.
  static bool? yesNo(String input) {
    final yes = _yesWords.map(norm).toSet();
    final no = _noWords.map(norm).toSet();
    // The first yes/no word decides: "ايوه مش مشكلة" is yes, "لا مش عايز" is no.
    for (final t in norm(input).split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))) {
      if (no.contains(t)) return false;
      if (yes.contains(t)) return true;
    }
    return null;
  }

  static const _ordinals = <String, int>{
    'الاول': 1, 'اول': 1, 'التاني': 2, 'تاني': 2, 'الثاني': 2,
    'التالت': 3, 'تالت': 3, 'الثالث': 3, 'الرابع': 4, 'رابع': 4,
    'الخامس': 5, 'خامس': 5, 'first': 1, 'second': 2, 'third': 3,
  };

  /// A number 1..[max] said as a digit, a digit word or an ordinal.
  static int? smallNumber(String input, {int max = 9}) {
    final d = RegExp(r'\d+').firstMatch(digitsFromSpeech(input));
    if (d != null) {
      final v = int.tryParse(d.group(0)!);
      if (v != null && v >= 1 && v <= max) return v;
    }
    final n = norm(input);
    for (final e in _ordinals.entries) {
      if (_hasAny(n, [norm(e.key)]) && e.value <= max) return e.value;
    }
    return null;
  }

  /// Stars 1..5 from "خمسة" / "5 نجوم" / "ممتاز" / "وحش".
  static int? rating(String input) {
    final n = norm(input);
    final number = smallNumber(input, max: 5);
    if (number != null) return number;
    if (_hasAny(n, ['وحش جدا', 'سيء جدا', 'زفت', 'مايتطاقش', 'terrible'].map(norm).toList())) {
      return 1;
    }
    if (_hasAny(n, ['ممتاز', 'روعه', 'تحفه', 'جميل جدا', 'حلو جدا', 'excellent', 'perfect'].map(norm).toList())) {
      return 5;
    }
    if (_hasAny(n, ['وحش', 'سيء', 'مش كويس', 'bad', 'poor'].map(norm).toList())) {
      return 2;
    }
    if (_hasAny(n, ['متوسط', 'عادي', 'نص نص', 'okay', 'average'].map(norm).toList())) {
      return 3;
    }
    if (_hasAny(n, ['كويس', 'حلو', 'جميل', 'good', 'nice'].map(norm).toList())) {
      return 4;
    }
    return null;
  }

  /// Picks one of [options] by its number ("2", "التاني") or by any of its
  /// [keywords] (or its own words). Returns the index or null.
  static int? pickOption(
    String input,
    List<String> options, {
    Map<int, List<String>> keywords = const {},
  }) {
    final byNumber = smallNumber(input, max: options.length);
    final n = norm(input);
    for (var i = 0; i < options.length; i++) {
      final words = <String>[
        ...?keywords[i],
        ...norm(options[i]).split(' ').where((w) => w.length >= 4),
      ];
      if (words.any((w) => n.contains(norm(w)))) return i;
    }
    return byNumber == null ? null : byNumber - 1;
  }
}
