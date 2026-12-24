import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../l10n.dart';
import '../modes/json_mode.dart';

void _error(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(L10n.t(message))));
}

Future<void> reviewPackage(
  BuildContext context,
  AppState state,
  JsonMode mode,
) async {
  final old = state.installedPackage(mode.id);
  if (old != null && !mode.newerThan(old)) {
    _error(context, 'Для обновления нужна более новая версия');
    return;
  }
  final before = old == null
      ? <String, dynamic>{}
      : jsonDecode(old.source) as Map<String, dynamic>;
  final after = jsonDecode(mode.source) as Map<String, dynamic>;
  String display(dynamic value) => value is String
      ? value
      : const JsonEncoder.withIndent('  ').convert(value);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        L10n.t(old == null ? 'Установить режим?' : 'Обновить режим?'),
      ),
      content: SizedBox(
        width: 510,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L10n.t(
                  'Проверьте инструкции. Они влияют на ответы модели. Авторство не проверено.',
                ),
              ),
              if (old != null)
                Text(
                  L10n.t(
                    'Существующие чаты сохранят свою версию. Изменения отмечены знаками − и +.',
                  ),
                ),
              for (final key in {...after.keys, ...before.keys}) ...[
                const SizedBox(height: 12),
                Text(key, style: Theme.of(ctx).textTheme.titleSmall),
                if (old != null &&
                    jsonEncode(before[key]) != jsonEncode(after[key])) ...[
                  if (before.containsKey(key))
                    SelectableText(
                      '− ${display(before[key])}',
                      style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                    ),
                  if (after.containsKey(key))
                    SelectableText('+ ${display(after[key])}'),
                ] else
                  SelectableText(display(after[key])),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(L10n.t('Отмена')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(L10n.t(old == null ? 'Установить' : 'Обновить режим')),
        ),
      ],
    ),
  );
  if (context.mounted &&
      confirmed == true &&
      !state.installPackage(mode, previous: old)) {
    _error(context, 'Не удалось изменить режим');
  }
}

class PackageManager extends StatelessWidget {
  const PackageManager({super.key, required this.state});
  final AppState state;

  Future<void> _pick(BuildContext context) async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (file == null) return;
      if ((await file.length() ?? 0) > JsonMode.maxBytes) {
        throw const FormatException();
      }
      final mode = JsonMode.parse(await file.readAsBytes());
      if (context.mounted) await reviewPackage(context, state, mode);
    } catch (_) {
      if (context.mounted) {
        _error(
          context,
          'Не удалось прочитать режим. Проверьте формат JSON и размер до 256 КиБ.',
        );
      }
    }
  }

  Future<void> _remove(BuildContext context, JsonMode mode) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(mode.id),
        content: Text(
          L10n.t(
            'Удалить все версии режима? Чаты останутся доступны для чтения и экспорта.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(L10n.t('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L10n.t('Удалить')),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true && !state.removePackage(mode)) {
      _error(context, 'Не удалось изменить режим');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      Card(
        child: ListTile(
          leading: const Icon(Icons.extension_outlined),
          title: Text(L10n.t('Установить или обновить режим')),
          subtitle: const Text('*.lumen-mode.json'),
          onTap: () => _pick(context),
        ),
      ),
      for (final mode in state.modes.modes.whereType<JsonMode>())
        Card(
          child: Column(
            children: [
              SwitchListTile.adaptive(
                title: Text(mode.title),
                subtitle: Text('${mode.id} · v${mode.version}'),
                value: state.modeEnabled(mode.id),
                onChanged: state.data.chatModesEnabled
                    ? (v) => state.setModesEnabled(v, id: mode.id)
                    : null,
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: L10n.t('Экспорт'),
                    icon: const Icon(Icons.ios_share),
                    onPressed: () async {
                      final file = await state.exportPackage(mode);
                      if (file == null && context.mounted) {
                        _error(context, 'Ошибка экспорта');
                      }
                    },
                  ),
                  IconButton(
                    tooltip: L10n.t('Удалить'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _remove(context, mode),
                  ),
                ],
              ),
            ],
          ),
        ),
    ],
  );
}
