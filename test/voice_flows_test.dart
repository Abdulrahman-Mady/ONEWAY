import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/features/voice/global_voice_button.dart';
import 'package:one_way_egypt/features/voice/spoken_text.dart';
import 'package:one_way_egypt/features/voice/voice_flow_backend.dart';
import 'package:one_way_egypt/features/voice/voice_flows.dart';

class _FakeBackend implements VoiceFlowBackend {
  _FakeBackend({this.location, this.failOnce = false});

  final ({double lat, double lng})? location;
  final String governorate = 'الجيزة';
  bool failOnce;
  final places = const [
    VoiceFlowPlace(id: 'p1', name: 'مول العرب', lat: 29.97, lng: 30.95),
    VoiceFlowPlace(id: 'p2', name: 'مستشفى السلام الدولي'),
    VoiceFlowPlace(id: 'p3', name: 'مستشفى السلام التخصصي'),
    VoiceFlowPlace(id: 'p4', name: 'كافيه النيل'),
  ];
  VoiceReportDraft? report;
  VoiceReviewDraft? review;
  VoiceSuggestionDraft? suggestion;
  VoiceProfileDraft? profile;

  void _maybeFail() {
    if (failOnce) {
      failOnce = false;
      throw Exception('offline');
    }
  }

  @override
  Future<List<VoiceFlowPlace>> findPlaces(String spokenName) async =>
      rankPlacesByName(spokenName, places);
  @override
  Future<({double lat, double lng})?> currentLocation() async => location;
  @override
  String get profileGovernorate => governorate;
  @override
  Future<void> submitReport(VoiceReportDraft draft) async {
    _maybeFail();
    report = draft;
  }

  @override
  Future<void> submitReview(VoiceReviewDraft draft) async {
    _maybeFail();
    review = draft;
  }

  @override
  Future<void> submitSuggestion(VoiceSuggestionDraft draft) async {
    _maybeFail();
    suggestion = draft;
  }

  @override
  Future<void> updateProfile(VoiceProfileDraft draft) async {
    _maybeFail();
    profile = draft;
  }
}

