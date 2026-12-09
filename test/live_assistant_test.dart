import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:one_way_egypt/app_state.dart';
import 'package:one_way_egypt/features/ai_assistant/application/action_dispatcher.dart';
import 'package:one_way_egypt/features/ai_assistant/application/assistant_controller.dart';
import 'package:one_way_egypt/features/ai_assistant/data/gemini_live_client.dart';
import 'package:one_way_egypt/features/ai_assistant/data/live_audio_service.dart';
import 'package:one_way_egypt/features/ai_assistant/data/live_token_service.dart';
import 'package:one_way_egypt/features/ai_assistant/domain/assistant_state.dart';
import 'package:one_way_egypt/features/ai_assistant/domain/oneway_tool_registry.dart';
import 'package:one_way_egypt/pages/voice_assistant_interface/voice_assistant_interface_widget.dart';

class _FakeAudioTransport implements LiveAudioTransport {
  bool granted = true;
  bool micRunning = false;
  int flushCount = 0;
  final List<Uint8List> playedChunks = [];
  void Function(Uint8List)? _onMicChunk;

  void emitMicChunk(Uint8List chunk) => _onMicChunk?.call(chunk);

  @override
  Future<bool> ensureMicPermission() async => granted;

  @override
  Future<void> initPlayback() async {}

  @override
  Future<void> startMicCapture({
    required void Function(Uint8List pcm16kChunk) onAudioChunk,
    void Function(double level)? onMicLevel,
  }) async {
    micRunning = true;
    _onMicChunk = onAudioChunk;
  }

  @override
  Future<void> stopMicCapture() async {
    micRunning = false;
    _onMicChunk = null;
  }

  @override
  Future<void> playPcm24k(Uint8List pcmBytes) async {
    playedChunks.add(pcmBytes);
  }

  @override
  Future<void> flushPlayback() async {
    flushCount++;
  }

  @override
  Future<void> dispose() async {
    micRunning = false;
  }
}

class _FakeWebSocketSink implements WebSocketSink {
  final List<Map<String, dynamic>> sentJson = [];
  bool closed = false;
  final Completer<void> _done = Completer<void>();

