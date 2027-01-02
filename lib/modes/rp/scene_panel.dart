import 'package:flutter/material.dart' hide Text;

import '../../l10n_text.dart';
import '../../widgets/markdown_view.dart';
import 'roleplay.dart';

/// Owned by the mode sheet so scrolling a field out of view never loses edits.
class RpDraft {
  RpDraft(RpScene? initial)
    : roleCard = initial?.roleCard,
      personaCard = initial?.personaCard,
      scene = TextEditingController(text: initial?.scene),
      facts = TextEditingController(text: initial?.facts.join('\n'));

  RpCard? roleCard;
  RpCard? personaCard;
  final TextEditingController scene, facts;

  RpScene? get value => roleCard == null
      ? null
      : RpScene(
          roleCard: roleCard!,
          personaCard: personaCard,
          scene: scene.text.trim(),
          facts: facts.text
              .split('\n')
              .map((s) => s.trim())
              .where((s) => s.isNotEmpty)
              .toList(),
        );

  void dispose() {
    scene.dispose();
    facts.dispose();
  }
}

class RpPanel extends StatelessWidget {
  const RpPanel({
    super.key,
    required this.draft,
    required this.enabled,
    required this.pickRole,
    required this.pickPersona,
    required this.clearPersona,
    required this.changed,
  });
  final RpDraft draft;
  final bool enabled;
  final VoidCallback pickRole, pickPersona, clearPersona, changed;

  Widget _preview(
    BuildContext context,
    RpCard card, {
    Key? key,
    Widget? trailing,
  }) {
    return Card(
      key: key,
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
        trailing: trailing,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final role = draft.roleCard;
    final persona = draft.personaCard;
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
        Text('Роль', style: theme.textTheme.titleSmall),
        Text(
          'Персонаж, за которого играет ИИ',
          style: theme.textTheme.bodySmall,
        ),
        OutlinedButton.icon(
          key: const ValueKey('rp-library'),
          onPressed: enabled ? pickRole : null,
          icon: const Icon(Icons.theater_comedy_outlined),
          label: Text(role == null ? 'Выбрать роль' : 'Сменить роль'),
        ),
        if (role != null)
          _preview(context, role, key: const ValueKey('rp-role-preview')),
        const SizedBox(height: 16),
        Text('Персона', style: theme.textTheme.titleSmall),
        Text(
          'Персонаж, за которого играете вы',
          style: theme.textTheme.bodySmall,
        ),
        OutlinedButton.icon(
          key: const ValueKey('rp-persona-pick'),
          onPressed: enabled ? pickPersona : null,
          icon: const Icon(Icons.person_outline),
          label: Text(persona == null ? 'Выбрать персону' : 'Сменить персону'),
        ),
        if (persona != null)
          _preview(
            context,
            persona,
            key: const ValueKey('rp-persona-preview'),
            trailing: IconButton(
              key: const ValueKey('rp-persona-clear'),
              onPressed: enabled ? clearPersona : null,
              tooltip: L10n.t('Убрать персону'),
              icon: const Icon(Icons.close_rounded),
            ),
          )
        else
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Не выбрана — ИИ не будет знать о вашем персонаже.'),
          ),
        if (role != null) ...[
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
  const RpOpening({super.key, required this.scene, required this.edit});
  final RpScene scene;
  final VoidCallback edit;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = scene.roleCard;
    final persona = scene.personaCard;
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card.name, style: theme.textTheme.titleMedium),
                      if (persona != null)
                        Text(
                          L10n.tf('Персона: {name}', {'name': persona.name}),
                          style: theme.textTheme.bodySmall,
                        ),
                    ],
                  ),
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
