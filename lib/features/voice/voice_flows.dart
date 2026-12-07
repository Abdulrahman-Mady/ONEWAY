import 'dart:typed_data';

import '/core/constants/profile_options.dart';
import 'spoken_text.dart';

/// Guided voice conversations that finish a task for people who cannot read,
/// write or use the screen: report a barrier, rate a place, suggest a new
/// place, fill in the profile. Each answer can be spoken or tapped.
enum VoiceFlowKind { report, review, suggestion, profile }

class VoiceFlowPlace {
  const VoiceFlowPlace({
    required this.id,
    required this.name,
    this.businessId = '',
    this.lat,
    this.lng,
  });
  final String id;
  final String name;
  final String businessId;
  final double? lat;
  final double? lng;
}

class VoiceReportDraft {
  VoiceReportDraft({required this.place, required this.category, required this.description, this.photo});
  final VoiceFlowPlace place;
  final String category;
  final String description;
  final Uint8List? photo;
}

class VoiceReviewDraft {
  VoiceReviewDraft({required this.place, required this.rating, required this.comment});
  final VoiceFlowPlace place;
  final int rating;
  final String comment;
}

class VoiceSuggestionDraft {
  VoiceSuggestionDraft({
    required this.name,
    required this.category,
    required this.governorate,
    required this.lat,
    required this.lng,
    required this.features,
    this.photo,
  });
  final String name;
  final String category;
  final String governorate;
  final double lat;
  final double lng;
  final Map<String, bool> features;
  final Uint8List? photo;
}

class VoiceProfileDraft {
  VoiceProfileDraft({required this.name, required this.governorate, required this.mobilityType});
  final String name;
  final String governorate;
  final String mobilityType;
}

/// What the flow needs from the app; the Firebase version lives in
/// voice_flow_backend.dart, tests use a fake.
abstract class VoiceFlowBackend {
  Future<List<VoiceFlowPlace>> findPlaces(String spokenName);
  Future<({double lat, double lng})?> currentLocation();
  String get profileGovernorate;
  Future<void> submitReport(VoiceReportDraft draft);
  Future<void> submitReview(VoiceReviewDraft draft);
  Future<void> submitSuggestion(VoiceSuggestionDraft draft);
  Future<void> updateProfile(VoiceProfileDraft draft);
}

/// One assistant turn of a flow.
class VoiceFlowReply {
  const VoiceFlowReply(
    this.text, {
    this.choices = const [],
    this.needsPhoto = false,
    this.finished = false,
    this.submitted = false,
    this.handoffRoute,
  });

  /// What to say and show.
  final String text;

  /// Answers the person can tap instead of speaking.
  final List<String> choices;

  /// The app should open the camera and call [VoiceFlow.photo].
  final bool needsPhoto;
  final bool finished;
  final bool submitted;

  /// When the task cannot be finished by voice, the screen to open instead.
  final String? handoffRoute;
}

enum _Step {
  placeName,
  placePick,
  placeConfirm,
  category,
  description,
  photoAsk,
  photoWait,
  rating,
  comment,
  suggestName,
  suggestCategory,
  atPlace,
  feature,
  governorate,
  profileName,
  mobility,
  confirm,
  done,
}

class VoiceFlow {
  VoiceFlow(this.kind, this.backend, {this.english = false});

  final VoiceFlowKind kind;
  final VoiceFlowBackend backend;
  final bool english;

  _Step _step = _Step.done;
  bool get isActive => _step != _Step.done;

  VoiceFlowPlace? _place;
  List<VoiceFlowPlace> _candidates = const [];
  String? _category;
  String _description = '';
  Uint8List? _photo;
  int? _rating;
  String _comment = '';
  String _name = '';
  ({double lat, double lng})? _location;
  final Map<String, bool> _features = {};
  int _featureIndex = 0;
  String? _governorate;
  String? _mobility;

  // ---------------------------------------------------------------- vocab --

