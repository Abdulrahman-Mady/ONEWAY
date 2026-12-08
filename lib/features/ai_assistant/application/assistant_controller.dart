import 'dart:async';
import 'dart:typed_data';

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show ChangeNotifier, debugPrint;
import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:material_ui/material_ui.dart' show BuildContext, TextDirection;
import 'package:web_socket_channel/web_socket_channel.dart';

import '/app_state.dart';
import '../data/gemini_live_client.dart';
import '../data/live_audio_service.dart';
import '../data/live_token_service.dart';
import '../data/text_assistant_service.dart';
import '../domain/assistant_message.dart';
import '../domain/assistant_state.dart';
import '../domain/oneway_tool_registry.dart';
import 'action_dispatcher.dart';

/// Orchestrates the entire OneWay Realtime Live Voice Assistant lifecycle:
/// - Ephemeral token session bootstrap via Firebase Cloud Functions
/// - Bidirectional Gemini Live WebSocket audio + tool calls
/// - 4 clear user-facing states (ready / listening / thinking / speaking)
/// - Instant barge-in interruption, repeat last reply, stop immediately
/// - Confirmation gate for write/create/sensitive actions
/// Answers a typed question without Gemini Live (null = no answer).
typedef TextAssistant = Future<String?> Function(
  String query, {
  required bool isEnglish,
  List<Map<String, String>> history,
});

/// Reads a message aloud with the screen reader.
typedef Announcer = void Function(String message, {required bool isEnglish});

void _screenReaderAnnounce(String message, {required bool isEnglish}) {
  final view = PlatformDispatcher.instance.implicitView;
  if (view == null || message.trim().isEmpty) return;
  SemanticsService.sendAnnouncement(
    view,
    message,
    isEnglish ? TextDirection.ltr : TextDirection.rtl,
  );
}

class OneWayAssistantController extends ChangeNotifier {
  OneWayAssistantController({
    LiveAudioTransport? audio,
    OneWayActionDispatcher? dispatcher,
    WebSocketChannel Function(Uri uri)? channelFactory,
    TextAssistant? textAssistant,
    Announcer? announcer,
  })  : _audio = audio ?? DeviceLiveAudioService(),
        _dispatcher = dispatcher ?? OneWayActionDispatcher(),
        _channelFactory = channelFactory,
        _textAssistant = textAssistant ?? TextAssistantService.ask,
        _announce = announcer ?? _screenReaderAnnounce;

  final LiveAudioTransport _audio;
  final OneWayActionDispatcher _dispatcher;
  final WebSocketChannel Function(Uri uri)? _channelFactory;
  final TextAssistant _textAssistant;
  final Announcer _announce;

  GeminiLiveClient? _client;
  LiveSessionBootstrap? _session;
  BuildContext? _boundContext;

  AssistantVisualState _state = AssistantVisualState.ready;
  AssistantVisualState get state => _state;

  bool _micMuted = false;
  bool get micMuted => _micMuted;

  bool _speakerMuted = false;
  bool get speakerMuted => _speakerMuted;

  double _audioLevel = 0.0;
  double get audioLevel => _audioLevel;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  PendingActionConfirmation? _pendingConfirmation;
  PendingActionConfirmation? get pendingConfirmation => _pendingConfirmation;

  bool _committingConfirmation = false;
  bool get committingConfirmation => _committingConfirmation;

  final List<AssistantMessage> _messages = [];
  List<AssistantMessage> get messages => List.unmodifiable(_messages);

  String _lastAssistantTranscript = '';
  bool get canRepeatLastReply =>
      _lastAssistantTranscript.isNotEmpty && isSessionActive;

  bool get isSessionActive =>
      _state == AssistantVisualState.listening ||
      _state == AssistantVisualState.thinking ||
      _state == AssistantVisualState.speaking ||
      _state == AssistantVisualState.connecting;

  int _msgSeq = 0;
  bool _disposed = false;
  Timer? _speakingIdleTimer;

