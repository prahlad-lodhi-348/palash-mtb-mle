import 'dart:async';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'services/tts_service.dart';
import 'services/vosk_stt_service.dart';

const _labSentences = [
  'बैठ जाओ',
  'अपनी किताब खोलो',
  'आज हम पानी के बारे में पढ़ेंगे',
  'सब लोग शांत हो जाओ',
  'पन्ना दस पर जाओ',
  'अपनी कॉपी में लिखो',
  'बोर्ड की तरफ देखो',
  'ध्यान से सुनो',
  'एक से दस तक गिनती बोलो',
  'कल स्कूल की छुट्टी है',
  'अपना नाम बताओ',
  'क्या आप समझ गए',
];

const _echoSentences = [
  'आज हम पानी के बारे में पढ़ेंगे',
  'सब लोग शांत हो जाओ और ध्यान से सुनो',
  'कल स्कूल की छुट्टी है',
];

const _nukta = <int, String>{
  0x0958: '\u0915\u093C', 0x0959: '\u0916\u093C', 0x095A: '\u0917\u093C',
  0x095B: '\u091C\u093C', 0x095C: '\u0921\u093C', 0x095D: '\u0922\u093C',
  0x095E: '\u092B\u093C', 0x095F: '\u092F\u093C',
};

String _norm(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    b.write(_nukta[r] ?? String.fromCharCode(r));
  }
  return b
      .toString()
      .replaceAll(RegExp(r'[,.?!।;:\-]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// 1 - (edit distance / longer length), on characters.
double _similarity(String a, String b) {
  final x = _norm(a).runes.toList();
  final y = _norm(b).runes.toList();
  if (x.isEmpty && y.isEmpty) return 1;
  if (x.isEmpty || y.isEmpty) return 0;
  var prev = List<int>.generate(y.length + 1, (i) => i);
  for (var i = 1; i <= x.length; i++) {
    final cur = List<int>.filled(y.length + 1, 0);
    cur[0] = i;
    for (var j = 1; j <= y.length; j++) {
      final cost = x[i - 1] == y[j - 1] ? 0 : 1;
      var best = prev[j] + 1;
      if (cur[j - 1] + 1 < best) best = cur[j - 1] + 1;
      if (prev[j - 1] + cost < best) best = prev[j - 1] + cost;
      cur[j] = best;
    }
    prev = cur;
  }
  final longer = x.length > y.length ? x.length : y.length;
  return 1 - prev[y.length] / longer;
}

class MicLabPage extends StatefulWidget {
  const MicLabPage({super.key});
  @override
  State<MicLabPage> createState() => _MicLabPageState();
}

class _MicLabPageState extends State<MicLabPage> {
  final _stt = VoskSttService(
      modelAssetPath: 'assets/models/vosk-model-small-hi-0.22.zip');
  final _tts = HindiTtsService();
  final _sr = SpeechToText();
  bool _srReady = false;
  String _srLocale = 'hi_IN';

  String _engine = 'vosk'; // vosk | android
  bool _onDevice = true;
  bool _busy = false;
  String _status = 'Pehle engine chuno, phir kisi sentence ka mic dabao.';
  final _hyp = List<String>.filled(_labSentences.length, '');
  final _score = List<double?>.filled(_labSentences.length, null);
  String _echoReport = '';

  @override
  void dispose() {
    _stt.stopContinuous();
    _sr.cancel();
    super.dispose();
  }

  Future<String> _listenVosk() async {
    await _stt.init();
    final finals = <String>[];
    final first = Completer<void>();
    await _stt.startContinuous(onFinal: (t) {
      finals.add(t);
      if (!first.isCompleted) first.complete();
    });
    await first.future.timeout(const Duration(seconds: 9), onTimeout: () {});
    await Future.delayed(const Duration(milliseconds: 900)); // a possible 2nd chunk
    await _stt.stopContinuous();
    return finals.join(' ');
  }

  Future<String> _listenAndroid() async {
    if (!_srReady) {
      _srReady = await _sr.initialize(
        onError: (e) => debugPrint('android stt error: ${e.errorMsg}'),
      );
      final locs = await _sr.locales();
      final hi = locs
          .where((l) => l.localeId.toLowerCase().startsWith('hi'))
          .map((l) => l.localeId)
          .toList();
      debugPrint('hindi locales: $hi');
      if (hi.isNotEmpty) _srLocale = hi.first;
    }
    if (!_srReady) return '';
    final c = Completer<String>();
    var last = '';
await _sr.listen(
  onResult: (r) {
    last = r.recognizedWords;
    if (r.finalResult && !c.isCompleted) c.complete(last);
  },
  listenOptions: SpeechListenOptions(
    localeId: _srLocale,
    listenFor: const Duration(seconds: 10),
    pauseFor: const Duration(seconds: 2),
    partialResults: true,
    onDevice: _onDevice,
    listenMode: ListenMode.dictation,
    cancelOnError: true,
  ),
);
    final t =
        await c.future.timeout(const Duration(seconds: 12), onTimeout: () => last);
    await _sr.stop();
    return t;
  }

  Future<void> _testRow(int i) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Sun raha hai... boliye: ${_labSentences[i]}';
    });
    var hyp = '';
    try {
      await _stt.stopContinuous(); // in case the main screen left it open
      hyp = _engine == 'vosk' ? await _listenVosk() : await _listenAndroid();
    } catch (e) {
      debugPrint('mic lab error: $e');
      if (mounted) setState(() => _status = 'Error: $e');
    }
    if (!mounted) return;
    setState(() {
      _hyp[i] = hyp;
      _score[i] = _similarity(_labSentences[i], hyp);
      _busy = false;
      if (!_status.startsWith('Error')) _status = 'Ho gaya.';
    });
  }

  Future<void> _echoTest() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _echoReport = '';
      _status = 'Echo test: phone bolega, aap chup rahiye aur phone ko door na karein...';
    });
    final heard = <String>[];
    try {
      await _stt.init();
      await _stt.stopContinuous();
      await _stt.startContinuous(onFinal: heard.add); // no gating on purpose
      await Future.delayed(const Duration(seconds: 1));
      for (final s in _echoSentences) {
        await _tts.speak(s);
        await Future.delayed(const Duration(milliseconds: 1500));
      }
      await _stt.stopContinuous();
      final chars = heard.fold<int>(0, (a, h) => a + h.length);
      _echoReport = heard.isEmpty
          ? 'Mic ne kuch nahi pakda. Bahut achha (0 leak).'
          : 'Mic ne ${heard.length} baar apni hi awaaz pakdi ($chars akshar):\n'
              '${heard.map((h) => '- $h').join('\n')}';
    } catch (e) {
      _echoReport = 'Error: $e';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = 'Echo test poora.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final scored = _score.whereType<double>().toList();
    final avg = scored.isEmpty
        ? null
        : scored.reduce((a, b) => a + b) / scored.length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mic lab'),
        backgroundColor: Colors.teal,
        foregroundColor: Colors.white,
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'vosk', label: Text('Vosk (abhi wala)')),
              ButtonSegment(value: 'android', label: Text('Android offline')),
            ],
            selected: {_engine},
            onSelectionChanged:
                _busy ? null : (v) => setState(() => _engine = v.first),
          ),
          if (_engine == 'android')
            SwitchListTile(
              dense: true,
              value: _onDevice,
              onChanged: _busy ? null : (v) => setState(() => _onDevice = v),
              title: const Text('Sirf offline (internet ke bina)'),
            ),
          const SizedBox(height: 8),
          Text(_status, style: const TextStyle(color: Colors.grey)),
          if (avg != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '${_engine == 'vosk' ? 'Vosk' : 'Android'} ke average: '
                '${(avg * 100).toStringAsFixed(0)}% (${scored.length} sentences)',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          OutlinedButton.icon(
            onPressed: _busy
                ? null
                : () => setState(() {
                      for (var i = 0; i < _hyp.length; i++) {
                        _hyp[i] = '';
                        _score[i] = null;
                      }
                    }),
            icon: const Icon(Icons.refresh),
            label: const Text('Nayi shuruaat (scores saaf karein)'),
          ),
          for (var i = 0; i < _labSentences.length; i++)
            Card(
              child: ListTile(
                title: Text(_labSentences[i], style: const TextStyle(fontSize: 18)),
                subtitle: _score[i] == null
                    ? null
                    : Text(
                        '${(_score[i]! * 100).toStringAsFixed(0)}%  suna: '
                        '${_hyp[i].isEmpty ? '(kuch nahi)' : _hyp[i]}',
                        style: TextStyle(
                            color: _score[i]! >= 0.85
                                ? Colors.green.shade800
                                : Colors.red.shade800),
                      ),
                trailing: IconButton(
                  icon: const Icon(Icons.mic, color: Colors.teal),
                  onPressed: _busy ? null : () => _testRow(i),
                ),
              ),
            ),
          const Divider(height: 32),
          FilledButton.icon(
            onPressed: _busy ? null : _echoTest,
            icon: const Icon(Icons.hearing),
            label: const Text('Echo test (Vosk, bina gating ke)'),
          ),
          if (_echoReport.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_echoReport),
            ),
        ],
      ),
    );
  }
}