  static const reportCategories = [
    'عدم وجود منحدر',
    'مصعد عاطل',
    'مدخل ضيق',
    'دورة مياه غير مجهزة',
    'موقف ذوي الإعاقة غير متاح',
    'معلومة إتاحة غير دقيقة',
    'أخرى',
  ];
  static const _reportShort = ['منحدر', 'أسانسير', 'مدخل ضيق', 'حمام', 'موقف', 'معلومة غلط', 'حاجة تانية'];
  static const _reportShortEn = ['Ramp', 'Elevator', 'Narrow entrance', 'Restroom', 'Parking', 'Wrong info', 'Other'];
  static const _reportKeywords = <int, List<String>>{
    0: ['منحدر', 'رامب', 'سلم', 'سلالم', 'درج', 'ramp', 'stairs', 'steps'],
    1: ['اسانسير', 'مصعد', 'الاسانسير', 'elevator', 'lift'],
    2: ['ضيق', 'الباب', 'مدخل', 'باب', 'door', 'entrance', 'narrow'],
    3: ['حمام', 'دوره', 'تواليت', 'restroom', 'toilet', 'bathroom'],
    4: ['موقف', 'ركن', 'جراج', 'باركينج', 'parking'],
    5: ['غلط', 'مش صح', 'معلومه', 'wrong', 'incorrect'],
    6: ['تانيه', 'حاجه تانيه', 'اخري', 'other'],
  };

  static const suggestionCategories = [
    'مطاعم وكافيهات',
    'طبي ومستشفيات',
    'مراكز العلاج الطبيعي',
    'تسوق ومراكز تجارية',
    'فنادق وسياحة',
    'تعليم وجامعات',
    'بنوك ومصارف',
    'مكاتب حكومية',
    'أماكن ترفيهية',
    'مواصلات ونقل',
    'مرافق عامة',
    'أخرى',
  ];
  static const _suggestShort = ['مطعم أو كافيه', 'مستشفى أو عيادة', 'علاج طبيعي', 'مول أو محل', 'فندق', 'مدرسة أو جامعة', 'بنك', 'مصلحة حكومية', 'ترفيه', 'مواصلات', 'مرفق عام', 'حاجة تانية'];
  static const _suggestKeywords = <int, List<String>>{
    0: ['مطعم', 'كافيه', 'قهوه', 'كافي', 'اكل', 'restaurant', 'cafe'],
    1: ['مستشفي', 'عياده', 'صيدليه', 'دكتور', 'معمل', 'hospital', 'clinic', 'pharmacy'],
    2: ['علاج طبيعي', 'طبيعي', 'تاهيل', 'physio'],
    3: ['مول', 'محل', 'سوبر', 'ماركت', 'سوق', 'mall', 'shop', 'store', 'market'],
    4: ['فندق', 'اوتيل', 'hotel'],
    5: ['مدرسه', 'جامعه', 'كليه', 'معهد', 'school', 'university'],
    6: ['بنك', 'مصرف', 'atm', 'bank'],
    7: ['حكومي', 'مصلحه', 'سجل', 'شهر عقاري', 'government'],
    8: ['نادي', 'سينما', 'حديقه', 'جنينه', 'ملاهي', 'club', 'cinema', 'park'],
    9: ['محطه', 'مترو', 'موقف', 'اتوبيس', 'قطر', 'station', 'metro', 'bus'],
    10: ['مرفق', 'مسجد', 'كنيسه', 'بوسته', 'public'],
    11: ['تانيه', 'اخري', 'other'],
  };

  static const _featureKeys = ['ramp', 'suitableElevator', 'accessibleRestroom', 'wheelchairEntrance'];
  static const _featureQuestions = [
    'فيه منحدر للكرسي المتحرك؟',
    'فيه أسانسير يكفي كرسي متحرك؟',
    'فيه حمام مجهز؟',
    'الباب واسع والدخول سهل بالكرسي؟',
  ];
  static const _featureQuestionsEn = [
    'Is there a wheelchair ramp?',
    'Is there an elevator big enough for a wheelchair?',
    'Is there an accessible restroom?',
    'Is the entrance wide and easy for a wheelchair?',
  ];

  // ------------------------------------------------------------- detection --

