import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '/app_state.dart';

/// A short spoken introduction to the app, for people who cannot read the
/// screen. It plays once after the first sign-in and can be replayed from
/// settings.
class VoiceTour {
  VoiceTour._();

  static const String arabic =
      'أهلاً بيك في وان واي. التطبيق ده بيساعدك تلاقي أماكن مجهزة للكرسي المتحرك وكبار السن. '
      'الزرار الأزرق اللي فيه مايك موجود في كل الشاشات. دوس عليه واتكلم: قول مثلاً، عايز مستشفى قريبة فيها منحدر. '
      'ولو انت في خانة كتابة، دوس على المايك واتكلم بدل ما تكتب. '
      'تقدر كمان تقول: عايز أبلغ عن مشكلة، أو عايز أقيم مكان، أو عايز أقترح مكان جديد، وأنا هسألك سؤال سؤال. '
      'في الطوارئ، قول طوارئ، وهجهزلك رسالة فيها مكانك لجهة الاتصال بتاعتك. '
      'ولو عايز الشاشة تبقى أسهل، شغّل الوضع البسيط من الإعدادات.';

  static const String english =
      'Welcome to ONEWAY. This app helps you find places that are accessible for wheelchairs and older people. '
      'The blue microphone button is on every screen. Tap it and speak, for example: a nearby hospital with a ramp. '
      'When you are in a text box, tap the microphone and speak instead of typing. '
      'You can also say: I want to report a problem, rate a place, or suggest a new place, and I will ask you step by step. '
      'In an emergency, say emergency, and I will prepare a message with your location for your emergency contact. '
      'For an easier screen, turn on simple mode in settings.';

  static FlutterTts? _tts;

  static Future<void> play({bool? english}) async {
    final useEnglish = english ?? FFAppState().isEnglish;
    try {
      final tts = _tts ??= FlutterTts();
      await tts.setLanguage(useEnglish ? 'en-US' : 'ar');
      await tts.setSpeechRate(0.45);
      await tts.speak(useEnglish ? VoiceTour.english : arabic);
    } catch (e) {
      debugPrint('Voice tour failed: $e');
    }
  }

  static Future<void> stop() async {
    try {
      await _tts?.stop();
    } catch (_) {}
  }

  /// Plays the tour the first time only.
  static Future<void> playOnceIfNew() async {
    final state = FFAppState();
    if (state.voiceTourDone || !state.voiceFeedbackEnabled) return;
    await state.setVoiceTourDone(true);
    await play();
  }
}
