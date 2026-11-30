import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Change this before you give the app to reviewers.
const String kReviewerPin = '2468';

/// Native-speaker reviews, one JSON per line in feedback.jsonl inside the
/// app's external files folder (easy to `adb pull`). Each entry carries the
/// reviewer's name. A reviewed sentence is answered from its review next time,
/// but only on the phone where the review was made.
class FeedbackStore {
  FeedbackStore._();
  static final FeedbackStore instance = FeedbackStore._();

  final List<Map<String, dynamic>> entries = [];
  final Map<String, String> _approved = {}; // hindi -> Santhali
  final Set<String> _rejected = {};
  final ValueNotifier<int> count = ValueNotifier<int>(0);
  final ValueNotifier<bool> reviewerMode = ValueNotifier<bool>(false);
  String reviewerName = '';
  File? _file;
  File? _cfg;
  bool _loaded = false;

  static String _key(String hindi) =>
      hindi.trim().replaceAll(RegExp(r'\s+'), ' ');

  Future<String> _dir() async {
    final dir = await getExternalStorageDirectory() ??
        await getApplicationSupportDirectory();
    return dir.path;
  }

  Future<File> _f() async =>
      _file ??= File('${await _dir()}/feedback.jsonl');
  Future<File> _cfgFile() async =>
      _cfg ??= File('${await _dir()}/reviewer.json');

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final c = await _cfgFile();
      if (await c.exists()) {
        final j = jsonDecode(await c.readAsString()) as Map<String, dynamic>;
        reviewerName = '${j['name'] ?? ''}';
        reviewerMode.value = j['mode'] == true && reviewerName.isNotEmpty;
      }
    } catch (_) {}
    try {
      final f = await _f();
      if (!await f.exists()) return;
      for (final line in await f.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          _apply(jsonDecode(line) as Map<String, dynamic>);
        } catch (_) {}
      }
      count.value = entries.length;
    } catch (e) {
      debugPrint('feedback load failed: $e');
    }
  }

  Future<void> setReviewer({required bool on, String? name}) async {
    if (name != null) reviewerName = name.trim();
    reviewerMode.value = on && reviewerName.isNotEmpty;
    try {
      final c = await _cfgFile();
      await c.writeAsString(
          jsonEncode({'mode': reviewerMode.value, 'name': reviewerName}));
    } catch (_) {}
  }

  // Later reviews of the same sentence override earlier ones.
  void _apply(Map<String, dynamic> m) {
    entries.add(m);
    final key = _key('${m['hindi'] ?? ''}');
    final verdict = '${m['verdict'] ?? ''}';
    if (verdict == 'ok') {
      final model = '${m['model'] ?? ''}'.trim();
      if (model.isNotEmpty) {
        _approved[key] = model;
        _rejected.remove(key);
      }
    } else if (verdict == 'corrected') {
      final fixed = '${m['corrected'] ?? ''}'.trim();
      if (fixed.isNotEmpty) {
        _approved[key] = fixed;
        _rejected.remove(key);
      }
    } else if (verdict == 'wrong') {
      _approved.remove(key);
      _rejected.add(key);
    }
  }

  String? correctionFor(String hindi) => _approved[_key(hindi)];
  bool isRejected(String hindi) => _rejected.contains(_key(hindi));

  Future<void> add({
    required String hindi,
    required String model,
    required String source,
    required String verdict, // ok | wrong | corrected
    String corrected = '',
    String note = '',
  }) async {
    final m = <String, dynamic>{
      'ts': DateTime.now().toIso8601String(),
      'reviewer': reviewerName,
      'hindi': hindi,
      'model': model,
      'source': source,
      'verdict': verdict,
      'corrected': corrected,
      'note': note,
    };
    _apply(m);
    count.value = entries.length;
    try {
      final f = await _f();
      await f.writeAsString('${jsonEncode(m)}\n',
          mode: FileMode.append, flush: true);
    } catch (e) {
      debugPrint('feedback save failed: $e');
    }
  }

  String toCsv() {
    String q(Object? v) {
      final s = (v ?? '').toString().replaceAll('"', '""');
      return '"$s"';
    }

    final b = StringBuffer(
        'timestamp,reviewer,hindi,model_output,source,verdict,corrected_santhali,note\n');
    for (final m in entries) {
      b.writeln([
        m['ts'],
        m['reviewer'],
        m['hindi'],
        m['model'],
        m['source'],
        m['verdict'],
        m['corrected'],
        m['note'],
      ].map(q).join(','));
    }
    return b.toString();
  }
}
