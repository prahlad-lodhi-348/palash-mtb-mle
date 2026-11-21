import 'package:flutter/material.dart';
import '../i18n.dart';
import '../services/model_manager.dart';
import '../services/onnx_translation_service.dart';

String _mb(int b) => (b / 1048576).toStringAsFixed(0);

class ModelStatusBanner extends StatelessWidget {
  const ModelStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (context, _, __) => ValueListenableBuilder<ModelState>(
        valueListenable: ModelManager.instance.state,
        builder: (context, s, _) {
          switch (s.status) {
            case ModelStatus.idle:
            case ModelStatus.ready:
              return const SizedBox.shrink();
            case ModelStatus.downloading:
              return _box(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: s.progress, minHeight: 4),
                  const SizedBox(height: 4),
                  Text(
                    tr('banner_download', {
                      'done': _mb(s.doneBytes),
                      'total': _mb(s.totalBytes),
                      'pct': (s.progress * 100).toStringAsFixed(0),
                    }),
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ));
            case ModelStatus.loading:
              return _box(Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const LinearProgressIndicator(minHeight: 4),
                  const SizedBox(height: 4),
                  Text(tr('banner_loading'),
                      style: const TextStyle(fontSize: 12)),
                ],
              ));
            case ModelStatus.error:
              return _box(Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(tr('banner_error'),
                            style: TextStyle(
                                fontSize: 12, color: Colors.red.shade900)),
                        if (s.message.isNotEmpty)
                          Text(s.message,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10, color: Colors.grey.shade700)),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => HybridTranslationService.instance.warmUp(),
                    child: Text(tr('retry')),
                  ),
                ],
              ));
          }
        },
      ),
    );
  }

  Widget _box(Widget child) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.amber.shade50,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.amber.shade300),
        ),
        child: child,
      );
}
