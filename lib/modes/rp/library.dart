import 'package:flutter/material.dart' hide Text;

import '../../l10n_text.dart';
import 'roleplay.dart';

Future<RpCard?> showRpLibrary(
  BuildContext context, {
  required Map<String, RpCard> cards,
  required void Function(RpCard, {String? id}) save,
  required ValueChanged<String> delete,
  bool pick = false,
}) => showDialog<RpCard>(
  context: context,
  builder: (context) => StatefulBuilder(
    builder: (context, refresh) {
      Future<void> edit([String? id]) async {
        final result = await showDialog<RpCard>(
          context: context,
          builder: (_) => _Editor(card: cards[id]),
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
            title: const Text('Удалить персонажа?'),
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

      return Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: SizedBox(
          width: 500,
          height: 560,
          child: Column(
            children: [
              ListTile(
                title: Text(
                  'Персонажи',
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
                    ? const Center(child: Text('Создайте первого персонажа'))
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
                  label: const Text('Новый персонаж'),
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
  const _Editor({this.card});
  final RpCard? card;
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
  late final fields = {
    for (final key in labels.keys)
      key: TextEditingController(text: widget.card?.toJson()[key]),
  };

  @override
  void dispose() {
    for (final c in fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = RpCard.parse(
      fields.map((key, c) => MapEntry(key, c.text.trim())),
    );
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
      scrollable: true,
      title: Text(
        widget.card == null ? 'Новый персонаж' : 'Редактировать персонажа',
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final key in labels.keys)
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
