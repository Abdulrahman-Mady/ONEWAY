import 'package:flutter_test/flutter_test.dart';

import 'package:one_way_egypt/backend/schema/places_record.dart';
import 'package:one_way_egypt/features/ai/oneway_ai_engine.dart';

void main() {
  tearDown(OnewayAIEngine.resetProvidersForTesting);

  setUp(() {
    OnewayAIEngine.placesProvider = () async => <PlacesRecord>[];
    OnewayAIEngine.positionProvider = () async => null;
    OnewayAIEngine.uidProvider = () => 'u1';
    OnewayAIEngine.mobilityProvider = () => null;
  });

  test('explicit short commands stay local', () {
    expect(OnewayAIEngine.isExplicitCommand('افتح الخريطه'), isTrue);
    expect(OnewayAIEngine.isExplicitCommand('ارجع'), isTrue);
    expect(OnewayAIEngine.isExplicitCommand('open settings'), isTrue);
    expect(OnewayAIEngine.isExplicitCommand('عايز مستشفي قريبه فيها منحدر'), isFalse);
  });

  test('a natural question goes to the smart assistant first', () async {
    Map<String, dynamic>? sent;
    OnewayAIEngine.remoteAssistantCaller = (payload) async {
      sent = payload;
      return {
        'fallback': false,
        'reply': 'أقرب مستشفى فيها منحدر هي مستشفى السلام.',
        'spokenReply': 'أقرب مستشفى فيها منحدر هي مستشفى السلام.',
        'action': null,
        'actionParams': <String, dynamic>{},
        'placeIds': <String>[],
        'followUpSuggestions': ['فيها أسانسير؟'],
      };
    };
    final session = AssistantSession(dialect: 'egyptian');
    final r = await OnewayAIEngine.processQuery(null, 'عايز مستشفى قريبة فيها منحدر', session: session);
    expect(r.source, 'cloud');
    expect(r.replyText, contains('مستشفى السلام'));
    expect(sent!['dialect'], 'egyptian');
  });

  test('when the smart assistant is unavailable the local engine answers', () async {
    OnewayAIEngine.remoteAssistantCaller = (_) async => {'fallback': true, 'limited': true};
    final r = await OnewayAIEngine.processQuery(null, 'عايز مستشفى قريبة فيها منحدر');
    expect(r.source, isNot('cloud'));
    expect(r.replyText, isNotEmpty);
  });

  test('explicit commands never wait for the smart assistant', () async {
    var called = false;
    OnewayAIEngine.remoteAssistantCaller = (_) async {
      called = true;
      return null;
    };
    final r = await OnewayAIEngine.processQuery(null, 'افتح الخريطة');
    expect(called, isFalse);
    expect(r.intent, AIIntentType.navigation);
  });

  test('a voice-flow action from the smart assistant is passed on', () async {
    OnewayAIEngine.remoteAssistantCaller = (_) async => {
          'fallback': false,
          'reply': 'تمام، هساعدك تبلغ.',
          'action': 'start_report',
          'actionParams': <String, dynamic>{},
          'placeIds': <String>[],
        };
    final r = await OnewayAIEngine.processQuery(null, 'الأسانسير في المول عطلان من امبارح');
    expect(r.primaryAction?.type, AssistantActionType.startVoiceFlow);
    expect(r.primaryAction?.settingKey, 'report');
  });
}