  static final _reportStart = RegExp(r'(ابلغ|بلغ عن|اعمل بلاغ|بلاغ عن|بلاغ جديد|اشتكي|شكوي|report a|report an|report the)');
  static final _reviewStart = RegExp(r'(اقيم|قيم|اعمل تقييم|اكتب رايي|اقول رايي|اكتب تقييم|rate|review)');
  static final _suggestStart = RegExp(r'(اقترح|ضيف مكان|اضيف مكان|مكان جديد|suggest|add a place|new place)');
  static final _profileStart = RegExp(r'((اكمل|كمل|عدل|غير|حدث|اظبط)\s*(بياناتي|البروفايل|بروفايلي|ملفي|الملف الشخصي|اسمي))|(complete my profile|update my profile|edit my profile)');

  /// Which flow, if any, the person is asking to start.
  static VoiceFlowKind? detectStart(String text) {
    final n = SpokenText.norm(text);
    if (_profileStart.hasMatch(n)) return VoiceFlowKind.profile;
    if (_suggestStart.hasMatch(n)) return VoiceFlowKind.suggestion;
    // "بلاغاتي" / "my reports" ask about old reports; that is not a new one.
    if (_reportStart.hasMatch(n) && !n.contains('بلاغاتي') && !n.contains('my reports')) {
      return VoiceFlowKind.report;
    }
    // "تقييمه كام" asks for the rating; that is not writing one.
    if (_reviewStart.hasMatch(n) && !n.contains('كام') && !n.contains('rating of')) {
      return VoiceFlowKind.review;
    }
    return null;
  }

  // ----------------------------------------------------------------- text --

  String _t(String ar, String en) => english ? en : ar;

  VoiceFlowReply _ask(_Step step, String ar, String en, {List<String> choices = const []}) {
    _step = step;
    return VoiceFlowReply(_t(ar, en), choices: choices);
  }

  List<String> get _yesNo => english ? const ['Yes', 'No'] : const ['آه', 'لأ'];

  VoiceFlowReply _finish(String ar, String en, {bool submitted = false, String? handoff}) {
    _step = _Step.done;
    return VoiceFlowReply(_t(ar, en), finished: true, submitted: submitted, handoffRoute: handoff);
  }

  // ---------------------------------------------------------------- start --

  VoiceFlowReply start({VoiceFlowPlace? place, String firstUtterance = ''}) {
    switch (kind) {
      case VoiceFlowKind.report:
        final cat = SpokenText.pickOption(firstUtterance, reportCategories, keywords: _reportKeywords);
        // "عايز أبلغ" alone must not pick a category by accident.
        if (cat != null && cat != 6 && firstUtterance.trim().split(RegExp(r'\s+')).length >= 3) {
          _category = reportCategories[cat];
        }
        return _askPlace(place, _t('بلاغ', 'report'));
      case VoiceFlowKind.review:
        return _askPlace(place, _t('تقييم', 'review'));
      case VoiceFlowKind.suggestion:
        return _ask(_Step.suggestName, 'تمام، هنضيف مكان جديد. اسم المكان إيه؟',
            "Great, let's add a new place. What is the place called?");
      case VoiceFlowKind.profile:
        return _ask(_Step.profileName, 'تمام، هنكمّل بياناتك. اسمك إيه؟',
            "Sure, let's fill in your profile. What is your name?");
    }
  }

  VoiceFlowReply _askPlace(VoiceFlowPlace? place, String what) {
    if (place != null) {
      _candidates = [place];
      return _ask(_Step.placeConfirm, 'عايز تعمل $what عن ${place.name}؟ قول آه أو لأ.',
          'Is this $what about ${place.name}? Say yes or no.',
          choices: _yesNo);
    }
    return _ask(_Step.placeName, 'في أنهي مكان؟ قول اسم المكان.', 'Which place? Say its name.');
  }

  // ---------------------------------------------------------------- photo --

  /// Call after [VoiceFlowReply.needsPhoto] with the picture, or null when the
  /// person closed the camera.
  VoiceFlowReply photo(Uint8List? bytes) {
    _photo = bytes;
    return _confirm();
  }

  // --------------------------------------------------------------- answer --

