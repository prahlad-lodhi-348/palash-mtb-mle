import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
show Clipboard, ClipboardData, MissingPluginException, PlatformException;
import 'package:flutter_email_sender/flutter_email_sender.dart';
import 'package:image_picker/image_picker.dart';
import 'i18n.dart';
import 'services/feedback_store.dart';
import 'onnx_test_page.dart';
import 'mic_lab_page.dart';
import 'tokenizer_test_page.dart';
import 'services/model_manager.dart';         
import 'services/onnx_translation_service.dart';
import 'services/tts_service.dart';
import 'services/vosk_stt_service.dart';
import 'widgets/model_status_banner.dart';

class _Segment {
  final String hindi;
  int epoch; // speech generation this sentence belongs to
  final Stopwatch clock = Stopwatch()..start(); // time since it was heard
  String santhali = '';
  String transliteration = '';
  String devanagari = '';
  String source = 'dict';
  bool pending = true;
  String verdict = ''; // '', ok, wrong, corrected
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
  static const _maxSpeechBacklog = 2;
  static const _maxCards = 40;

  final _stt = VoskSttService(
      modelAssetPath: 'assets/models/vosk-model-small-hi-0.22.zip');
  final _tts = HindiTtsService();
  final _translator = HybridTranslationService.instance;
  final _typed = TextEditingController();
  final _segments = <_Segment>[]; // newest first
  final _partial = ValueNotifier<String>('');

  bool _listening = false;
  bool _starting = false;
  bool _paused = false;
  bool _speaking = false;
  bool _autoSpeak = true;
  bool _earphoneMode = false; // mic stays open while the phone speaks
  double _speechRate = 0.5; // 0.4 slow, 0.5 normal, 0.65 fast
  int _speechEpoch = 0; // bumped on Pause/Stop to drop queued speech

  DateTime _ignoreUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastSpokenAt = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastSpoken = '';

  Future<void> _translateQueue = Future.value();
  final _speechList = <_Segment>[];
  bool _speechRunning = false;

  /// Voice and typing unlock when the model is ready, or if its setup
  /// failed (then only the dictionary works).
  bool get _inputReady {
    final s = ModelManager.instance.state.value.status;
    return s == ModelStatus.ready || s == ModelStatus.error;
  }

  @override
  void initState() {
    super.initState();
    loadSavedLanguage();
    FeedbackStore.instance.load();
    HybridTranslationService.instance.warmUp(); // download + load in background
    _stt.init().catchError((_) {});
  }

