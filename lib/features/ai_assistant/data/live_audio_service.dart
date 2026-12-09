import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart' hide IosAudioCategory;

/// Abstract audio I/O contract so [AssistantController] can be fully unit tested
/// without touching hardware microphone or speaker plugins.
abstract class LiveAudioTransport {
  Future<bool> ensureMicPermission();
  Future<void> initPlayback();
  Future<void> startMicCapture({
    required void Function(Uint8List pcm16kChunk) onAudioChunk,
    void Function(double level)? onMicLevel,
  });
  Future<void> stopMicCapture();
  Future<void> playPcm24k(Uint8List pcmBytes);
  Future<void> flushPlayback();
  Future<void> dispose();
}

/// Real device audio transport:
/// - Captures 16 kHz mono 16-bit PCM with hardware Echo Cancellation (AEC),
///   Noise Suppression, and Auto Gain so the mic does not self-interrupt.
/// - Streams 24 kHz mono 16-bit PCM directly to the speaker via
///   [FlutterPcmSound] with sub-100ms latency and instant barge-in flush.
class DeviceLiveAudioService implements LiveAudioTransport {
  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSubscription;
  bool _playbackReady = false;
  bool _disposed = false;

  static const int inputSampleRate = 16000;
  static const int outputSampleRate = 24000;

  @override
  Future<bool> ensureMicPermission() async {
    if (kIsWeb) {
      return _recorder.hasPermission();
    }
    final status = await Permission.microphone.request();
    if (status.isGranted) return true;
    return _recorder.hasPermission();
  }

  @override
  Future<void> initPlayback() async {
    if (kIsWeb || _playbackReady || _disposed) return;
    try {
      await FlutterPcmSound.setLogLevel(LogLevel.none);
      await FlutterPcmSound.setup(
        sampleRate: outputSampleRate,
        channelCount: 1,
        iosAudioCategory: IosAudioCategory.playAndRecord,
      );
      _playbackReady = true;
    } catch (e) {
      debugPrint('LiveAudioService.initPlayback failed: $e');
      _playbackReady = false;
    }
  }

  @override
  Future<void> startMicCapture({
    required void Function(Uint8List pcm16kChunk) onAudioChunk,
    void Function(double level)? onMicLevel,
  }) async {
    if (_disposed) return;
    await stopMicCapture();

    final permitted = await ensureMicPermission();
    if (!permitted) {
      throw StateError('Microphone permission denied');
    }

    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: inputSampleRate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
        androidConfig: AndroidRecordConfig(
          audioSource: AndroidAudioSource.voiceCommunication,
          audioManagerMode: AudioManagerMode.modeInCommunication,
          speakerphone: true,
        ),
      ),
    );

    _micSubscription = stream.listen(
      (Uint8List chunk) {
        if (_disposed || chunk.isEmpty) return;
        onAudioChunk(chunk);
        if (onMicLevel != null) {
          onMicLevel(estimatePcm16Level(chunk));
        }
      },
      onError: (Object e) {
        debugPrint('LiveAudioService mic stream error: $e');
      },
    );
  }

  @override
  Future<void> stopMicCapture() async {
    await _micSubscription?.cancel();
    _micSubscription = null;
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (e) {
      debugPrint('LiveAudioService stopMicCapture error: $e');
    }
  }

  @override
  Future<void> playPcm24k(Uint8List pcmBytes) async {
    if (kIsWeb || _disposed || pcmBytes.lengthInBytes < 2) return;
    if (!_playbackReady) {
      await initPlayback();
    }
    if (!_playbackReady) return;

    try {
      // Copy into an even-length aligned ByteData buffer to avoid alignment
      // issues from arbitrary base64 chunks.
      final evenLen = pcmBytes.lengthInBytes - (pcmBytes.lengthInBytes % 2);
      if (evenLen <= 0) return;
      final aligned = Uint8List(evenLen)..setRange(0, evenLen, pcmBytes);
      final pcmArray = PcmArrayInt16(bytes: aligned.buffer.asByteData());
      await FlutterPcmSound.feed(pcmArray);
    } catch (e) {
      debugPrint('LiveAudioService playPcm24k error: $e');
    }
  }

  @override
  Future<void> flushPlayback() async {
    if (kIsWeb || _disposed || !_playbackReady) return;
    try {
      await FlutterPcmSound.release();
      _playbackReady = false;
      await initPlayback();
    } catch (e) {
      debugPrint('LiveAudioService flushPlayback error: $e');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopMicCapture();
    try {
      await _recorder.dispose();
    } catch (_) {}
    if (!kIsWeb && _playbackReady) {
      try {
        await FlutterPcmSound.release();
      } catch (_) {}
      _playbackReady = false;
    }
  }

  /// Estimates normalized RMS amplitude (`0.0` .. `1.0`) for UI visualization.
  static double estimatePcm16Level(Uint8List pcmBytes) {
    final sampleCount = pcmBytes.lengthInBytes ~/ 2;
    if (sampleCount == 0) return 0.0;
    final view = ByteData.sublistView(pcmBytes);
    double sumSquares = 0;
    // Stride by 4 samples for fast low-CPU estimation.
    int counted = 0;
    for (int i = 0; i < sampleCount; i += 4) {
      final sample = view.getInt16(i * 2, Endian.little) / 32768.0;
      sumSquares += sample * sample;
      counted++;
    }
    if (counted == 0) return 0.0;
    final rms = math.sqrt(sumSquares / counted);
    return (rms * 3.5).clamp(0.0, 1.0);
  }
}