  Future<VoiceFlowReply> answer(String raw) async {
    final text = raw.trim();
    if (!isActive) return _finish('', '');
    if (SpokenText.isCancel(text)) {
      return _finish('تمام، لغيت. لو احتجت حاجة قولّي.', 'OK, cancelled. Tell me if you need anything.');
    }
    switch (_step) {
      case _Step.placeName:
        return _onPlaceName(text);
      case _Step.placePick:
        final i = SpokenText.pickOption(text, _candidates.map((p) => p.name).toList());
        if (i == null) {
          return _ask(_Step.placePick, 'قول رقم المكان: ${_numbered(_candidates.map((p) => p.name))}',
              'Say the number of the place: ${_numbered(_candidates.map((p) => p.name))}',
              choices: _candidates.map((p) => p.name).toList());
        }
        _place = _candidates[i];
        return _afterPlace();
      case _Step.placeConfirm:
        final yes = SpokenText.yesNo(text);
        if (yes == null) {
          return _ask(_Step.placeConfirm, 'قول آه أو لأ.', 'Please say yes or no.', choices: _yesNo);
        }
        if (yes) {
          _place = _candidates.first;
          return _afterPlace();
        }
        return _ask(_Step.placeName, 'طيب، قول اسم المكان.', 'OK, say the name of the place.');
      case _Step.category:
        final i = SpokenText.pickOption(text, reportCategories, keywords: _reportKeywords);
        if (i == null) {
          return _ask(_Step.category, 'مفهمتش. المشكلة في إيه؟ ${_reportShort.join('، ')}.',
              'Sorry, what is the problem? ${_reportShortEn.join(', ')}.',
              choices: english ? _reportShortEn : _reportShort);
        }
        _category = reportCategories[i];
        // A long answer already describes the problem.
        if (text.split(RegExp(r'\s+')).length >= 5) {
          _description = text;
          return _askPhoto();
        }
        return _ask(_Step.description, 'احكيلي حصل إيه في جملة أو اتنين.', 'Tell me what happened in a sentence or two.');
      case _Step.description:
        if (text.length < 3) {
          return _ask(_Step.description, 'احكيلي حصل إيه.', 'Tell me what happened.');
        }
        _description = text;
        return _askPhoto();
      case _Step.photoAsk:
        final yes = SpokenText.yesNo(text);
        if (yes == null) {
          return _ask(_Step.photoAsk, 'تحب تصوّر؟ قول آه أو لأ.', 'Would you like to take a photo? Yes or no.', choices: _yesNo);
        }
        if (yes) {
          _step = _Step.photoWait;
          return VoiceFlowReply(_t('تمام، هفتحلك الكاميرا.', 'OK, opening the camera.'), needsPhoto: true);
        }
        return _confirm();
      case _Step.photoWait:
        return photo(null);
      case _Step.rating:
        final r = SpokenText.rating(text);
        if (r == null) {
          return _ask(_Step.rating, 'تديله كام نجمة من 1 لـ 5؟ أو قول ممتاز، كويس، عادي، وحش.',
              'How many stars from 1 to 5? Or say excellent, good, okay, bad.',
              choices: const ['5', '4', '3', '2', '1']);
        }
        _rating = r;
        // A sentence with the rating already is the comment.
        if (text.split(RegExp(r'\s+')).length >= 4) {
          _comment = text;
          return _confirm();
        }
        return _ask(_Step.comment, 'قول رأيك في المكان في جملة.', 'Say what you think of the place in one sentence.');
      case _Step.comment:
        if (text.length < 3) {
          return _ask(_Step.comment, 'قول رأيك في جملة قصيرة.', 'Say your opinion in a short sentence.');
        }
        _comment = text;
        return _confirm();
      case _Step.suggestName:
        final name = _stripLead(text, const ['اسمه', 'اسمها', 'اسم المكان', 'المكان اسمه', 'it is called', 'called']);
        if (name.length < 2) {
          return _ask(_Step.suggestName, 'اسم المكان إيه؟', 'What is the place called?');
        }
        _name = name;
        final guess = SpokenText.pickOption(text, suggestionCategories, keywords: _suggestKeywords);
        if (guess != null && guess != 11) {
          _category = suggestionCategories[guess];
          return _askAtPlace();
        }
        return _ask(_Step.suggestCategory, 'المكان ده إيه؟ ${_suggestShort.take(6).join('، ')}، ولا حاجة تانية؟',
            'What kind of place is it? Restaurant, hospital, physiotherapy, shop, hotel, school, or something else?',
            choices: _suggestShort);
      case _Step.suggestCategory:
        final i = SpokenText.pickOption(text, suggestionCategories, keywords: _suggestKeywords);
        if (i == null) {
          return _ask(_Step.suggestCategory, 'مفهمتش. قول مثلاً: مطعم، مستشفى، مول، بنك.', 'Sorry. Say for example: restaurant, hospital, mall, bank.',
              choices: _suggestShort);
        }
        _category = suggestionCategories[i];
        return _askAtPlace();
      case _Step.atPlace:
        final yes = SpokenText.yesNo(text);
        if (yes == null) {
          return _ask(_Step.atPlace, 'إنت في المكان دلوقتي؟ قول آه أو لأ.', 'Are you at the place now? Yes or no.', choices: _yesNo);
        }
        if (yes) _location = await backend.currentLocation();
        if (!yes || _location == null) {
          return _finish(
            'علشان أحدد المكان على الخريطة لازم تكون فيه وموقعك شغال. هفتحلك صفحة اقتراح مكان تكمّل منها، أو اطلب من حد يساعدك.',
            'To pin the place on the map you need to be there with location on. I will open the suggest-a-place page for you, or ask someone to help.',
            handoff: 'SuggestPlace',
          );
        }
        _featureIndex = 0;
        return _askFeature();
      case _Step.feature:
        final yes = SpokenText.yesNo(text);
        if (yes == null && !SpokenText.norm(text).contains('عارف') && !text.toLowerCase().contains('know')) {
          return _ask(_Step.feature, '${_featureQ()} قول آه أو لأ أو مش عارف.', '${_featureQ()} Say yes, no or not sure.',
              choices: english ? const ['Yes', 'No', 'Not sure'] : const ['آه', 'لأ', 'مش عارف']);
        }
        _features[_featureKeys[_featureIndex]] = yes == true;
        _featureIndex++;
        if (_featureIndex < _featureKeys.length) return _askFeature();
        final known = backend.profileGovernorate.trim();
        if (ProfileOptions.governorates.contains(known)) {
          _governorate = known;
          return _confirm();
        }
        return _ask(_Step.governorate, 'المكان في أنهي محافظة؟', 'Which governorate is the place in?',
            choices: ProfileOptions.governorates.take(6).toList());
      case _Step.governorate:
        final g = _pickGovernorate(text);
        if (g == null) {
          return _ask(_Step.governorate, 'مفهمتش المحافظة. قول مثلاً: القاهرة، الجيزة، الإسكندرية.', 'Sorry, which governorate? For example Cairo, Giza, Alexandria.',
              choices: ProfileOptions.governorates.take(6).toList());
        }
        _governorate = g;
        return kind == VoiceFlowKind.profile ? _askMobility() : _confirm();
      case _Step.profileName:
        final name = _stripLead(text, const ['اسمي', 'انا اسمي', 'انا', 'my name is', 'i am']);
        if (name.length < 2) {
          return _ask(_Step.profileName, 'اسمك إيه؟', 'What is your name?');
        }
        _name = name;
        return _ask(_Step.governorate, 'إنت عايش في أنهي محافظة؟', 'Which governorate do you live in?',
            choices: ProfileOptions.governorates.take(6).toList());
      case _Step.mobility:
        final i = SpokenText.pickOption(text, ProfileOptions.mobilityTypes, keywords: const {
          0: ['كرسي', 'wheelchair'],
          1: ['عكاز', 'مشايه', 'بمساعده', 'crutch', 'walker'],
          2: ['بدون مساعده', 'بمشي عادي', 'من غير', 'without'],
          3: ['عربيه اطفال', 'عربه', 'stroller', 'pram'],
          4: ['عام', 'مرافق', 'general'],
        });
        if (i == null) {
          return _askMobility(again: true);
        }
        _mobility = ProfileOptions.mobilityTypes[i];
        return _confirm();
      case _Step.confirm:
        final yes = SpokenText.yesNo(text);
        if (yes == null) {
          return _ask(_Step.confirm, 'أبعت؟ قول آه أو لأ.', 'Shall I send it? Yes or no.', choices: _yesNo);
        }
        if (!yes) {
          return _finish('تمام، مش هبعت حاجة.', 'OK, nothing was sent.');
        }
        return _submit();
      case _Step.done:
        return _finish('', '');
    }
  }

