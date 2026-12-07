import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

/// One-shot speech-to-text used by the floating microphone and the voice
/// flows: listen once, return what was said.
///
/// speech_to_text is a process-wide singleton, so this borrows its error and
/// status listeners while it listens and puts the previous ones back after.
class DictationService {
  DictationService._();
  static final DictationService instance = DictationService._();

  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _ready = false;
  String? _arabicLocale;
  String? _englishLocale;
  Completer<String?>? _pending;
  String _lastWords = '';

  bool get isListening => _pending != null && !_pending!.isCompleted;

  Future<bool> _ensureReady() async {
    if (_ready) return true;
    try {
      _ready = await _speech.initialize();
      if (_ready) {
        final locales = await _speech.locales();
        String? pick(List<String> preferred, String prefix) {
          for (final want in preferred) {
            for (final l in locales) {
              if (l.localeId.toLowerCase().replaceAll('_', '-') == want) {
                return l.localeId;
              }
            }
          }
          for (final l in locales) {
            if (l.localeId.toLowerCase().startsWith(prefix)) return l.localeId;
          }
          return null;
        }

        _arabicLocale = pick(const ['ar-eg', 'ar-sa', 'ar'], 'ar');
        _englishLocale = pick(const ['en-us', 'en-gb'], 'en');
      }
    } catch (e) {
      debugPrint('Dictation init failed: $e');
      _ready = false;
    }
    return _ready;
  }

  /// Listens until the person stops talking and returns the words, or null
  /// when nothing was understood, the microphone is unavailable, or [stop]
  /// was called. [onPartial] receives the words while they are spoken.
  Future<String?> listenOnce({
    required bool english,
    void Function(String words)? onPartial,
    Duration pauseFor = const Duration(seconds: 4),
  }) async {
    if (isListening) await stop();
    if (!await _ensureReady()) return null;

    final completer = Completer<String?>();
    _pending = completer;
    final previousError = _speech.errorListener;
    final previousStatus = _speech.statusListener;
    _lastWords = '';

    void finish() {
      if (completer.isCompleted) return;
      final text = _lastWords.trim();
      completer.complete(text.isEmpty ? null : text);
    }

    _speech.errorListener = (_) => finish();
    _speech.statusListener = (status) {
      if (status == 'done' || status == 'notListening') {
        // Give the final result a moment to arrive before giving up.
        Future<void>.delayed(const Duration(milliseconds: 400), finish);
      }
    };

    try {
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: english ? _englishLocale : _arabicLocale,
          listenFor: const Duration(seconds: 45),
          pauseFor: pauseFor,
          partialResults: true,
          cancelOnError: true,
          listenMode: stt.ListenMode.dictation,
        ),
        onResult: (result) {
          _lastWords = result.recognizedWords;
          onPartial?.call(_lastWords);
          if (result.finalResult) finish();
        },
      );
    } catch (e) {
      debugPrint('Dictation listen failed: $e');
      finish();
    }

    final text = await completer.future.timeout(
      const Duration(seconds: 50),
      onTimeout: () => _lastWords.trim().isEmpty ? null : _lastWords.trim(),
    );
    _speech.errorListener = previousError;
    _speech.statusListener = previousStatus;
    if (identical(_pending, completer)) _pending = null;
    return text;
  }

  /// Stops listening; whatever was already said is kept and returned by
  /// [listenOnce].
  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
    final pending = _pending;
    if (pending != null && !pending.isCompleted) {
      final text = _lastWords.trim();
      pending.complete(text.isEmpty ? null : text);
    }
    _pending = null;
  }
}
