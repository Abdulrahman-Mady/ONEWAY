import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:web_socket_channel/web_socket_channel.dart';

/// Parsed function call requested by Gemini Live during a realtime voice turn.
class LiveToolCall {
  const LiveToolCall({
    required this.id,
    required this.name,
    required this.args,
  });

  final String id;
  final String name;
  final Map<String, dynamic> args;
}

/// Low-level Gemini Live API WebSocket client (`BidiGenerateContentConstrained`).
///
/// Handles:
/// - Handshake setup frame (`setup` -> `setupComplete`)
/// - Bidirectional PCM 16kHz audio streaming (`realtimeInput.mediaChunks`)
/// - Text turns (`clientContent`) for typing fallback & repeat requests
/// - Incoming PCM 24kHz audio playback chunks (`modelTurn.parts[].inlineData`)
/// - Input & output live speech transcripts
/// - Barge-in (`serverContent.interrupted`)
/// - Function calling (`toolCall` -> `toolResponse`)
class GeminiLiveClient {
  GeminiLiveClient({
    this.channelFactory,
    this.onSetupComplete,
    this.onAudioChunk,
    this.onInputTranscript,
    this.onOutputTranscript,
    this.onInterrupted,
    this.onTurnComplete,
    this.onToolCalls,
    this.onError,
    this.onDisconnected,
  });

  final WebSocketChannel Function(Uri uri)? channelFactory;
  final void Function()? onSetupComplete;
  final void Function(Uint8List pcm24kBytes)? onAudioChunk;
  final void Function(String text)? onInputTranscript;
  final void Function(String text)? onOutputTranscript;
  final void Function()? onInterrupted;
  final void Function()? onTurnComplete;
  final void Function(List<LiveToolCall> calls)? onToolCalls;
  final void Function(Object error)? onError;
  final void Function()? onDisconnected;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  bool _connected = false;
  bool _setupComplete = false;

  bool get isConnected => _connected;
  bool get isSetupComplete => _setupComplete;

  Future<void> connect({
    required String wsUrl,
    required Map<String, dynamic> setupMessage,
  }) async {
    await disconnect();

    final uri = Uri.parse(wsUrl);
    final channel = channelFactory != null
        ? channelFactory!(uri)
        : WebSocketChannel.connect(uri);
    _channel = channel;

    await channel.ready;
    _connected = true;

    _subscription = channel.stream.listen(
      _handleRawMessage,
      onError: (Object error) {
        _connected = false;
        _setupComplete = false;
        onError?.call(error);
      },
      onDone: () {
        final wasConnected = _connected;
        _connected = false;
        _setupComplete = false;
        if (wasConnected) {
          onDisconnected?.call();
        }
      },
      cancelOnError: false,
    );

    _sendJson(setupMessage);
  }

  /// Streams a 16 kHz mono 16-bit PCM microphone chunk to Gemini Live.
  void sendAudioChunk(Uint8List pcm16kChunk) {
    if (!_connected || !_setupComplete || pcm16kChunk.isEmpty) return;
    _sendJson({
      'realtimeInput': {
        'mediaChunks': [
          {
            'mimeType': 'audio/pcm;rate=16000',
            'data': base64Encode(pcm16kChunk),
          },
        ],
      },
    });
  }

  /// Sends a text turn over the active Live session (used for keyboard fallback
  /// or asking the model to repeat its last answer).
  void sendTextTurn(String text) {
    final trimmed = text.trim();
    if (!_connected || !_setupComplete || trimmed.isEmpty) return;
    _sendJson({
      'clientContent': {
        'turns': [
          {
            'role': 'user',
            'parts': [
              {'text': trimmed},
            ],
          },
        ],
        'turnComplete': true,
      },
    });
  }

  /// Sends the structured result of one executed tool call back to Gemini Live.
  void sendToolResponse({
    required String id,
    required String name,
    required Map<String, dynamic> response,
  }) {
    if (!_connected) return;
    _sendJson({
      'toolResponse': {
        'functionResponses': [
          {
            'id': id,
            'name': name,
            'response': response,
          },
        ],
      },
    });
  }

  Future<void> disconnect() async {
    _connected = false;
    _setupComplete = false;
    await _subscription?.cancel();
    _subscription = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (e) {
      debugPrint('GeminiLiveClient._sendJson error: $e');
      onError?.call(e);
    }
  }

  void _handleRawMessage(dynamic raw) {
    try {
      final String text;
      if (raw is String) {
        text = raw;
      } else if (raw is List<int>) {
        text = utf8.decode(raw, allowMalformed: true);
      } else {
        return;
      }

      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) return;

      if (decoded.containsKey('setupComplete')) {
        _setupComplete = true;
        onSetupComplete?.call();
        return;
      }

      final serverContent = decoded['serverContent'];
      if (serverContent is Map<String, dynamic>) {
        if (serverContent['interrupted'] == true) {
          onInterrupted?.call();
        }

        final inputTx = serverContent['inputTranscription'];
        if (inputTx is Map && inputTx['text'] is String) {
          final t = (inputTx['text'] as String);
          if (t.isNotEmpty) onInputTranscript?.call(t);
        }

        final outputTx = serverContent['outputTranscription'];
        if (outputTx is Map && outputTx['text'] is String) {
          final t = (outputTx['text'] as String);
          if (t.isNotEmpty) onOutputTranscript?.call(t);
        }

        final modelTurn = serverContent['modelTurn'];
        if (modelTurn is Map && modelTurn['parts'] is List) {
          for (final part in modelTurn['parts'] as List) {
            if (part is! Map) continue;
            final inlineData = part['inlineData'];
            if (inlineData is Map && inlineData['data'] is String) {
              final mime = (inlineData['mimeType'] as String? ?? '').toLowerCase();
              if (mime.isEmpty || mime.startsWith('audio/')) {
                final bytes = base64Decode(inlineData['data'] as String);
                onAudioChunk?.call(bytes);
              }
            }
          }
        }

        if (serverContent['turnComplete'] == true) {
          onTurnComplete?.call();
        }
      }

      final toolCall = decoded['toolCall'];
      if (toolCall is Map && toolCall['functionCalls'] is List) {
        final calls = <LiveToolCall>[];
        for (final item in toolCall['functionCalls'] as List) {
          if (item is! Map) continue;
          final id = (item['id'] as String? ?? '').trim();
          final name = (item['name'] as String? ?? '').trim();
          final args = item['args'] is Map
              ? Map<String, dynamic>.from(item['args'] as Map)
              : <String, dynamic>{};
          if (name.isNotEmpty) {
            calls.add(LiveToolCall(id: id, name: name, args: args));
          }
        }
        if (calls.isNotEmpty) {
          onToolCalls?.call(calls);
        }
      }
    } catch (e) {
      debugPrint('GeminiLiveClient parse error: $e');
    }
  }
}
