import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../litert_lm.dart';
import '../models.dart';

bool get supportsLiteRt =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<bool> chooseLocalModel(BuildContext context, {ChatSession? chat}) async {
  if (!supportsLiteRt) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('LiteRT-LM доступен на Android ARM64 и x86_64')),
    );
    return false;
  }
  final model = await showModalBottomSheet<LocalModel>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => const _Models(),
  );
  if (model == null || !context.mounted) return false;
  final state = context.read<AppState>();
  if (chat != null) {
    if (!chat.isLiteRt || state.isGenerating(chat)) return false;
    state.changeLocalModel(chat, model);
  } else {
    state.newChat(local: model);
  }
  return true;
}

class _Models extends StatefulWidget {
  const _Models();
  @override
  State<_Models> createState() => _ModelsState();
}

class _ModelsState extends State<_Models> {
  List<LocalModel> models = [];
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool pick = false, LocalModel? remove}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (pick) {
        final file = await FilePicker.pickFile();
        if (file != null) {
          await LocalModel.import(
            file.name,
            file.readAsByteStream(),
            pickerPath: file.path,
          );
        }
      }
      if (remove != null) await remove.remove();
      models = await LocalModel.installed();
    } on FormatException {
      error = 'Выберите непустой файл .litertlm';
    } catch (_) {
      error = 'Проверьте доступ к файлу и свободное место';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _delete(LocalModel model) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Удалить файл модели?'),
        content: const Text(
          'История сохранится. Чтобы продолжить чат, понадобится снова импортировать модель.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) await _load(remove: model);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .82,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(20),
          children: [
            Text('LiteRT-LM', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 8),
            const Text('Генерация на устройстве · CPU · только текст'),
            const SizedBox(height: 8),
            const Text(
              'Выберите модель или импортируйте доверенный файл .litertlm. Файл останется на устройстве. Синхронизация чатов работает по вашим настройкам.',
            ),
            const SizedBox(height: 16),
            if (busy) const LinearProgressIndicator(),
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            for (final model in models)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: Text(model.name),
                  subtitle: Text(model.key.substring(0, 12)),
                  onTap: busy ? null : () => Navigator.pop(context, model),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: L10n.t('Удалить'),
                    onPressed: busy ? null : () => _delete(model),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy ? null : () => _load(pick: true),
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('Импортировать .litertlm'),
            ),
          ],
        ),
      ),
    );
  }
}