  // -------------------------------------------------------------- helpers --

  Future<VoiceFlowReply> _onPlaceName(String text) async {
    final found = await backend.findPlaces(text);
    if (found.isEmpty) {
      return _ask(_Step.placeName, 'ملقتش مكان بالاسم ده. قول الاسم تاني، أو قول إلغاء.',
          "I couldn't find that place. Say the name again, or say cancel.");
    }
    _candidates = found.take(3).toList();
    if (_candidates.length == 1) {
      return _ask(_Step.placeConfirm, 'تقصد ${_candidates.first.name}؟', 'Do you mean ${_candidates.first.name}?', choices: _yesNo);
    }
    final names = _candidates.map((p) => p.name).toList();
    return _ask(_Step.placePick, 'لقيت أكتر من مكان: ${_numbered(names)}. قول رقم المكان.',
        'I found several places: ${_numbered(names)}. Say the number.',
        choices: names);
  }

  VoiceFlowReply _afterPlace() {
    if (kind == VoiceFlowKind.review) {
      return _ask(_Step.rating, 'تديل ${_place!.name} كام نجمة من 1 لـ 5؟', 'How many stars from 1 to 5 for ${_place!.name}?',
          choices: const ['5', '4', '3', '2', '1']);
    }
    if (_category != null) {
      return _ask(_Step.description, 'المشكلة: ${_shortCategory(_category!)}. احكيلي حصل إيه بالظبط.',
          'Problem: ${_category!}. Tell me exactly what happened.');
    }
    return _ask(_Step.category, 'المشكلة في إيه؟ ${_reportShort.join('، ')}.', 'What is the problem? ${_reportShortEn.join(', ')}.',
        choices: english ? _reportShortEn : _reportShort);
  }

