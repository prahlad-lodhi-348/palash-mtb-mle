import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'indic_tokenizer.dart';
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

  static const _selfCheckCases = [
    ('बैठ जाओ', [8, 29925, 12387, 8344, 2]),
    (
      'आज हम पानी के बारे में पढ़ेंगे',
      [8, 29925, 772, 293, 1550, 12, 445, 19, 7944, 3692, 2]
    ),
  ];

  Future<void> warmUp() async {
    try {
      await _ensureOnnxReady();
    } catch (e) {
      debugPrint('ONNX warm-up failed: $e');
    }
  }

  Future<void> _ensureOnnxReady() => _ready ??= _load().catchError((Object e) {
        _ready = null; // allow retry
        throw e;
      });

  Future<void> _load() async {
    final sw = Stopwatch()..start();
    final base = await getExternalStorageDirectory();
    final root = base!.path;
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
    final dictResult = await _dict.translateHindiToSanthali(hindi);
    if (dictResult.isFullyTranslated) return dictResult;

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