  void bindContext(BuildContext? context) {
    _boundContext = context;
  }

  Future<void> toggleSession() async {
    if (isSessionActive) {
      await stopSession();
    } else {
      await startSession();
    }
  }

  /// Connects to Gemini Live via a fresh server-minted Ephemeral Token and
  /// starts full-duplex microphone streaming. With [withMic] false (typing),
  /// no microphone permission is needed and the mic stays off.
  Future<void> startSession({bool withMic = true}) async {
    if (_disposed || isSessionActive) return;

    final isEn = FFAppState().isEnglish;
    _errorMessage = null;
    _setState(AssistantVisualState.connecting);

    try {
      if (!withMic) _micMuted = true;
      final permitted = withMic ? await _audio.ensureMicPermission() : true;
      if (!permitted) {
        _errorMessage = isEn
            ? 'Please grant microphone permission to talk with OneWay.'
            : 'يرجى السماح بالمايكروفون عشان تقدر تتكلم مع وان واي.';
        _setState(AssistantVisualState.error);
        return;
      }

      final session = await LiveTokenService.createSession(
        locale: isEn ? 'en' : 'ar',
      );
      if (_disposed) return;
      _session = session;

      await _audio.initPlayback();

      final setupComplete = Completer<void>();
      _client = GeminiLiveClient(
        channelFactory: _channelFactory,
        onSetupComplete: () {
          if (!setupComplete.isCompleted) setupComplete.complete();
        },
        onAudioChunk: _handleIncomingAudio,
        onInputTranscript: _handleInputTranscript,
        onOutputTranscript: _handleOutputTranscript,
        onInterrupted: _handleServerInterrupted,
        onTurnComplete: _handleTurnComplete,
        onToolCalls: _handleToolCalls,
        onError: (Object error) {
          debugPrint('OneWayAssistantController WS error: $error');
          if (!setupComplete.isCompleted) setupComplete.completeError(error);
          _handleConnectionLoss(
            isEn
                ? 'Connection interrupted. Tap the mic to reconnect.'
                : 'الاتصال انقطع مؤقتاً. اضغط على المايك للمتابعة.',
          );
        },
        onDisconnected: () {
          if (_state != AssistantVisualState.ready &&
              _state != AssistantVisualState.error) {
            _handleConnectionLoss(null);
          }
        },
      );

      final setupMsg = OneWayToolRegistry.buildSetupMessage(
        session: session,
        isEnglish: isEn,
      );
      await _client!.connect(wsUrl: session.wsUrl, setupMessage: setupMsg);
      await setupComplete.future.timeout(const Duration(seconds: 12));
      if (_disposed) return;

      if (!_micMuted) {
        await _startMic();
      }
      _setState(AssistantVisualState.listening);
    } catch (e) {
      debugPrint('OneWayAssistantController.startSession failed: $e');
      await _teardownInternal();
      _errorMessage = _friendlyError(e, isEnglish: isEn);
      _setState(AssistantVisualState.error);
    }
  }

  /// Stops microphone, closes WebSocket, and flushes speaker immediately.
  Future<void> stopSession() async {
    _speakingIdleTimer?.cancel();
    await _teardownInternal();
    _audioLevel = 0.0;
    _errorMessage = null;
    _setState(AssistantVisualState.ready);
  }

  /// Lets the user interrupt the assistant mid-sentence at any time.
  Future<void> interruptAssistant() async {
    _speakingIdleTimer?.cancel();
    await _audio.flushPlayback();
    _audioLevel = 0.0;
    if (isSessionActive) {
      _setState(AssistantVisualState.listening);
    }
  }

