import 'dart:async';
import 'package:flutter/material.dart';
import 'onnx_test_page.dart';
import 'tokenizer_test_page.dart';
import 'services/onnx_translation_service.dart';
import 'services/tts_service.dart';
import 'services/vosk_stt_service.dart';

class _Segment {
  final String hindi;
  final int epoch; // speech generation this sentence belongs to
  String santhali = '';
  String transliteration = '';
  String source = 'dict';
  bool pending = true;
  _Segment(this.hindi, this.epoch);
}

class IntegrationDemoPage extends StatefulWidget {
  const IntegrationDemoPage({super.key});

  @override
  State<IntegrationDemoPage> createState() => _IntegrationDemoPageState();
}

class _IntegrationDemoPageState extends State<IntegrationDemoPage> {
  /// false = only dictionary-verified sentences are spoken aloud.
  static const _speakAiOutput = true;

  final _stt = VoskSttService(
      modelAssetPath: 'assets/models/vosk-model-small-hi-0.22.zip');
  final _tts = HindiTtsService();
  final _translator = HybridTranslationService.instance;
  final _typed = TextEditingController();
  final _segments = <_Segment>[]; // newest first

  String _partial = '';
  bool _modelsReady = false;
  bool _listening = false;
  bool _starting = false;
  bool _paused = false;
  bool _speaking = false;
  bool _autoSpeak = true;
  int _speechEpoch = 0; // bumped on Pause/Stop to drop queued speech

  // Translation and speech each run one-at-a-time, in order.
  Future<void> _translateQueue = Future.value();
  Future<void> _speakQueue = Future.value();

  @override
  void initState() {
    super.initState();
    // Load heavy models in the background so the first tap isn't slow.
    HybridTranslationService.instance.warmUp().whenComplete(() {
      if (mounted) setState(() => _modelsReady = true);
    });
    _stt.init().catchError((_) {});
  }

  @override
  void dispose() {
    _speechEpoch++;
    _tts.stop();
    _stt.stopContinuous();
    _typed.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _silence() async {
    _speechEpoch++;
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> _toggleListening() async {
    if (_starting) return;
    if (_listening) {
      await _silence();
      await _stt.stopContinuous();
      if (mounted) {
        setState(() {
          _listening = false;
          _paused = false;
          _partial = '';
        });
      }
      return;
    }
    setState(() => _starting = true);
    try {
      await _stt.startContinuous(
        onFinal: _onFinal,
        onPartial: (t) {
          if (mounted && !_paused) setState(() => _partial = t);
        },
      );
      if (mounted) setState(() => _listening = true);
    } catch (e) {
      _snack('Mic start nahi hua: $e');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _togglePause() async {
    if (!_listening) return;
    if (_paused) {
      setState(() => _paused = false);
      if (!_speaking) await _stt.resume();
    } else {
      setState(() {
        _paused = true;
        _partial = '';
      });
      await _silence(); // stop voice and drop anything still queued
      await _stt.pause();
    }
  }

  void _onFinal(String text) {
    if (_paused) return;
    _addSegment(text);
  }

  void _submitTyped() {
    final text = _typed.text.trim();
    if (text.isEmpty) return;
    _typed.clear();
    _addSegment(text);
  }

  void _addSegment(String text) {
    if (!mounted) return;
    final seg = _Segment(text, _speechEpoch);
    setState(() {
      _segments.insert(0, seg);
      _partial = '';
    });
    _translateQueue = _translateQueue.then((_) => _translate(seg));
  }

  Future<void> _translate(_Segment seg) async {
    final sw = Stopwatch()..start();
    try {
      final r = await _translator.translateHindiToSanthali(seg.hindi);
      seg.santhali = r.translated;
      seg.transliteration = r.transliteration;
      seg.source = r.source;
      debugPrint('timing: segment translate ${sw.elapsedMilliseconds}ms '
          '(${r.source}) "${seg.hindi}"');
      final speakable = _speakAiOutput || r.source == 'dict';
      if (_autoSpeak && speakable && r.translated.isNotEmpty) {
        _speakQueue = _speakQueue.then((_) => _speak(seg));
      }
    } catch (e) {
      debugPrint('segment translate failed: $e');
    }
    seg.pending = false;
    if (mounted) setState(() {});
  }

  Future<void> _speak(_Segment seg, {bool force = false}) async {
    if (seg.santhali.isEmpty) return;
    if (!force && seg.epoch != _speechEpoch) return; // paused/stopped since
    _speaking = true;
    if (mounted) setState(() {});
    try {
      await _stt.pause(); // don't let the mic hear the phone speaking
      await _tts.speakTranslation(seg.santhali,
          transliteration: seg.transliteration);
    } catch (e) {
      debugPrint('speak failed: $e');
    } finally {
      _speaking = false;
      if (!_paused) await _stt.resume();
      if (mounted) setState(() {});
    }
  }

  // ---------------------------------------------------------------- UI

  Future<void> _editAndRetranslate(String current) async {
    final c = TextEditingController(text: current);
    final edited = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hindi text theek karein'),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: null,
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: const Text('Translate')),
        ],
      ),
    );
    c.dispose();
    if (edited != null && edited.isNotEmpty && edited != current) {
      _addSegment(edited);
    }
  }

