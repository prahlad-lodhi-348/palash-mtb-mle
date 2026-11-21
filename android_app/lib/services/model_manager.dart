import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'model_manifest.dart';

enum ModelStatus { idle, downloading, loading, ready, error }

class ModelState {
  final ModelStatus status;
  final int doneBytes;
  final int totalBytes;
  final String message;
  const ModelState(this.status,
      {this.doneBytes = 0, this.totalBytes = 0, this.message = ''});
  double get progress => totalBytes == 0 ? 0 : doneBytes / totalBytes;
}

/// Downloads the ONNX models + tokenizer files (GitHub Release) on first
/// launch, resumable, into the folder the readers already use.
class ModelManager {
  ModelManager._();
  static final ModelManager instance = ModelManager._();

  final ValueNotifier<ModelState> state =
      ValueNotifier(const ModelState(ModelStatus.idle));
  bool isComplete = false;
  Future<void>? _running;
  String? _root;

  Future<String> rootDir() async {
    if (_root != null) return _root!;
    final base = await getExternalStorageDirectory() ??
        await getApplicationSupportDirectory();
    return _root = base.path;
  }

  void setLoading() => state.value = const ModelState(ModelStatus.loading);
  void setReady() => state.value = const ModelState(ModelStatus.ready);
  void setError(String m) =>
      state.value = ModelState(ModelStatus.error, message: m);

  Future<void> ensure() {
    if (isComplete) return Future.value();
    return _running ??= _ensure().whenComplete(() => _running = null);
  }

  Future<void> _ensure() async {
    try {
      final root = await rootDir();
      final missing = <ModelFile>[];
      for (final f in kModelFiles) {
        final file = File('$root/${f.folder}/${f.name}');
        if (!await file.exists() || await file.length() != f.size) {
          missing.add(f);
        }
      }
      if (missing.isNotEmpty) {
        final total = missing.fold<int>(0, (a, f) => a + f.size);
        var before = 0;
        state.value = ModelState(ModelStatus.downloading, totalBytes: total);
        for (final f in missing) {
          await _download(f, root, before, total);
          before += f.size;
        }
      }
      isComplete = true;
    } catch (e) {
      setError('$e');
      rethrow;
    }
  }

  Future<void> _download(
      ModelFile f, String root, int before, int total) async {
    final dir = Directory('$root/${f.folder}');
    await dir.create(recursive: true);
    final dest = File('${dir.path}/${f.name}');
    final part = File('${dest.path}.part');
    var have = await part.exists() ? await part.length() : 0;
    if (have > f.size) {
      await part.delete();
      have = 0;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      if (have < f.size) {
        final req = await client.getUrl(Uri.parse(modelUrl(f)));
        if (have > 0) req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
        final resp = await req.close();
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          await resp.drain<void>();
          throw HttpException('HTTP ${resp.statusCode} for ${f.name}');
        }
        if ((resp.headers.contentType?.mimeType ?? '') == 'text/html') {
          await resp.drain<void>();
          throw HttpException('${f.name}: received a web page instead of the file');
        }
        if (resp.statusCode == 200) have = 0; // Range ignored: restart file
        final sink =
            part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
        var got = have;
        var lastUi = 0;
        try {
          await for (final chunk
              in resp.timeout(const Duration(seconds: 30))) {
            sink.add(chunk);
            got += chunk.length;
            final now = DateTime.now().millisecondsSinceEpoch;
            if (now - lastUi > 250) {
              lastUi = now;
              state.value = ModelState(ModelStatus.downloading,
                  doneBytes: before + got, totalBytes: total, message: f.name);
            }
          }
        } finally {
          await sink.close();
        }
      }
      if (await part.length() != f.size) {
        throw HttpException('${f.name}: incomplete download');
      }
      if (await dest.exists()) await dest.delete();
      await part.rename(dest.path);
    } finally {
      client.close();
    }
  }
}