  /// Asks Gemini Live to repeat its last spoken reply clearly.
  Future<void> repeatLastReply() async {
    if (!canRepeatLastReply || _client == null) return;
    await _audio.flushPlayback();
    _setState(AssistantVisualState.thinking);
    final isEn = FFAppState().isEnglish;
    _client!.sendTextTurn(
      isEn
          ? 'Please repeat your last answer clearly and briefly.'
          : 'ممكن تعيد آخر رد قولته بوضوح وباختصار؟',
    );
  }

  /// Keyboard fallback: sends a typed message over the active Live session
  /// (starting the session automatically if needed).
  Future<void> sendTextMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    if (!isSessionActive) {
      // Typing must work without a microphone (accessibility).
      await startSession(withMic: false);
      if (!isSessionActive) {
        // No live session (limit reached, network, service down): answer
        // with the text assistant instead of leaving the user stuck.
        await _answerWithTextAssistant(trimmed);
        return;
      }
    }

    await _audio.flushPlayback();
    _appendMessage(isUser: true, text: trimmed, isStreaming: false);
    _setState(AssistantVisualState.thinking);
    _client?.sendTextTurn(trimmed);
  }

  Future<void> _answerWithTextAssistant(String text) async {
    final isEn = FFAppState().isEnglish;
    _errorMessage = null;
    final history = _messages
        .where((m) => !m.isStreaming && m.text.trim().isNotEmpty)
        .map((m) => {'role': m.isUser ? 'user' : 'model', 'text': m.text})
        .toList();
    _appendMessage(isUser: true, text: text, isStreaming: false);
    _setState(AssistantVisualState.thinking);

    final reply = await _textAssistant(
      text,
      isEnglish: isEn,
      history: history.length > 8 ? history.sublist(history.length - 8) : history,
    );
    if (_disposed) return;
    final answer = reply ??
        (isEn
            ? "The assistant can't answer right now. You can still search places on the map or in the places list."
            : 'المساعد مش قادر يرد دلوقتي. تقدر تدوّر على الأماكن من الخريطة أو من قائمة الأماكن.');
    _appendMessage(isUser: false, text: answer, isStreaming: false);
    // Typed answers have no audio: read them out for screen reader users.
    _announce(answer, isEnglish: isEn);
    _setState(AssistantVisualState.ready);
  }

  Future<void> toggleMicMute() async {
    _micMuted = !_micMuted;
    if (_micMuted) {
      await _audio.stopMicCapture();
      _audioLevel = 0.0;
    } else if (isSessionActive) {
      await _startMic();
    }
    notifyListeners();
  }

  Future<void> toggleSpeakerMute() async {
    _speakerMuted = !_speakerMuted;
    if (_speakerMuted) {
      await _audio.flushPlayback();
    }
    notifyListeners();
  }

  /// Commits a user-reviewed write/create/sensitive action after explicit tap.
  Future<void> confirmPendingAction() async {
    final pending = _pendingConfirmation;
    if (pending == null || _committingConfirmation) return;

    _committingConfirmation = true;
    notifyListeners();

    final isEn = FFAppState().isEnglish;
    final res = await _dispatcher.commitConfirmation(pending);

    _committingConfirmation = false;
    _pendingConfirmation = null;
    _appendMessage(
      isUser: false,
      text: isEn ? res.messageEn : res.messageAr,
      isStreaming: false,
    );
    notifyListeners();

    if (_client?.isSetupComplete == true) {
      _client!.sendTextTurn(
        res.success
            ? (isEn
                ? 'System update: the user confirmed "${pending.toolName}" and it succeeded. Briefly acknowledge warmly.'
                : 'تحديث من النظام: المستخدم ضغط تأكيد وتم تنفيذ «${pending.titleAr}» بنجاح. طمّنه بجملة مصرية قصيرة.')
            : (isEn
                ? 'System update: saving "${pending.toolName}" failed. Apologize briefly and offer to try again.'
                : 'تحديث من النظام: فشل حفظ «${pending.titleAr}» بسبب الاتصال. اعتذرله بجملة قصيرة واعرض نحاول تاني.'),
      );
    }
  }

  /// Cancels a pending write action without touching Firestore.
  void cancelPendingAction() {
    final pending = _pendingConfirmation;
    if (pending == null) return;
    _pendingConfirmation = null;
    final isEn = FFAppState().isEnglish;
    _appendMessage(
      isUser: false,
      text: isEn ? 'Action cancelled. Nothing was changed.' : 'تم الإلغاء، محفظناش أي حاجة.',
      isStreaming: false,
    );
    notifyListeners();

    if (_client?.isSetupComplete == true) {
      _client!.sendTextTurn(
        isEn
            ? 'System update: the user cancelled "${pending.toolName}". Acknowledge briefly.'
            : 'تحديث من النظام: المستخدم لغى «${pending.titleAr}». أكدله بجملة قصيرة إننا محفظناش حاجة.',
      );
    }
  }

  void clearConversation() {
    _messages.clear();
    _pendingConfirmation = null;
    _lastAssistantTranscript = '';
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // Internal WebSocket & Audio Handlers
  // ---------------------------------------------------------------------------

  Future<void> _startMic() async {
    await _audio.startMicCapture(
      onAudioChunk: (chunk) {
        if (!_micMuted) {
          _client?.sendAudioChunk(chunk);
        }
      },
      onMicLevel: (level) {
        if (_state == AssistantVisualState.listening) {
          _audioLevel = level;
          notifyListeners();
        }
      },
    );
  }

  void _handleIncomingAudio(Uint8List pcm24kBytes) {
    if (_disposed) return;
    _setState(AssistantVisualState.speaking);
    _audioLevel = DeviceLiveAudioService.estimatePcm16Level(pcm24kBytes);
    if (!_speakerMuted) {
      unawaited(_audio.playPcm24k(pcm24kBytes));
    }
    _speakingIdleTimer?.cancel();
    _speakingIdleTimer = Timer(const Duration(milliseconds: 900), () {
      if (!_disposed && _state == AssistantVisualState.speaking) {
        _audioLevel = 0.0;
        _setState(AssistantVisualState.listening);
      }
    });
    notifyListeners();
  }

  void _handleInputTranscript(String delta) {
    if (_disposed || delta.trim().isEmpty) return;
    if (_messages.isNotEmpty && _messages.last.isUser && _messages.last.isStreaming) {
      final prev = _messages.last;
      _messages[_messages.length - 1] = prev.copyWith(text: prev.text + delta);
    } else {
      _appendMessage(isUser: true, text: delta, isStreaming: true);
    }
    notifyListeners();
  }

  void _handleOutputTranscript(String delta) {
    if (_disposed || delta.trim().isEmpty) return;
    if (_messages.isNotEmpty && !_messages.last.isUser && _messages.last.isStreaming) {
      final prev = _messages.last;
      final updated = prev.text + delta;
      _messages[_messages.length - 1] = prev.copyWith(text: updated);
      _lastAssistantTranscript = updated.trim();
    } else {
      _appendMessage(isUser: false, text: delta, isStreaming: true);
      _lastAssistantTranscript = delta.trim();
    }
    notifyListeners();
  }

  void _handleServerInterrupted() {
    if (_disposed) return;
    _speakingIdleTimer?.cancel();
    unawaited(_audio.flushPlayback());
    _finalizeStreamingMessages();
    _audioLevel = 0.0;
    _setState(AssistantVisualState.listening);
  }

  void _handleTurnComplete() {
    if (_disposed) return;
    _finalizeStreamingMessages();
    // With the speaker muted the reply is only on screen: announce it.
    if (_speakerMuted && _messages.isNotEmpty && !_messages.last.isUser) {
      _announce(_messages.last.text, isEnglish: FFAppState().isEnglish);
    }
    if (_state != AssistantVisualState.speaking) {
      _audioLevel = 0.0;
      _setState(AssistantVisualState.listening);
    }
  }

  Future<void> _handleToolCalls(List<LiveToolCall> calls) async {
    if (_disposed || _session == null) return;
    _finalizeStreamingMessages();
    _setState(AssistantVisualState.thinking);

    for (final call in calls) {
      final outcome = await _dispatcher.dispatch(
        call,
        session: _session!,
        context: _boundContext,
      );
      if (_disposed) return;

      if (outcome.places.isNotEmpty) {
        _attachPlacesToFeed(outcome.places);
      }
      if (outcome.pendingConfirmation != null) {
        _pendingConfirmation = outcome.pendingConfirmation;
        notifyListeners();
      }

      _client?.sendToolResponse(
        id: call.id,
        name: call.name,
        response: outcome.toolResponse,
      );
    }
  }

  void _attachPlacesToFeed(List<AssistantPlaceItem> places) {
    final isEn = FFAppState().isEnglish;
    _messages.add(
      AssistantMessage(
        id: 'm_${++_msgSeq}',
        isUser: false,
        text: isEn
            ? 'Found ${places.length} accessible place(s):'
            : 'دي أقرب الأماكن المتاحة على وان واي:',
        timestamp: DateTime.now(),
        places: places,
        isStreaming: false,
      ),
    );
    notifyListeners();
  }

  void _appendMessage({
    required bool isUser,
    required String text,
    required bool isStreaming,
  }) {
    _finalizeStreamingMessages(onlyOppositeOf: isUser);
    _messages.add(
      AssistantMessage(
        id: 'm_${++_msgSeq}',
        isUser: isUser,
        text: text,
        timestamp: DateTime.now(),
        isStreaming: isStreaming,
      ),
    );
  }

  void _finalizeStreamingMessages({bool? onlyOppositeOf}) {
    for (int i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if (!m.isStreaming) continue;
      if (onlyOppositeOf != null && m.isUser == onlyOppositeOf) continue;
      _messages[i] = m.copyWith(isStreaming: false);
    }
  }

  void _handleConnectionLoss(String? message) {
    unawaited(_teardownInternal());
    _audioLevel = 0.0;
    if (message != null) {
      _errorMessage = message;
      _setState(AssistantVisualState.error);
    } else {
      _setState(AssistantVisualState.ready);
    }
  }

  Future<void> _teardownInternal() async {
    await _audio.stopMicCapture();
    await _audio.flushPlayback();
    await _client?.disconnect();
    _client = null;
  }

  void _setState(AssistantVisualState next) {
    if (_state == next) return;
    _state = next;
    if (!_disposed) notifyListeners();
  }

  String _friendlyError(Object e, {required bool isEnglish}) {
    final raw = e.toString().toLowerCase();
    if (raw.contains('unauthenticated') || raw.contains('permission-denied')) {
      return isEnglish
          ? 'Please sign in with your account to start the live voice assistant.'
          : 'يرجى تسجيل الدخول بحسابك الأول عشان تبدأ المحادثة الصوتية المباشرة.';
    }
    if (raw.contains('resource-exhausted')) {
      return isEnglish
          ? 'You reached today\'s live voice limit. Please try again tomorrow.'
          : 'وصلت للحد اليومي للمحادثة الصوتية النهاردة. جرّب تاني بكرة.';
    }
    if (raw.contains('failed-precondition') || raw.contains('gemini_api_key')) {
      return isEnglish
          ? 'Live voice service is being configured on the server.'
          : 'خدمة المساعد الصوتي المباشر محتاجة تفعيل مفتاح Gemini على السيرفر.';
    }
    return isEnglish
        ? 'Could not connect right now. Check your internet and tap the mic to try again.'
        : 'مش عارف أتصل دلوقتي. اتأكد من النت واضغط على المايك وجرب تاني.';
  }

  @override
  void dispose() {
    _disposed = true;
    _speakingIdleTimer?.cancel();
    unawaited(_client?.disconnect());
    unawaited(_audio.dispose());
    super.dispose();
  }
}
