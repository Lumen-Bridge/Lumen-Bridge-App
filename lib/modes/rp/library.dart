import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../l10n_text.dart';
import 'roleplay.dart';

Future<RpCard?> showRpLibrary(
  BuildContext context, {
  required Map<String, RpCard> cards,
  required void Function(RpCard, {String? id}) save,
  required ValueChanged<String> delete,
  bool pick = false,
  bool persona = false,
  String? heading,
}) => showDialog<RpCard>(
  context: context,
  builder: (context) => StatefulBuilder(
    builder: (context, refresh) {
      Future<void> edit([String? id]) async {
        final result = await showDialog<RpCard>(
          context: context,
          builder: (_) => _Editor(card: cards[id], personaOnly: persona),
        );
        if (!context.mounted || result == null) return;
        save(result, id: id);
        if (pick && id == null) {
          Navigator.pop(context, result);
        } else {
          refresh(() {});
        }
      }

      Future<void> remove(String id) async {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(persona ? 'Удалить персону?' : 'Удалить персонажа?'),
            content: const Text(
              'Карточка исчезнет из библиотеки. Начатые игры сохранятся.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Отмена'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Удалить'),
              ),
            ],
          ),
        );
        if (context.mounted && ok == true) {
          delete(id);
          refresh(() {});
        }
      }

      final newLabel = persona ? 'Новая персона' : 'Новый персонаж';
      return Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: SizedBox(
          width: 500,
          height: 620,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  heading ?? 'Карточки персонажей',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                trailing: CloseButton(onPressed: () => Navigator.pop(context)),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18),
                child: Text(
                  'Библиотека хранится на этом устройстве. В чат попадёт только выбранная карточка.',
                ),
              ),
              Expanded(
                child: cards.isEmpty
                    ? Center(
                        child: Text(
                          persona
                              ? 'Создайте первую персону'
                              : 'Создайте первого персонажа',
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        children: [
                          for (final entry in cards.entries)
                            ListTile(
                              leading: const CircleAvatar(
                                child: Icon(Icons.theater_comedy_outlined),
                              ),
                              title: Text(
                                entry.value.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: entry.value.description.isEmpty
                                  ? null
                                  : Text(
                                      entry.value.description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                              onTap: () => pick
                                  ? Navigator.pop(context, entry.value)
                                  : edit(entry.key),
                              trailing: PopupMenuButton<String>(
                                onSelected: (action) => action == 'edit'
                                    ? edit(entry.key)
                                    : remove(entry.key),
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Редактировать'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Удалить'),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: () => edit(),
                  icon: const Icon(Icons.add),
                  label: Text(newLabel),
                ),
              ),
            ],
          ),
        ),
      );
    },
  ),
);

class _Editor extends StatefulWidget {
  const _Editor({this.card, this.personaOnly = false});
  final RpCard? card;
  final bool personaOnly;
  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  static const labels = {
    'name': 'Имя персонажа',
    'description': 'Характер и биография',
    'voice': 'Манера речи',
    'greeting': 'Вступление',
    'example': 'Пример диалога',
  };
  static const personaLabels = ['name', 'description', 'voice'];

  late final fields = {
    for (final key in labels.keys)
      key: TextEditingController(text: widget.card?.toJson()[key]),
  };
  final _aiPrompt = TextEditingController();
  bool _aiBusy = false;
  String? _aiError;
  String? _aiInfo;

  List<String> get _visibleKeys =>
      widget.personaOnly ? personaLabels : labels.keys.toList();

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    _aiPrompt.dispose();
    super.dispose();
  }

  Future<void> _runAssistant() async {
    final state = context.read<AppState>();
    final prompt = _aiPrompt.text.trim();
    if (prompt.isEmpty) {
      setState(() {
        _aiError = 'Опишите персонажа или напишите, что изменить.';
        _aiInfo = null;
      });
      return;
    }
    RpCard? current;
    try {
      current = RpCard.parse(
        fields.map((key, c) => MapEntry(key, c.text.trim())),
      );
    } catch (_) {
      current = null;
    }
    current ??= widget.card;
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiInfo = null;
    });
    try {
      final card = await state.generateRpCard(
        description: prompt,
        current: widget.card == null ? null : current,
        persona: widget.personaOnly,
      );
      if (!mounted) return;
      final json = card.toJson();
      setState(() {
        for (final key in _visibleKeys) {
          fields[key]!.text = json[key]!;
        }
        _aiInfo = 'Карточка заполнена. Проверьте поля и нажмите «Сохранить».';
      });
    } on RpAssistantException catch (error) {
      if (mounted) {
        setState(() {
          _aiError = error.message;
          _aiInfo = null;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _aiError = 'Не удалось получить карточку: $error';
          _aiInfo = null;
        });
      }
    } finally {
      if (mounted) setState(() => _aiBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = context.watch<AppState>();
    final target = state.rpAssistantTarget;
    final card = RpCard.parse(
      fields.map((key, c) => MapEntry(key, c.text.trim())),
    );
    final title = widget.card == null
        ? (widget.personaOnly ? 'Новая персона' : 'Новый персонаж')
        : (widget.personaOnly
              ? 'Редактировать персону'
              : 'Редактировать персонажа');
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      scrollable: true,
      title: Text(title),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final key in _visibleKeys)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: TextField(
                  key: ValueKey('rp-$key'),
                  controller: fields[key],
                  maxLength: RpCard.limits[key],
                  minLines: key == 'name' ? 1 : 2,
                  maxLines: key == 'name' ? 1 : 6,
                  decoration: InputDecoration(
                    labelText: L10n.t(labels[key]!),
                    border: const OutlineInputBorder(),
                    helperText: key == 'name'
                        ? L10n.t('Обязательное поле')
                        : key == 'greeting'
                        ? L10n.t('Появится в начале игры')
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            const Divider(height: 30),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('ИИ-помощник', style: theme.textTheme.titleSmall),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                target == null
                    ? 'Нет доступной модели. Откройте чат с выбранной моделью или подключите сервер.'
                    : 'Модель: ${target.label}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('rp-ai-prompt'),
              controller: _aiPrompt,
              enabled: !_aiBusy,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: widget.card == null
                    ? (widget.personaOnly
                          ? 'Опишите персону'
                          : 'Опишите персонажа')
                    : 'Что изменить?',
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (_aiError != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _aiError!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
            if (_aiInfo != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_aiInfo!, style: theme.textTheme.bodySmall),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey('rp-ai-run'),
                    onPressed:
                        _aiBusy ||
                            target == null ||
                            _aiPrompt.text.trim().isEmpty
                        ? null
                        : _runAssistant,
                    icon: _aiBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.auto_awesome_rounded),
                    label: Text(
                      _aiBusy
                          ? 'Генерация…'
                          : (widget.card == null
                                ? 'Создать по описанию'
                                : 'Изменить с помощью ИИ'),
                    ),
                  ),
                ),
                if (_aiBusy) ...[
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('rp-ai-cancel'),
                    onPressed: state.cancelRpAssistant,
                    tooltip: L10n.t('Остановить'),
                    icon: const Icon(Icons.stop_rounded),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: card == null ? null : () => Navigator.pop(context, card),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }
}
