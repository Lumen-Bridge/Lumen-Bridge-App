import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../format_utils.dart';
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
  bool? cacheEnabled;
  String? error;
  int? total;
  int? copied;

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
      total = null;
      copied = null;
    });
    try {
      if (pick) {
        final file = await FilePicker.pickFile(
          androidOptions: const FilePickerAndroidOptions(
            safOptions: AndroidSAFOptions(
              copyToCache: false,
              persistGrant: false,
            ),
          ),
        );
        if (!mounted) return;
        if (file != null) {
          final size = await file.length();
          if (!mounted) return;
          setState(() {
            total = size != null && size > 0 ? size : null;
            copied = 0;
          });
          await ModelStore.import(
            name: file.name,
            uri: file.uri,
            size: total,
            onProgress: (bytes) {
              if (mounted) setState(() => copied = bytes);
            },
          );
        }
      }
      if (remove != null) await ModelStore.remove(remove.key);
      models = await ModelStore.installed();
      cacheEnabled = await ModelStore.cacheEnabled();
    } on PlatformException catch (e) {
      error = switch (e.code) {
        'space' => 'Недостаточно места для импорта модели',
        'busy' => 'Локальная модель занята',
        'importBusy' => 'Импорт модели уже выполняется',
        'invalid' => 'Файл модели повреждён. Повторите импорт.',
        'version' => 'Эта версия файла LiteRT-LM не поддерживается',
        'access' => 'Нет доступа к файлу. Выберите его заново.',
        _ => 'Проверьте доступ к файлу и свободное место',
      };
    } catch (_) {
      error = 'Проверьте доступ к файлу и свободное место';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _configure({bool? cache, LocalModel? selected}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
      copied = null;
    });
    try {
      if (cache != null) {
        await ModelStore.setCacheEnabled(cache);
        cacheEnabled = cache;
      } else if (selected != null) {
        await ModelStore.select(selected.key);
        if (mounted) Navigator.pop(context, selected);
      }
    } catch (_) {
      error = 'Не удалось изменить настройки LiteRT-LM';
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
    final state = context.watch<AppState>();
    final mode = state.data.liteRtMode;
    final disabled = mode == LiteRtMode.disabled;
    final theme = Theme.of(context);
    final fraction = total == null || copied == null
        ? null
        : (copied! / total!).clamp(0.0, 1.0);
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
            const Text('Генерация на устройстве · только текст'),
            const SizedBox(height: 12),
            SegmentedButton<LiteRtMode>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: LiteRtMode.cpu, label: Text('CPU')),
                ButtonSegment(value: LiteRtMode.gpu, label: Text('GPU')),
                ButtonSegment(value: LiteRtMode.disabled, label: Text('Выкл.')),
              ],
              selected: {mode},
              onSelectionChanged: busy
                  ? null
                  : (values) => state.setLiteRtMode(values.single),
            ),
            const SizedBox(height: 8),
            if (mode == LiteRtMode.gpu)
              const Text(
                'GPU экспериментальный. При ошибке до начала ответа приложение повторит запрос на CPU.',
              ),
            if (disabled)
              const Text(
                'Локальная генерация отключена. Чаты и файлы моделей сохранены.',
              ),
            const SizedBox(height: 8),
            const Text(
              'Выберите модель или импортируйте доверенный файл .litertlm. Файл останется на устройстве. Синхронизация чатов работает по вашим настройкам.',
            ),
            if (!disabled && cacheEnabled != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Быстрый повторный запуск'),
                subtitle: const Text(
                  'Экспериментально. Хранить одну модель в памяти до 2 минут после ответа. При нехватке памяти Android выгрузит её раньше.',
                ),
                value: cacheEnabled!,
                onChanged: busy ? null : (value) => _configure(cache: value),
              ),
            const SizedBox(height: 16),
            if (busy) ...[
              LinearProgressIndicator(value: fraction),
              if (copied != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    fraction == null
                        ? formatSize(copied)
                        : '${(fraction * 100).floor()}% · ${formatSize(copied)} / ${formatSize(total)}',
                  ),
                ),
            ],
            if (error != null)
              Text(error!, style: TextStyle(color: theme.colorScheme.error)),
            for (final model in models)
              ValueListenableBuilder<String?>(
                valueListenable: ModelStore.activeKey,
                builder: (_, key, _) => Card(
                  child: ListTile(
                    leading: const Icon(Icons.memory_rounded),
                    title: Text(model.name),
                    subtitle: Text(
                      key == model.key
                          ? 'Локальная модель занята'
                          : '${formatSize(model.bytes)} · ${model.key.substring(0, 12)}',
                    ),
                    onTap: busy || disabled
                        ? null
                        : () => _configure(selected: model),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: L10n.t('Удалить'),
                      onPressed: busy || key == model.key
                          ? null
                          : () => _delete(model),
                    ),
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