  VoiceFlowReply _askPhoto() => _ask(_Step.photoAsk, 'تحب تصوّر المشكلة؟ الصورة بتساعدنا. قول آه أو لأ.',
      'Would you like to take a photo? It helps us. Yes or no.', choices: _yesNo);

  VoiceFlowReply _askAtPlace() => _ask(_Step.atPlace, 'إنت في المكان دلوقتي؟', 'Are you at the place now?', choices: _yesNo);

  String _featureQ() => english ? _featureQuestionsEn[_featureIndex] : _featureQuestions[_featureIndex];

  VoiceFlowReply _askFeature() => _ask(_Step.feature, _featureQuestions[_featureIndex], _featureQuestionsEn[_featureIndex],
      choices: english ? const ['Yes', 'No', 'Not sure'] : const ['آه', 'لأ', 'مش عارف']);

  VoiceFlowReply _askMobility({bool again = false}) => _ask(
        _Step.mobility,
        '${again ? 'مفهمتش. ' : ''}بتتحرك إزاي؟ كرسي متحرك، بعكاز أو مشاية، بتمشي من غير مساعدة، ولا عربية أطفال؟',
        '${again ? 'Sorry. ' : ''}How do you get around? Wheelchair, crutches or walker, walking unaided, or a stroller?',
        choices: const ['كرسي متحرك', 'عكاز أو مشاية', 'بمشي من غير مساعدة', 'عربية أطفال'],
      );

  String _shortCategory(String category) {
    final i = reportCategories.indexOf(category);
    return i < 0 ? category : _reportShort[i];
  }

  static String _numbered(Iterable<String> items) {
    var i = 0;
    return items.map((e) => '${++i}: $e').join('، ');
  }

  static String _stripLead(String text, List<String> leads) {
    var t = text.trim();
    final n = SpokenText.norm(t);
    for (final lead in leads) {
      final l = SpokenText.norm(lead);
      if (n.startsWith('$l ')) {
        t = t.substring(lead.length).trim();
        break;
      }
    }
    return t;
  }

  static String? _pickGovernorate(String text) {
    final n = SpokenText.norm(text);
    const aliases = {'مصر': 'القاهرة', 'cairo': 'القاهرة', 'giza': 'الجيزة', 'alexandria': 'الإسكندرية', 'اسكندريه': 'الإسكندرية'};
    for (final e in aliases.entries) {
      if (n.contains(SpokenText.norm(e.key))) return e.value;
    }
    for (final g in ProfileOptions.governorates) {
      final gn = SpokenText.norm(g);
      final bare = gn.startsWith('ال') ? gn.substring(2) : gn;
      if (n.contains(gn) || n.contains(bare)) return g;
    }
    return null;
  }

