import 'dart:async';
import 'dart:convert';
import 'package:permission_handler/permission_handler.dart';
import 'package:vosk_flutter/vosk_flutter.dart';
import 'stt_service.dart';

Future<bool> requestMicPermission() async {
  final status = await Permission.microphone.request();
  return status.isGranted;
}

class VoskSttService implements SttService {
  final String modelAssetPath;
  final int sampleRate;

  VoskSttService({required this.modelAssetPath, this.sampleRate = 16000});

  // Static on purpose: the native plugin allows only ONE SpeechService per
  // process, and every page rebuild creates a new VoskSttService object.
  static SpeechService? _speechService;
  static Future<void>? _initFuture;
  static bool _busy = false;
  static bool _continuous = false;
  static StreamSubscription<String>? _resultSub;
  static StreamSubscription<String>? _partialSub;

  bool get isContinuous => _continuous;

  Future<void> init() {
    return _initFuture ??= _doInit().catchError((Object e) {
      _initFuture = null; // allow a retry after a failure
      throw e;
    });
  }

  Future<void> _doInit() async {
    final vosk = VoskFlutterPlugin.instance();
    final modelPath = await ModelLoader().loadFromAssets(modelAssetPath);
    final model = await vosk.createModel(modelPath);
    final recognizer =
        await vosk.createRecognizer(model: model, sampleRate: sampleRate);
    _speechService = await vosk.initSpeechService(recognizer);
  }

  @override
  Future<String> listenOnce() async {
    if (_busy || _continuous) return '';
    _busy = true;
    try {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) throw Exception('Microphone permission denied');
      await init();

      final service = _speechService!;
      final completer = Completer<String>();
      final sub = service.onResult().listen((json) {
        final text = _extractText(json);
        if (text.isNotEmpty && !completer.isCompleted) completer.complete(text);
      });

      await service.start();
      // Return as soon as Vosk detects the end of the utterance (silence),
      // with an 8s safety timeout instead of a fixed wait.
      await completer.future
          .timeout(const Duration(seconds: 8), onTimeout: () => '');
      await service.stop();
      if (!completer.isCompleted) {
        await Future.delayed(const Duration(milliseconds: 300));
      }
      await sub.cancel();

      return completer.isCompleted ? await completer.future : '';
    } finally {
      _busy = false;
    }
  }

  /// Keeps the mic open. [onFinal] gets each finished utterance,
  /// [onPartial] gets live text while the person is still speaking.
  Future<void> startContinuous({
    required void Function(String text) onFinal,
    void Function(String text)? onPartial,
  }) async {
    if (_busy || _continuous) return;
    final mic = await Permission.microphone.request();
    if (!mic.isGranted) throw Exception('Microphone permission denied');
    await init();

    final service = _speechService!;
    await _cancelSubs();
    _resultSub = service.onResult().listen((json) {
      final t = _extractText(json);
      if (t.isNotEmpty) onFinal(t);
    });
    _partialSub = service.onPartial().listen((json) {
      onPartial?.call(_extractPartial(json));
    });
    await service.start();
    _continuous = true;
  }

  Future<void> stopContinuous() async {
    if (!_continuous) return;
    _continuous = false;
    try {
      await _speechService?.stop();
    } catch (_) {}
    await _cancelSubs();
  }

  /// Mute the mic (while the phone is speaking, or when the user pauses).
  Future<void> pause() async {
    if (!_continuous) return;
    try {
      await _speechService?.setPause(paused: true);
    } catch (_) {}
  }

  Future<void> resume() async {
    if (!_continuous) return;
    try {
      await _speechService?.setPause(paused: false);
    } catch (_) {}
  }

  static Future<void> _cancelSubs() async {
    await _resultSub?.cancel();
    await _partialSub?.cancel();
    _resultSub = null;
    _partialSub = null;
  }

  String _extractText(String resultJson) {
    try {
      final parsed = jsonDecode(resultJson);
      return (parsed['text'] as String?)?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  String _extractPartial(String json) {
    try {
      final parsed = jsonDecode(json);
      return (parsed['partial'] as String?)?.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<void> dispose() async {} // shared for the whole process lifetime
}