  @override
  void add(dynamic data) {
    if (data is String) {
      sentJson.add(jsonDecode(data) as Map<String, dynamic>);
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<dynamic> addStream(Stream<dynamic> stream) async {
    await for (final item in stream) {
      add(item);
    }
  }

  @override
  Future<dynamic> close([int? closeCode, String? closeReason]) async {
    closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<dynamic> get done => _done.future;
}

class _FakeWebSocketChannel implements WebSocketChannel {
  final StreamController<dynamic> incoming = StreamController<dynamic>.broadcast();
  final _FakeWebSocketSink _sink = _FakeWebSocketSink();

  void pushServerJson(Map<String, dynamic> payload) {
    incoming.add(jsonEncode(payload));
  }

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  int? get closeCode => _sink.closed ? 1000 : null;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

LiveSessionBootstrap _fakeSession({String role = 'user'}) => LiveSessionBootstrap(
      token: 'auth_tokens/test_ephemeral_token',
      wsUrl:
          'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1alpha.GenerativeService.BidiGenerateContentConstrained?access_token=auth_tokens%2Ftest_ephemeral_token',
      model: 'models/gemini-2.5-flash-native-audio-preview-12-2025',
      apiVersion: 'v1alpha',
      role: role,
      displayName: 'أحمد',
      governorate: 'القاهرة',
      mobilityType: 'كرسي متحرك',
    );

void main() {
  tearDown(() {
    LiveTokenService.testProvider = null;
    FFAppState.reset();
  });

  group('OneWayToolRegistry', () {
    test('builds Gemini Live setup payload in Egyptian Arabic with audio + transcriptions', () {
      final setup = OneWayToolRegistry.buildSetupMessage(
        session: _fakeSession(),
        isEnglish: false,
      );

      final inner = setup['setup'] as Map<String, dynamic>;
      expect(inner['model'], contains('gemini-2.5-flash-native-audio'));
      expect(
        (inner['generationConfig'] as Map)['responseModalities'],
        ['AUDIO'],
      );
      expect(inner.containsKey('inputAudioTranscription'), isTrue);
      expect(inner.containsKey('outputAudioTranscription'), isTrue);

      final prompt = ((inner['systemInstruction'] as Map)['parts'] as List).first['text'] as String;
      expect(prompt, contains('العامية المصرية'));
      expect(prompt, contains('تأكيد'));
      expect(prompt, contains('لا تذكر أرقام طوارئ حكومية'));
    });

    test('enforces confirmation tier on write/create tools and read tier on search', () {
      expect(
        OneWayToolRegistry.tierFor('search_nearby_places'),
        ActionSecurityTier.read,
      );
      expect(
        OneWayToolRegistry.tierFor('update_my_profile'),
        ActionSecurityTier.confirmWrite,
      );
      expect(
        OneWayToolRegistry.tierFor('submit_review'),
        ActionSecurityTier.confirmWrite,
      );
      expect(
        OneWayToolRegistry.tierFor('submit_accessibility_report'),
        ActionSecurityTier.confirmWrite,
      );
      expect(
        OneWayToolRegistry.tierFor('suggest_new_place'),
        ActionSecurityTier.confirmWrite,
      );
      expect(
        OneWayToolRegistry.tierFor('trigger_emergency_sos'),
        ActionSecurityTier.sensitive,
      );
    });
  });

  group('OneWayActionDispatcher security & RBAC', () {
    test('blocks normal users from navigating to AdminDashboard or BusinessAdminDashboard', () async {
      final dispatcher = OneWayActionDispatcher(uidProvider: () => 'u1');
      final session = _fakeSession(role: 'user');

      final adminAttempt = await dispatcher.dispatch(
        const LiveToolCall(
          id: 'c1',
          name: 'navigate_to_screen',
          args: {'screen': 'AdminDashboard'},
        ),
        session: session,
      );
      expect(adminAttempt.toolResponse['status'], 'permission_denied');
      expect(adminAttempt.navigated, isFalse);

      final ownerAttempt = await dispatcher.dispatch(
        const LiveToolCall(
          id: 'c2',
          name: 'navigate_to_screen',
          args: {'screen': 'BusinessAdminDashboard'},
        ),
        session: session,
      );
      expect(ownerAttempt.toolResponse['status'], 'permission_denied');
    });

    test('gates profile updates behind explicit user confirmation without writing immediately', () async {
      final dispatcher = OneWayActionDispatcher(uidProvider: () => 'u1');
      final outcome = await dispatcher.dispatch(
        const LiveToolCall(
          id: 'c3',
          name: 'update_my_profile',
          args: {'display_name': 'سارة علي', 'governorate': 'الجيزة'},
        ),
        session: _fakeSession(),
      );

      expect(outcome.toolResponse['status'], 'awaiting_user_confirmation');
      expect(outcome.pendingConfirmation, isNotNull);
      expect(outcome.pendingConfirmation!.toolName, 'update_my_profile');
      expect(outcome.pendingConfirmation!.payload['display_name'], 'سارة علي');
    });
  });

  group('OneWayAssistantController live session & barge-in', () {
    test('connects with ephemeral token, streams mic PCM, plays 24kHz audio, and flushes on barge-in', () async {
      LiveTokenService.testProvider = ({required String locale}) async => _fakeSession();

      final audio = _FakeAudioTransport();
      final channel = _FakeWebSocketChannel();
      final controller = OneWayAssistantController(
        audio: audio,
        dispatcher: OneWayActionDispatcher(
          placesProvider: () async => const [],
          positionProvider: () async => null,
          uidProvider: () => 'u1',
        ),
        channelFactory: (_) => channel,
      );

      final startFuture = controller.startSession();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      channel.pushServerJson({'setupComplete': <String, dynamic>{}});
      await startFuture;

      expect(controller.state, AssistantVisualState.listening);
      expect(audio.micRunning, isTrue);
      expect(channel._sink.sentJson.first.containsKey('setup'), isTrue);

      // Stream mic audio -> Gemini realtimeInput
      audio.emitMicChunk(Uint8List.fromList([1, 2, 3, 4]));
      expect(channel._sink.sentJson.last.containsKey('realtimeInput'), isTrue);

      // Receive assistant 24kHz PCM audio + output transcript
      final fakePcm = Uint8List.fromList([0, 10, 0, -10, 0, 20, 0, -20]);
      channel.pushServerJson({
        'serverContent': {
          'outputTranscription': {'text': 'أهلاً بيك في وان واي!'},
          'modelTurn': {
            'parts': [
              {
                'inlineData': {
                  'mimeType': 'audio/pcm;rate=24000',
                  'data': base64Encode(fakePcm),
                },
              },
            ],
          },
        },
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(controller.state, AssistantVisualState.speaking);
      expect(audio.playedChunks.length, 1);
      expect(controller.messages.last.text, contains('أهلاً بيك'));

      // Server signals barge-in interruption -> flushes playback & listens again
      final flushesBefore = audio.flushCount;
      channel.pushServerJson({
        'serverContent': {'interrupted': true},
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(audio.flushCount, greaterThan(flushesBefore));
      expect(controller.state, AssistantVisualState.listening);

      await controller.stopSession();
      expect(controller.state, AssistantVisualState.ready);
      expect(audio.micRunning, isFalse);
      controller.dispose();
    });
  });

  group('VoiceAssistantInterfaceWidget UI', () {
    testWidgets('renders 4-state orb, starter chips, and confirmation card controls', (tester) async {
      LiveTokenService.testProvider = ({required String locale}) async => _fakeSession();
      final audio = _FakeAudioTransport();
      final channel = _FakeWebSocketChannel();
      final controller = OneWayAssistantController(
        audio: audio,
        dispatcher: OneWayActionDispatcher(
          placesProvider: () async => const [],
          positionProvider: () async => null,
          uidProvider: () => 'u1',
        ),
        channelFactory: (_) => channel,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: VoiceAssistantInterfaceWidget(controller: controller),
        ),
      );
      await tester.pump();

      expect(find.text('جاهز للاستماع'), findsOneWidget);
      expect(find.byKey(const Key('assistant_primary_btn')), findsOneWidget);
      expect(find.byKey(const Key('assistant_stop_btn')), findsOneWidget);
      expect(find.byKey(const Key('assistant_repeat_btn')), findsOneWidget);

      // Connect and trigger a confirmation-gated tool call
      final startFuture = controller.startSession();
      await tester.pump(const Duration(milliseconds: 20));
      channel.pushServerJson({'setupComplete': <String, dynamic>{}});
      await startFuture;
      await tester.pump();

      channel.pushServerJson({
        'toolCall': {
          'functionCalls': [
            {
              'id': 'tc_1',
              'name': 'update_my_profile',
              'args': {'display_name': 'محمد حسن'},
            },
          ],
        },
      });
      await tester.pump(const Duration(milliseconds: 40));

      expect(find.byKey(const Key('assistant_confirmation_card')), findsOneWidget);
      expect(find.text('تأكيد تعديل بيانات حسابك'), findsOneWidget);

      // Cancel action cleanly dismisses the card
      await tester.tap(find.byKey(const Key('assistant_cancel_action_btn')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const Key('assistant_confirmation_card')), findsNothing);

      await tester.runAsync(() async {
        await controller.stopSession();
        await channel.incoming.close();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    });
  });

  // Audit A11Y-04: the assistant must be usable without voice.
  group('OneWayAssistantController typing fallback', () {
    OneWayActionDispatcher dispatcher() => OneWayActionDispatcher(
          placesProvider: () async => const [],
          positionProvider: () async => null,
          uidProvider: () => 'u1',
        );

    test('typing opens a live session without asking for the microphone',
        () async {
      LiveTokenService.testProvider =
          ({required String locale}) async => _fakeSession();
      final audio = _FakeAudioTransport()..granted = false;
      final channel = _FakeWebSocketChannel();
      final controller = OneWayAssistantController(
        audio: audio,
        dispatcher: dispatcher(),
        channelFactory: (_) => channel,
        textAssistant: (q, {required isEnglish, history = const []}) async =>
            fail('text assistant must not be used while Live works'),
      );

      final sending = controller.sendTextMessage('فين أقرب مستشفى مجهز؟');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      channel.pushServerJson({'setupComplete': <String, dynamic>{}});
      await sending;

      expect(controller.isSessionActive, isTrue);
      expect(audio.micRunning, isFalse);
      expect(channel._sink.sentJson.last.containsKey('clientContent'), isTrue);
      await controller.stopSession();
      controller.dispose();
    });

    test('when Live cannot start, the text assistant answers and it is announced',
        () async {
      LiveTokenService.testProvider = ({required String locale}) async =>
          throw Exception('resource-exhausted: daily limit');
      final announced = <String>[];
      String? askedWith;
      final controller = OneWayAssistantController(
        audio: _FakeAudioTransport(),
        dispatcher: dispatcher(),
        channelFactory: (_) => _FakeWebSocketChannel(),
        textAssistant: (q, {required isEnglish, history = const []}) async {
          askedWith = q;
          return 'في مستشفى قريب عنده مدخل مناسب للكرسي.';
        },
        announcer: (m, {required isEnglish}) => announced.add(m),
      );

      await controller.sendTextMessage('فين أقرب مستشفى مجهز؟');

      expect(askedWith, 'فين أقرب مستشفى مجهز؟');
      expect(controller.messages.map((m) => m.text), [
        'فين أقرب مستشفى مجهز؟',
        'في مستشفى قريب عنده مدخل مناسب للكرسي.',
      ]);
      expect(controller.messages.last.isUser, isFalse);
      expect(announced, ['في مستشفى قريب عنده مدخل مناسب للكرسي.']);
      expect(controller.errorMessage, isNull);
      expect(controller.state, AssistantVisualState.ready);
      controller.dispose();
    });

    test('with no answer at all, the user is told what else to do', () async {
      LiveTokenService.testProvider = ({required String locale}) async =>
          throw Exception('unavailable');
      final announced = <String>[];
      final controller = OneWayAssistantController(
        audio: _FakeAudioTransport(),
        dispatcher: dispatcher(),
        channelFactory: (_) => _FakeWebSocketChannel(),
        textAssistant: (q, {required isEnglish, history = const []}) async =>
            null,
        announcer: (m, {required isEnglish}) => announced.add(m),
      );

      await controller.sendTextMessage('مرحبا');

      expect(controller.messages.last.isUser, isFalse);
      expect(controller.messages.last.text, contains('الخريطة'));
      expect(announced.single, contains('الخريطة'));
      controller.dispose();
    });
  });
}