void main() {
  group('SpokenText', () {
    test('yes / no, first word decides', () {
      expect(SpokenText.yesNo('آه'), isTrue);
      expect(SpokenText.yesNo('ايوه ابعته'), isTrue);
      expect(SpokenText.yesNo('ايوه مش مشكلة'), isTrue);
      expect(SpokenText.yesNo('لأ'), isFalse);
      expect(SpokenText.yesNo('مش عارف'), isFalse);
      expect(SpokenText.yesNo('مول العرب'), isNull);
    });

    test('cancel words', () {
      expect(SpokenText.isCancel('الغي'), isTrue);
      expect(SpokenText.isCancel('خلاص مش عايز'), isTrue);
      expect(SpokenText.isCancel('عايز أبلغ'), isFalse);
    });

    test('ratings from numbers and words', () {
      expect(SpokenText.rating('خمسة'), 5);
      expect(SpokenText.rating('٤ نجوم'), 4);
      expect(SpokenText.rating('ممتاز'), 5);
      expect(SpokenText.rating('كويس'), 4);
      expect(SpokenText.rating('عادي'), 3);
      expect(SpokenText.rating('وحش'), 2);
      expect(SpokenText.rating('وحش جدا'), 1);
      expect(SpokenText.rating('مش عارف'), isNull);
    });

    test('spoken digits become a phone number', () {
      expect(SpokenText.digitsFromSpeech('صفر واحد صفر'), '010');
      expect(SpokenText.digitsFromSpeech('٠١٠١٢٣'), '010123');
      expect(appendDictation('', 'صفر واحد اتنين', numeric: true), '012');
      expect(appendDictation('01', 'تلاتة', numeric: true), '013');
    });

    test('dictation appends after existing text', () {
      expect(appendDictation('', 'المنحدر مقفول'), 'المنحدر مقفول');
      expect(appendDictation('المنحدر ', 'مقفول'), 'المنحدر مقفول');
      expect(appendDictation('abc', '   '), 'abc');
    });
  });

  group('starting a flow from what was said', () {
    test('detects each task', () {
      expect(VoiceFlow.detectStart('عايز أبلغ عن مشكلة'), VoiceFlowKind.report);
      expect(VoiceFlow.detectStart('عايز أقيم مكان'), VoiceFlowKind.review);
      expect(VoiceFlow.detectStart('عايز أقترح مكان جديد'), VoiceFlowKind.suggestion);
      expect(VoiceFlow.detectStart('عايز أكمل بياناتي'), VoiceFlowKind.profile);
      expect(VoiceFlow.detectStart('I want to report a problem'), VoiceFlowKind.report);
    });

    test('questions are not tasks', () {
      expect(VoiceFlow.detectStart('بلاغاتي فين'), isNull);
      expect(VoiceFlow.detectStart('تقييم المكان ده كام'), isNull);
      expect(VoiceFlow.detectStart('عايز مستشفى قريبة'), isNull);
    });
  });

  test('place names are matched loosely', () {
    final places = _FakeBackend().places;
    expect(rankPlacesByName('مول العرب', places).first.id, 'p1');
    expect(rankPlacesByName('في مول العرب', places).first.id, 'p1');
    expect(rankPlacesByName('مستشفي السلام', places).map((p) => p.id), containsAll(['p2', 'p3']));
    expect(rankPlacesByName('المطار', places), isEmpty);
  });

  group('report flow', () {
    test('full report by voice, with a photo', () async {
      final b = _FakeBackend();
      final f = VoiceFlow(VoiceFlowKind.report, b);
      var r = f.start(firstUtterance: 'عايز أبلغ');
      expect(r.text, contains('أنهي مكان'));
      r = await f.answer('مول العرب');
      expect(r.text, contains('مول العرب'));
      r = await f.answer('آه');
      expect(r.choices, contains('منحدر'));
      r = await f.answer('الاسانسير');
      expect(r.text, contains('حصل إيه'));
      r = await f.answer('الاسانسير واقف من أسبوع');
      expect(r.choices, ['آه', 'لأ']);
      r = await f.answer('آه');
      expect(r.needsPhoto, isTrue);
      r = f.photo(Uint8List.fromList([1, 2, 3]));
      expect(r.text, contains('صورة'));
      r = await f.answer('ابعت');
      expect(r.submitted, isTrue);
      expect(f.isActive, isFalse);
      expect(b.report!.place.id, 'p1');
      expect(b.report!.category, 'مصعد عاطل');
      expect(b.report!.description, 'الاسانسير واقف من أسبوع');
      expect(b.report!.photo, isNotNull);
    });

    test('a long first sentence picks the category; a long answer is the description', () async {
      final b = _FakeBackend();
      final f = VoiceFlow(VoiceFlowKind.report, b);
      f.start(
        place: b.places.first,
        firstUtterance: 'عايز أبلغ إن المنحدر مقفول',
      );
      var r = await f.answer('ايوه');
      expect(r.text, contains('منحدر'));
      r = await f.answer('فيه حواجز حديد قدام المنحدر');
      r = await f.answer('لأ');
      r = await f.answer('آه');
      expect(r.submitted, isTrue);
      expect(b.report!.category, 'عدم وجود منحدر');
      expect(b.report!.photo, isNull);
    });

    test('several matches are read out with numbers', () async {
      final f = VoiceFlow(VoiceFlowKind.report, _FakeBackend());
      f.start();
      var r = await f.answer('مستشفى السلام');
      expect(r.choices.length, 2);
      expect(r.text, contains('1'));
      r = await f.answer('التاني');
      expect(r.choices, contains('منحدر'));
    });

    test('unknown place asks again; cancel ends without sending', () async {
      final b = _FakeBackend();
      final f = VoiceFlow(VoiceFlowKind.report, b);
      f.start();
      var r = await f.answer('المطار');
      expect(r.text, contains('ملقتش'));
      expect(f.isActive, isTrue);
      r = await f.answer('الغي');
      expect(r.finished, isTrue);
      expect(b.report, isNull);
    });

    test('a failed send keeps the answers and can retry', () async {
      final b = _FakeBackend(failOnce: true);
      final f = VoiceFlow(VoiceFlowKind.report, b);
      f.start(place: b.places.first);
      await f.answer('آه');
      await f.answer('مدخل');
      await f.answer('الباب ضيق جدا على الكرسي');
      await f.answer('لا');
      var r = await f.answer('آه');
      expect(r.submitted, isFalse);
      expect(r.text, contains('النت'));
      r = await f.answer('آه');
      expect(r.submitted, isTrue);
      expect(b.report!.category, 'مدخل ضيق');
    });
  });

  test('review flow: stars by word, then a comment', () async {
    final b = _FakeBackend();
    final f = VoiceFlow(VoiceFlowKind.review, b);
    f.start();
    await f.answer('كافيه النيل');
    var r = await f.answer('آه');
    expect(r.choices, contains('5'));
    r = await f.answer('ممتاز');
    expect(r.text, contains('رأيك'));
    r = await f.answer('المكان واسع والحمام نضيف');
    r = await f.answer('تمام');
    expect(r.submitted, isTrue);
    expect(b.review!.rating, 5);
    expect(b.review!.place.id, 'p4');
  });

  group('suggestion flow', () {
    test('at the place: name, category guessed from the name, features', () async {
      final b = _FakeBackend(location: (lat: 30.0, lng: 31.2));
      final f = VoiceFlow(VoiceFlowKind.suggestion, b);
      f.start();
      var r = await f.answer('اسمه مطعم الحاتي');
      expect(r.text, contains('في المكان'));
      r = await f.answer('آه');
      expect(r.text, contains('منحدر'));
      await f.answer('آه');
      await f.answer('لأ');
      await f.answer('مش عارف');
      r = await f.answer('آه');
      expect(r.text, contains('الجيزة'));
      r = await f.answer('آه');
      expect(r.submitted, isTrue);
      final s = b.suggestion!;
      expect(s.name, 'مطعم الحاتي');
      expect(s.category, 'مطاعم وكافيهات');
      expect(s.governorate, 'الجيزة');
      expect(s.features, {
        'ramp': true,
        'suitableElevator': false,
        'accessibleRestroom': false,
        'wheelchairEntrance': true,
      });
      expect(s.lat, 30.0);
    });

    test('not at the place: hands over to the suggest page', () async {
      final b = _FakeBackend();
      final f = VoiceFlow(VoiceFlowKind.suggestion, b);
      f.start();
      await f.answer('صيدلية الشفاء');
      final r = await f.answer('لأ');
      expect(r.handoffRoute, 'SuggestPlace');
      expect(b.suggestion, isNull);
    });

    test('no location permission also hands over', () async {
      final f = VoiceFlow(VoiceFlowKind.suggestion, _FakeBackend());
      f.start();
      await f.answer('بنك مصر');
      final r = await f.answer('آه');
      expect(r.handoffRoute, 'SuggestPlace');
    });
  });

  test('profile flow', () async {
    final b = _FakeBackend();
    final f = VoiceFlow(VoiceFlowKind.profile, b);
    f.start();
    var r = await f.answer('اسمي سارة أحمد');
    expect(r.text, contains('محافظة'));
    r = await f.answer('اسكندرية');
    expect(r.text, contains('كرسي'));
    r = await f.answer('بستخدم كرسي متحرك');
    expect(r.text, contains('سارة أحمد'));
    r = await f.answer('آه');
    expect(r.submitted, isTrue);
    expect(b.profile!.name, 'سارة أحمد');
    expect(b.profile!.governorate, 'الإسكندرية');
    expect(b.profile!.mobilityType, 'كرسي متحرك');
  });

  test('English flow', () async {
    final b = _FakeBackend();
    final f = VoiceFlow(VoiceFlowKind.review, b, english: true);
    var r = f.start(place: b.places.first);
    expect(r.choices, ['Yes', 'No']);
    r = await f.answer('yes');
    r = await f.answer('4');
    r = await f.answer('nice and easy to enter');
    r = await f.answer('yes');
    expect(r.submitted, isTrue);
    expect(b.review!.rating, 4);
  });
}
