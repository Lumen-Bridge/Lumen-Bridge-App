import 'package:flutter/material.dart' hide Text;

import '../../l10n_text.dart';
import '../../widgets/markdown_view.dart';
import 'roleplay.dart';

/// Owned by the mode sheet so scrolling a field out of view never loses edits.
class RpDraft {
  RpDraft(RpScene? initial)
    : card = initial?.card,
      role = TextEditingController(text: initial?.role),
      scene = TextEditingController(text: initial?.scene),
      facts = TextEditingController(text: initial?.facts.join('\n'));

  RpCard? card;
  final TextEditingController role, scene, facts;

  RpScene? get value => card == null
      ? null
      : RpScene(
          card: card!,
          role: role.text.trim(),
          scene: scene.text.trim(),
          facts: facts.text
              .split('\n')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(),
        );
  void dispose() {
    role.dispose();
    scene.dispose();
    facts.dispose();
  }
}

class RpPanel extends StatelessWidget {
  const RpPanel({
    super.key,
    required this.draft,
    required this.enabled,
    required this.pick,
    required this.changed,
  });
  final RpDraft draft;
  final bool enabled;
  final VoidCallback pick, changed;
  @override
  Widget build(BuildContext context) {
    final card = draft.card;
    Widget field(
      String key,
      String label,
      TextEditingController controller,
      int limit, {
      String? hint,
    }) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
        key: ValueKey('rp-$key'),
        controller: controller,
        enabled: enabled,
        minLines: 2,
        maxLines: 6,
        maxLength: limit,
        onChanged: (_) => changed(),
        decoration: InputDecoration(
          labelText: L10n.t(label),
          helperText: hint == null ? null : L10n.t(hint),
          helperMaxLines: 2,
          border: const OutlineInputBorder(),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('rp-library'),
          onPressed: enabled ? pick : null,
          icon: const Icon(Icons.people_outline),
          label: Text(card == null ? 'Выбрать персонажа' : 'Сменить персонажа'),
        ),
        if (card != null) ...[
          Card(
            margin: const EdgeInsets.only(top: 10),
            child: ListTile(
              leading: const Icon(Icons.theater_comedy_outlined),
              title: Text(card.name),
              subtitle: card.description.isEmpty
                  ? null
                  : Text(
                      card.description,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
          ),
          field('role', 'Ваша роль', draft.role, RpScene.roleLimit),
          field('scene', 'Текущая сцена', draft.scene, RpScene.sceneLimit),
          field(
            'facts',
            'Закреплённые факты',
            draft.facts,
            RpScene.factsLimit,
            hint: 'По одному факту на строку. Память меняется вручную.',
          ),
        ],
      ],
    );
  }
}

class RpOpening extends StatelessWidget {
  const RpOpening({super.key, required this.card, required this.edit});
  final RpCard card;
  final VoidCallback edit;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.theater_comedy_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(card.name, style: theme.textTheme.titleMedium),
                ),
                IconButton(
                  onPressed: edit,
                  tooltip: L10n.t('Настроить сцену'),
                  icon: const Icon(Icons.tune_rounded),
                ),
              ],
            ),
            if (card.greeting.isNotEmpty)
              MarkdownView(card.greeting, allowImages: false)
            else
              const Text(
                'Начните игру с первой реплики. Действия можно выделять *звёздочками*.',
              ),
          ],
        ),
      ),
    );
  }
}