  Widget _strip(String text, Color bg, Color fg) => Container(
        width: double.infinity,
        color: bg,
        padding: const EdgeInsets.all(12),
        child: Text(text, style: TextStyle(fontSize: 18, color: fg)),
      );

  Widget _statusStrip() {
    if (_paused) {
      return _strip(
          '⏸ Pause: mic band hai', Colors.grey.shade300, Colors.black87);
    }
    if (_speaking) {
      return _strip('🔊 Translation bol raha hai...', Colors.teal.shade50,
          Colors.teal.shade900);
    }
    if (_partial.isNotEmpty) {
      return _strip(_partial, Colors.blue.shade50, Colors.blue.shade900);
    }
    return const SizedBox.shrink();
  }

  Widget _card(_Segment s) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => _editAndRetranslate(s.hindi),
              child: Row(
                children: [
                  Expanded(
                    child: Text(s.hindi, style: const TextStyle(fontSize: 18)),
                  ),
                  const Icon(Icons.edit, size: 16, color: Colors.grey),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (s.pending)
              const LinearProgressIndicator(minHeight: 2)
            else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.santhali.isEmpty ? '—' : s.santhali,
                          style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'NotoSansOlChiki'),
                        ),
                        if (s.transliteration.isNotEmpty)
                          Text('(${s.transliteration})',
                              style: TextStyle(
                                  fontSize: 13, color: Colors.grey.shade600)),
                        const SizedBox(height: 4),
                        if (s.santhali.isNotEmpty)
                          s.source == 'onnx'
                              ? Text('AI translation — verify nahi hai',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.amber.shade900))
                              : Text('✓ Dictionary',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.green.shade800)),
                      ],
                    ),
                  ),
                  if (s.santhali.isNotEmpty)
                    IconButton(
                      tooltip: 'Dobara sunein',
                      icon: const Icon(Icons.volume_up, color: Colors.teal),
                      onPressed: () => _speakQueue =
                          _speakQueue.then((_) => _speak(s, force: true)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottomPanel() {
    return Material(
      elevation: 8,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _typed,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submitTyped(),
                      decoration: InputDecoration(
                        hintText: 'Ya yahan Hindi mein type karein...',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _submitTyped,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: _listening ? _togglePause : null,
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              _paused ? Colors.green : Colors.orange,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.grey.shade300,
                          disabledForegroundColor: Colors.grey,
                        ),
                        icon: Icon(_paused ? Icons.play_arrow : Icons.pause),
                        label: Text(_paused ? 'Resume' : 'Pause'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 1,
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: _starting ? null : _toggleListening,
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              _listening ? Colors.red : Colors.teal,
                          foregroundColor: Colors.white,
                        ),
                        icon: Icon(_listening ? Icons.stop : Icons.mic),
                        label: Text(_starting
                            ? 'Starting...'
                            : (_listening ? 'Stop' : 'Start listening')),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PALASH'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: _autoSpeak ? 'Auto-speak ON' : 'Auto-speak OFF',
            icon: Icon(_autoSpeak ? Icons.volume_up : Icons.volume_off),
            onPressed: () {
              setState(() => _autoSpeak = !_autoSpeak);
              if (!_autoSpeak) _silence();
            },
          ),
          IconButton(
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_outline),
            onPressed: () => setState(() => _segments.clear()),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              final page = v == 'onnx'
                  ? const OnnxTestPage()
                  : const TokenizerTestPage();
              Navigator.push(
                  context, MaterialPageRoute(builder: (_) => page));
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'onnx', child: Text('ONNX test')),
              PopupMenuItem(value: 'tok', child: Text('Tokenizer test')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (!_modelsReady) ...[
            const LinearProgressIndicator(minHeight: 3),
            const Padding(
              padding: EdgeInsets.all(6),
              child: Text(
                'AI model load ho raha hai (~10 s). Dictionary abhi chal rahi hai.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
          ],
          _statusStrip(),
          Expanded(
            child: _segments.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        _listening
                            ? 'Boliye... har sentence apne aap translate hokar bolega'
                            : 'Start listening dabaiye aur Hindi mein boliye,\nya neeche type kariye.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.grey),
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _segments.length,
                    itemBuilder: (_, i) => _card(_segments[i]),
                  ),
          ),
          _bottomPanel(),
        ],
      ),
    );
  }
}