  VoiceFlowReply _confirm() {
    _step = _Step.confirm;
    final yn = _yesNo;
    switch (kind) {
      case VoiceFlowKind.report:
        final withPhoto = _photo != null ? _t('، ومعاه صورة', ', with a photo') : '';
        return VoiceFlowReply(
          _t('هبعت بلاغ عن ${_place!.name}: ${_shortCategory(_category ?? 'أخرى')}. "$_description"$withPhoto. أبعته؟',
              'I will send a report about ${_place!.name}: ${_category ?? 'Other'}. "$_description"$withPhoto. Send it?'),
          choices: yn,
        );
      case VoiceFlowKind.review:
        return VoiceFlowReply(
          _t('هبعت تقييم ${_place!.name}: $_rating من 5. "$_comment". أبعته؟',
              'I will post your review of ${_place!.name}: $_rating out of 5. "$_comment". Post it?'),
          choices: yn,
        );
      case VoiceFlowKind.suggestion:
        final has = <String>[
          for (var i = 0; i < _featureKeys.length; i++)
            if (_features[_featureKeys[i]] == true)
              english ? const ['ramp', 'elevator', 'accessible restroom', 'wide entrance'][i] : const ['منحدر', 'أسانسير', 'حمام مجهز', 'مدخل واسع'][i],
        ];
        final hasText = has.isEmpty ? _t('من غير تجهيزات معروفة', 'no known features') : has.join(english ? ', ' : '، ');
        return VoiceFlowReply(
          _t('هبعت اقتراح مكان: $_name، $_category في $_governorate، فيه: $hasText. موقعه هو مكانك دلوقتي. أبعته؟',
              'I will suggest: $_name, $_category in $_governorate, with: $hasText. Its location is where you are now. Send it?'),
          choices: yn,
        );
      case VoiceFlowKind.profile:
        return VoiceFlowReply(
          _t('هحفظ: الاسم $_name، المحافظة $_governorate، والتنقل: $_mobility. أحفظ؟',
              'I will save: name $_name, governorate $_governorate, mobility: $_mobility. Save?'),
          choices: yn,
        );
    }
  }

  Future<VoiceFlowReply> _submit() async {
    try {
      switch (kind) {
        case VoiceFlowKind.report:
          await backend.submitReport(VoiceReportDraft(
              place: _place!, category: _category ?? 'أخرى', description: _description, photo: _photo));
          return _finish('تمام، البلاغ اتبعت. هيوصلك إشعار لما نرد عليك. شكراً إنك ساعدت غيرك.',
              'Done, your report was sent. You will get a notification when we reply. Thank you for helping others.',
              submitted: true);
        case VoiceFlowKind.review:
          await backend.submitReview(VoiceReviewDraft(place: _place!, rating: _rating!, comment: _comment));
          return _finish('تمام، تقييمك اتنشر. شكراً ليك.', 'Done, your review is posted. Thank you.', submitted: true);
        case VoiceFlowKind.suggestion:
          await backend.submitSuggestion(VoiceSuggestionDraft(
            name: _name,
            category: _category!,
            governorate: _governorate!,
            lat: _location!.lat,
            lng: _location!.lng,
            features: Map.of(_features),
          ));
          return _finish('تمام، الاقتراح اتبعت للمراجعة. لما يتنشر هيوصلك إشعار.',
              'Done, your suggestion was sent for review. You will be notified when it is published.',
              submitted: true);
        case VoiceFlowKind.profile:
          await backend.updateProfile(VoiceProfileDraft(name: _name, governorate: _governorate!, mobilityType: _mobility!));
          return _finish('تمام، بياناتك اتحفظت.', 'Done, your details are saved.', submitted: true);
      }
    } catch (_) {
      _step = _Step.confirm;
      return VoiceFlowReply(
        _t('حصلت مشكلة ومقدرتش أبعت. اتأكد إن النت شغال وقول آه علشان أجرب تاني، أو لأ علشان نلغي.',
            'Something went wrong and nothing was sent. Check your internet and say yes to try again, or no to cancel.'),
        choices: _yesNo,
      );
    }
  }
}
