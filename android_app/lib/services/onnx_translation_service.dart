import 'package:flutter/foundation.dart';
import 'indic_tokenizer.dart';
import 'feedback_store.dart';
import 'model_manager.dart';
import 'onnx_seq2seq.dart';
import 'translation_service.dart';

/// Dictionary-first, ONNX-fallback translator (singleton so models load once).
class HybridTranslationService implements TranslationService {
  HybridTranslationService._();
  static final HybridTranslationService instance = HybridTranslationService._();
  factory HybridTranslationService() => instance;

  final StubTranslationService _dict = StubTranslationService();
  IndicTokenizer? _tok;
  OnnxSeq2Seq? _onnx;
  Future<void>? _ready;
  Future<void>? _warm;

  static const _selfCheckCases = [
    ('बैठ जाओ', [8, 29925, 12387, 8344, 2]),
    (
      'आज हम पानी के बारे में पढ़ेंगे',
      [8, 29925, 772, 293, 1550, 12, 445, 19, 7944, 3692, 2]
    ),
  ];

  /// Download (if needed) and load the models. Safe to call many times.
  Future<void> warmUp() => _warm ??= _doWarmUp().then((ok) {
        if (!ok) _warm = null; // allow Retry
      });

  Future<bool> _doWarmUp() async {
    final mm = ModelManager.instance;
    try {
      await mm.ensure();
    } catch (e) {
      debugPrint('model download failed: $e');
      return false; // ModelManager already published the error state
    }
    try {
      mm.setLoading();
      await _ensureOnnxReady();
      mm.setReady();
      return true;
    } catch (e) {
      debugPrint('model load failed: $e');
      mm.setError('$e');
      return false;
    }
  }

  Future<void> _ensureOnnxReady() => _ready ??= _load().catchError((Object e) {
        _ready = null;
        throw e;
      });

  Future<void> _load() async {
    final sw = Stopwatch()..start();
    final root = await ModelManager.instance.rootDir();
    _tok = await IndicTokenizer.load('$root/tokenizer_assets');
    debugPrint('timing: tokenizer load ${sw.elapsedMilliseconds} ms');
    sw.reset();
    final onnx = OnnxSeq2Seq(modelDir: '$root/onnx_int8');
    await onnx.load();
    _onnx = onnx;
    debugPrint('timing: onnx sessions load ${sw.elapsedMilliseconds} ms');

    for (final c in _selfCheckCases) {
      final got = _tok!.encode(c.$1);
      debugPrint(listEquals(got, c.$2)
          ? 'tokenizer self-check OK: ${c.$1}'
          : 'tokenizer self-check MISMATCH for "${c.$1}": expected ${c.$2} got $got');
    }
  }

  @override
  Future<TranslationResult> translateHindiToSanthali(String hindi) async {
    // A native speaker's review beats both the dictionary and the AI.
    final fb = FeedbackStore.instance;
    final reviewed = fb.correctionFor(hindi);
    if (reviewed != null) {
      return TranslationResult(
        reviewed,
        1.0,
        transliteration: '',
        unknownWords: const [],
        isFullPhraseMatch: true,
        source: 'reviewed',
      );
    }
    if (fb.isRejected(hindi)) return TranslationResult('', 0.0);
    final dictResult = await _dict.translateHindiToSanthali(hindi);
    if (dictResult.isFullyTranslated) return dictResult;
    // Models still downloading: dictionary-only answer, no waiting.
    if (!ModelManager.instance.isComplete) return dictResult;
    // 1-2 word fragments make the model hallucinate: dictionary only.
    if (hindi.trim().split(RegExp(r'\s+')).length < 3) return dictResult;

    try {
      final sw = Stopwatch()..start();
      await _ensureOnnxReady();
      final readyMs = sw.elapsedMilliseconds;

      final ids = _tok!.encode(hindi);
      final encMs = sw.elapsedMilliseconds;

      final maxNew = (ids.length * 2 + 6).clamp(12, 40).toInt();
      final out = await _onnx!.generate(ids, maxNewTokens: maxNew);
      final genMs = sw.elapsedMilliseconds;

      // No EOS before the token limit = the decoder looped; discard it.
      if (out.isEmpty || out.last != 2) {
        debugPrint('ONNX output discarded (no EOS, ${out.length} tokens): "$hindi"');
        return dictResult;
      }

      final translated = _tok!.decode(out);
      debugPrint('timing: wait-ready ${readyMs}ms, encode ${encMs - readyMs}ms, '
          'generate ${genMs - encMs}ms (${out.length} tokens), '
          'total ${sw.elapsedMilliseconds}ms');

      if (translated.isEmpty) return dictResult;

      return TranslationResult(
        translated,
        0.3,
        transliteration: '',
        unknownWords: const [],
        isFullPhraseMatch: false,
        source: 'onnx',
      );
    } catch (e, st) {
      debugPrint('ONNX fallback failed: $e\n$st');
      return dictResult;
    }
  }
}