  @override
  void dispose() {
    _speechEpoch++;
    _speechList.clear();
    _tts.stop();
    _stt.stopContinuous();
    _typed.dispose();
    _partial.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  // ------------------------------------------------ echo guard (speaker mode)

  bool get _inEchoWindow => _speaking || DateTime.now().isBefore(_ignoreUntil);

  static String _squash(String t) => t.replaceAll(RegExp(r'[\s,.?!।;:\-]'), '');

  /// Dice coefficient on character bigrams, 0..1.
  static double _similarity(String a, String b) {
    final x = _squash(a), y = _squash(b);
    if (x.length < 2 || y.length < 2) return 0;
    final grams = <String, int>{};
    for (var i = 0; i < x.length - 1; i++) {
      grams.update(x.substring(i, i + 2), (v) => v + 1, ifAbsent: () => 1);
    }
    var hit = 0;
    for (var i = 0; i < y.length - 1; i++) {
      final g = y.substring(i, i + 2);
      final c = grams[g] ?? 0;
      if (c > 0) {
        hit++;
        grams[g] = c - 1;
      }
    }
    return 2 * hit / ((x.length - 1) + (y.length - 1));
  }

  // ------------------------------------------------------- mic controls

  Future<void> _silence() async {
    _speechEpoch++;
    _speechList.clear();
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> _toggleListening() async {
    if (_starting) return;
    if (_listening) {
      await _silence();
      await _stt.stopContinuous();
      _partial.value = '';
      if (mounted) {
        setState(() {
          _listening = false;
          _paused = false;
        });
      }
      return;
    }
    if (!_inputReady) return;
    setState(() => _starting = true);
    try {
      await _stt.startContinuous(
        onFinal: _onFinal,
        onPartial: (t) {
          if (mounted && !_paused && (_earphoneMode || !_inEchoWindow)) {
            _partial.value = t;
          }
        },
      );
      if (mounted) setState(() => _listening = true);
    } catch (e) {
      _snack(tr('mic_failed', {'e': '$e'}));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _togglePause() async {
    if (!_listening) return;
    if (_paused) {
      setState(() => _paused = false);
      if (!_speaking || _earphoneMode) await _stt.resume();
    } else {
      _partial.value = '';
      setState(() => _paused = true);
      await _silence(); // stop voice and drop anything still queued
      await _stt.pause();
    }
  }

  // ----------------------------------------------     sentences -> translate

  void _onFinal(String text) {
    if (_paused) return;
    if (!_earphoneMode) {
      if (_inEchoWindow) {
        debugPrint('mic: ignored while/just after speaking: "$text"');
        return;
      }
      final recent =
          DateTime.now().difference(_lastSpokenAt) < const Duration(seconds: 6);
      if (recent &&
          _lastSpoken.isNotEmpty &&
          _similarity(text, _lastSpoken) >= 0.5) {
        debugPrint('mic: dropped echo of own voice: "$text"');
        return;
      }
    }
    _addSegment(text);
  }

  void _submitTyped() {
    final text = _typed.text.trim();
    if (text.isEmpty || !_inputReady) return;
    _typed.clear();
    _addSegment(text);
  }

  void _addSegment(String text) {
    if (!mounted) return;
    final seg = _Segment(text, _speechEpoch);
    _partial.value = '';
    setState(() {
      _segments.insert(0, seg);
      if (_segments.length > _maxCards) {
        _segments.removeRange(_maxCards, _segments.length);
      }
    });
    _translateQueue = _translateQueue.then((_) => _translate(seg));
  }

  Future<void> _translate(_Segment seg) async {
    try {
      final r = await _translator.translateHindiToSanthali(seg.hindi);
      seg.santhali = r.translated;
      seg.transliteration = r.transliteration;
      seg.source = r.source;
      seg.devanagari = r.translated.isEmpty
          ? ''
          : translationSpeechText(r.translated,
              transliteration: r.transliteration);
      debugPrint('timing: card ready ${seg.clock.elapsedMilliseconds}ms after '
          'heard (${r.source}) "${seg.hindi}"');
      final speakable = _speakAiOutput || r.source == 'dict';
      if (_autoSpeak && speakable && r.translated.isNotEmpty) {
        _enqueueSpeech(seg);
      }
    } catch (e) {
      debugPrint('segment translate failed: $e');
    }
    seg.pending = false;
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------- speech

  void _enqueueSpeech(_Segment seg) {
    _speechList.add(seg);
    while (_speechList.length > _maxSpeechBacklog) {
      final dropped = _speechList.removeAt(0);
      debugPrint(
          'speech: skipped older sentence (backlog): "${dropped.hindi}"');
    }
    if (!_speechRunning) _speechLoop();
  }

  Future<void> _speechLoop() async {
    _speechRunning = true;
    try {
      while (_speechList.isNotEmpty) {
        final seg = _speechList.removeAt(0);
        await _speak(seg);
      }
    } finally {
      _speechRunning = false;
    }
  }

  Future<void> _speak(_Segment seg) async {
    if (seg.santhali.isEmpty) return;
    if (seg.epoch != _speechEpoch) return; // paused/stopped since
    _speaking = true;
    if (mounted) setState(() {});
    try {
      _lastSpoken = translationSpeechText(seg.santhali,
          transliteration: seg.transliteration);
      // Speaker mode: the mic would hear the phone, so mute it meanwhile.
      if (!_earphoneMode) await _stt.pause();
      final backlog = _speechList.isNotEmpty;
      final rate = (backlog && _speechRate < 0.65) ? 0.65 : _speechRate;
      await _tts.setRate(rate);
      debugPrint(
          'timing: speech start ${seg.clock.elapsedMilliseconds}ms after '
          'heard${backlog ? " (backlog, fast)" : ""}');
      await _tts.speakTranslation(seg.santhali,
          transliteration: seg.transliteration);
    } catch (e) {
      debugPrint('speak failed: $e');
    } finally {
      _speaking = false;
      _lastSpokenAt = DateTime.now();
      if (!_earphoneMode) {
        _ignoreUntil = _lastSpokenAt.add(const Duration(milliseconds: 400));
        await Future.delayed(const Duration(milliseconds: 250)); // tail
        if (!_paused) await _stt.resume();
      }
      if (mounted) setState(() {});
    }
  }

  void _replay(_Segment seg) {
    seg.epoch = _speechEpoch;
    _enqueueSpeech(seg);
  }

  // ---------------------------------------------------------------- UI

  Future<void> _editAndRetranslate(String current) async {
    final c = TextEditingController(text: current);
    final edited = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('edit_title')),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: null,
          style: const TextStyle(fontSize: 18),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: Text(tr('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()),
              child: Text(tr('translate'))),
        ],
      ),
    );
    c.dispose();
    if (edited != null && edited.isNotEmpty && edited != current) {
      _addSegment(edited);
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                value: _earphoneMode,
                onChanged: (v) {
                  setState(() => _earphoneMode = v);
                  setSheet(() {});
                },
                title: Text(tr('set_earphone')),
                subtitle: Text(tr('set_earphone_sub')),
              ),
              SwitchListTile(
                value: _autoSpeak,
                onChanged: (v) {
                  setState(() => _autoSpeak = v);
                  if (!v) _silence();
                  setSheet(() {});
                },
                title: Text(tr('set_autospeak')),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(tr('set_speed')),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<double>(
                  segments: [
                    ButtonSegment(value: 0.4, label: Text(tr('speed_slow'))),
                    ButtonSegment(value: 0.5, label: Text(tr('speed_normal'))),
                    ButtonSegment(value: 0.65, label: Text(tr('speed_fast'))),
                  ],
                  selected: {_speechRate},
                  onSelectionChanged: (v) {
                    setState(() => _speechRate = v.first);
                    setSheet(() {});
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(tr('set_language')),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'en', label: Text('English')),
                    ButtonSegment(value: 'hi', label: Text('हिंदी')),
                  ],
                  selected: {appLang.value},
                  onSelectionChanged: (v) {
                    setLanguage(v.first);
                    setSheet(() {});
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _strip(String text, Color bg, Color fg) => Container(
        width: double.infinity,
        color: bg,
        padding: const EdgeInsets.all(12),
        child: Text(text, style: TextStyle(fontSize: 18, color: fg)),
      );

  Widget _statusStrip() {
    if (_paused) {
      return _strip(tr('paused_strip'), Colors.grey.shade300, Colors.black87);
    }
    if (_speaking) {
      return _strip(tr(_earphoneMode ? 'speaking_strip_mic' : 'speaking_strip'),
          Colors.teal.shade50, Colors.teal.shade900);
    }
    final p = _partial.value;
    if (p.isNotEmpty) {
      return _strip(p, Colors.blue.shade50, Colors.blue.shade900);
    }
    return const SizedBox.shrink();
  }

  Future<void> _toggleReviewerMode() async {
    final fs = FeedbackStore.instance;
    if (fs.reviewerMode.value) {
      await fs.setReviewer(on: false);
      if (mounted) setState(() {});
      _snack(tr('rv_off'));
      return;
    }
    final pinCtl = TextEditingController();
    final nameCtl = TextEditingController(text: fs.reviewerName);
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('rv_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: pinCtl,
              obscureText: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('rv_pin')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameCtl,
              decoration: InputDecoration(labelText: tr('rv_name')),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('fb_save'))),
        ],
      ),
    );
    if (go != true) return;
    final name = nameCtl.text.trim();
    if (pinCtl.text.trim() != kReviewerPin || name.isEmpty) {
      _snack(tr('rv_bad'));
      return;
    }
    await fs.setReviewer(on: true, name: name);
    if (mounted) setState(() {});
    _snack(tr('rv_on'));
  }

  Future<void> _sendFeedback(_Segment s, String verdict,
      {String corrected = '', String note = ''}) async {
    await FeedbackStore.instance.add(
      hindi: s.hindi,
      model: s.santhali,
      source: s.source,
      verdict: verdict,
      corrected: corrected,
      note: note,
    );
    if (!mounted) return;
    setState(() {
      s.verdict = verdict;
      if (verdict == 'corrected') {
        s.santhali = corrected;
        s.source = 'reviewed';
        s.devanagari = translationSpeechText(corrected);
      } else if (verdict == 'ok') {
        s.source = 'reviewed';
      }
    });
    _snack(tr('fb_saved'));
  }

  Future<void> _askCorrection(_Segment s) async {
    final fixedCtl = TextEditingController(text: s.santhali);
    final noteCtl = TextEditingController();
    final save = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('fb_title')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.hindi, style: const TextStyle(fontSize: 16)),
              const SizedBox(height: 12),
              TextField(
                controller: fixedCtl,
                autofocus: true,
                maxLines: null,
                style: const TextStyle(
                    fontSize: 22, fontFamily: 'NotoSansOlChiki'),
                decoration: InputDecoration(labelText: tr('fb_correct_label')),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: noteCtl,
                maxLines: null,
                decoration: InputDecoration(labelText: tr('fb_note_label')),
              ),
              const SizedBox(height: 6),
              Text(tr('fb_keyboard_tip'),
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel'))),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('fb_save'))),
        ],
      ),
    );
    final fixed = fixedCtl.text.trim();
    final note = noteCtl.text.trim();
    if (save == true && fixed.isNotEmpty) {
      await _sendFeedback(s, 'corrected', corrected: fixed, note: note);
    }
  }

  Future<void> _exportFeedback() async {
    final fs = FeedbackStore.instance;
    if (fs.entries.isEmpty) {
      _snack(tr('fb_none'));
      return;
    }
    await Clipboard.setData(ClipboardData(text: fs.toCsv()));
    _snack(tr('fb_exported', {'n': '${fs.entries.length}'}));
  }

  Future<void> _openHelp() async {
    final issueController = TextEditingController();
    final suggestionController = TextEditingController();
    XFile? screenshot;
    String? error;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(tr('help_title')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('help_intro')),
                  const SizedBox(height: 12),
                  Text(tr('help_email_label'),
                      style: Theme.of(context).textTheme.labelMedium),
                  const SelectableText('lodhiprahlad348@gmail.com'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: issueController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tr('help_issue'),
                      hintText: tr('help_issue_hint'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: suggestionController,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: tr('help_suggestion'),
                      hintText: tr('help_suggestion_hint'),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        final selected = await ImagePicker().pickImage(
                          source: ImageSource.gallery,
                          requestFullMetadata: false,
                        );
                        if (!dialogContext.mounted) return;
                        if (selected != null) {
                          setDialogState(() {
                            screenshot = selected;
                            error = null;
                          });
                        }
                      } on PlatformException {
                        if (dialogContext.mounted) {
                          setDialogState(
                              () => error = tr('help_screenshot_failed'));
                        }
                      } on MissingPluginException {
                        if (dialogContext.mounted) {
                          setDialogState(
                              () => error = tr('help_screenshot_failed'));
                        }
                      }
                    },
                    icon: const Icon(Icons.attach_file),
                    label: Text(tr('help_attach_screenshot')),
                  ),
                  if (screenshot != null)
                    Row(
                      children: [
                        const Icon(Icons.image_outlined, size: 18),
                        const SizedBox(width: 6),
                        Expanded(child: Text(screenshot!.name)),
                        IconButton(
                          tooltip: tr('help_remove_screenshot'),
                          onPressed: () =>
                              setDialogState(() => screenshot = null),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  if (error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      error!,
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(tr('cancel')),
            ),
            FilledButton.icon(
              onPressed: () async {
                final issue = issueController.text.trim();
                final suggestion = suggestionController.text.trim();
                if (issue.isEmpty && suggestion.isEmpty) {
                  setDialogState(() => error = tr('help_description_required'));
                  return;
                }
                final body = [
                  '${tr('help_issue')}:',
                  issue.isEmpty ? tr('help_not_provided') : issue,
                  '${tr('help_suggestion')}:',
                  suggestion.isEmpty ? tr('help_not_provided') : suggestion,
                ].join('\n\n');
                try {
                  await FlutterEmailSender.send(
                    Email(
                      recipients: const ['lodhiprahlad348@gmail.com'],
                      subject: tr('help_subject'),
                      body: body,
                      attachmentPaths:
                          screenshot == null ? [] : [screenshot!.path],
                    ),
                  );
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext);
                  }
                } on PlatformException {
                  if (dialogContext.mounted) {
                    setDialogState(() => error = tr('help_email_failed'));
                  }
                } on MissingPluginException {
                  if (dialogContext.mounted) {
                    setDialogState(() => error = tr('help_email_failed'));
                  }
                }
              },
              icon: const Icon(Icons.email_outlined),
              label: Text(tr('help_send')),
            ),
          ],
        ),
      ),
    );

    issueController.dispose();
    suggestionController.dispose();
  }

  Widget _fbChip(IconData icon, String label, bool selected,
      MaterialColor color, VoidCallback onTap) {
    return ChoiceChip(
      avatar: Icon(icon, size: 16, color: selected ? Colors.white : color),
      label: Text(label,
          style:
              TextStyle(fontSize: 12, color: selected ? Colors.white : null)),
      selected: selected,
      selectedColor: color,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
  }

  Widget _feedbackRow(_Segment s) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          _fbChip(Icons.thumb_up_alt_outlined, tr('fb_correct'),
              s.verdict == 'ok', Colors.green, () => _sendFeedback(s, 'ok')),
          _fbChip(
              Icons.thumb_down_alt_outlined,
              tr('fb_wrong'),
              s.verdict == 'wrong',
              Colors.red,
              () => _sendFeedback(s, 'wrong')),
          _fbChip(Icons.edit_note, tr('fb_fix'), s.verdict == 'corrected',
              Colors.blue, () => _askCorrection(s)),
        ],
      ),
    );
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
                        if (s.santhali.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(tr('read_aloud'),
                              style: TextStyle(
                                  fontSize: 11, color: Colors.grey.shade600)),
                          Text(
                            s.devanagari,
                            style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF00695C)),
                          ),
                          const SizedBox(height: 4),
                          s.source == 'onnx'
                              ? Text(tr('badge_ai'),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.amber.shade900))
                              : Text(
                                  tr(s.source == 'reviewed'
                                      ? 'badge_reviewed'
                                      : 'badge_dict'),
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: Colors.green.shade800)),
                          if (FeedbackStore.instance.reviewerMode.value)
                            _feedbackRow(s),
                        ],
                      ],
                    ),
                  ),
                  if (s.santhali.isNotEmpty)
                    IconButton(
                      tooltip: tr('replay'),
                      icon: const Icon(Icons.volume_up, color: Colors.teal),
                      onPressed: () => _replay(s),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottomPanel(bool ready) {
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
                      enabled: ready,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _submitTyped(),
                      decoration: InputDecoration(
                        hintText: tr('hint'),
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
                    onPressed: ready ? _submitTyped : null,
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
                        label: Text(tr(_paused ? 'resume' : 'pause')),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed:
                            (_starting || !ready) ? null : _toggleListening,
                        style: FilledButton.styleFrom(
                          backgroundColor:
                              _listening ? Colors.red : Colors.teal,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: Colors.grey.shade300,
                          disabledForegroundColor: Colors.grey,
                        ),
                        icon: Icon(_listening ? Icons.stop : Icons.mic),
                        label: Text(!ready
                            ? tr('preparing')
                            : _starting
                                ? tr('starting')
                                : tr(_listening ? 'stop' : 'start')),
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

  Widget _body(bool ready) {
    if (_segments.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            !ready
                ? tr('empty_wait')
                : tr(_listening ? 'empty_listening' : 'empty_idle'),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.grey),
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _segments.length,
      itemBuilder: (_, i) => _card(_segments[i]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (context, _, __) => Scaffold(
        appBar: AppBar(
          title: const Text('PALASH'),
          backgroundColor: Colors.teal,
          foregroundColor: Colors.white,
          actions: [
            IconButton(
              tooltip:
                  tr(_autoSpeak ? 'tip_autospeak_on' : 'tip_autospeak_off'),
              icon: Icon(_autoSpeak ? Icons.volume_up : Icons.volume_off),
              onPressed: () {
                setState(() => _autoSpeak = !_autoSpeak);
                if (!_autoSpeak) _silence();
              },
            ),
            IconButton(
              tooltip: tr('tip_settings'),
              icon: Icon(_earphoneMode ? Icons.headphones : Icons.tune),
              onPressed: _openSettings,
            ),
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'clear') {
                  setState(() => _segments.clear());
                  return;
                }
                if (v == 'reviewer') {
                  _toggleReviewerMode();
                  return;
                }
                if (v == 'export') {
                  _exportFeedback();
                  return;
                }
                if (v == 'help') {
                  _openHelp();
                  return;
                }
                if (v == 'miclab') {
                  Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const MicLabPage()));
                  return;
                }
                final page = v == 'onnx'
                    ? const OnnxTestPage()
                    : const TokenizerTestPage();
                Navigator.push(
                    context, MaterialPageRoute(builder: (_) => page));
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'clear', child: Text(tr('menu_clear'))),
                const PopupMenuItem(value: 'miclab', child: Text('Mic lab (test)')),
                PopupMenuItem(
                    value: 'reviewer',
                    child: Text(tr(FeedbackStore.instance.reviewerMode.value
                        ? 'menu_reviewer_off'
                        : 'menu_reviewer_on'))),
                PopupMenuItem(value: 'export', child: Text(tr('menu_export'))),
                PopupMenuItem(value: 'help', child: Text(tr('menu_help'))),
                const PopupMenuItem(value: 'onnx', child: Text('ONNX test')),
                const PopupMenuItem(
                    value: 'tok', child: Text('Tokenizer test')),
              ],
            ),
          ],
        ),
        body: ValueListenableBuilder<ModelState>(
          valueListenable: ModelManager.instance.state,
          builder: (context, st, _) {
            final ready = st.status == ModelStatus.ready ||
                st.status == ModelStatus.error;
            return Column(
              children: [
                const ModelStatusBanner(),
                ValueListenableBuilder<String>(
                  valueListenable: _partial,
                  builder: (_, __, ___) => _statusStrip(),
                ),
                Expanded(child: _body(ready)),
                _bottomPanel(ready),
              ],
            );
          },
        ),
      ),
    );
  }
}
