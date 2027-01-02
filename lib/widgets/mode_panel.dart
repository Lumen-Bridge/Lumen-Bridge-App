import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../modes/chat_mode.dart';
import '../modes/json_mode.dart';
import '../modes/mode_composer.dart';
import '../modes/mode_registry.dart';
import '../modes/rp/library.dart';
import '../modes/rp/roleplay.dart';
import '../modes/rp/scene_panel.dart';

Future<void> showModePanel(BuildContext context, ChatSession chat) {
  final state = context.read<AppState>();
  final panel = ChangeNotifierProvider.value(
    value: state,
    child: _ModePanel(chat: chat, state: state),
  );
  if (MediaQuery.sizeOf(context).width < 760) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(heightFactor: .9, child: panel),
      ),
    );
  }
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      alignment: Alignment.centerRight,
      insetPadding: const EdgeInsets.all(16),
      child: SizedBox(width: 430, height: double.infinity, child: panel),
    ),
  );
}

class _ModePanel extends StatefulWidget {
  const _ModePanel({required this.chat, required this.state});
  final ChatSession chat;
  final AppState state;

  @override
  State<_ModePanel> createState() => _ModePanelState();
}

class _ModePanelState extends State<_ModePanel> {
  late final initial = widget.chat.mode;
  late final migration = initial == null
      ? null
      : widget.state.modes.migrate(initial!);
  bool get migratingRoleplay =>
      initial != null &&
      initial!.id == Roleplay.key &&
      widget.state.modes.resolve(initial) == null &&
      migration != null;
  late final selectedIds = {for (final m in widget.chat.messages) m.id};
  late ChatMode selected = widget.state.modeEnabled(initial?.id ?? '')
      ? widget.state.modes.resolve(initial) ??
            (migratingRoleplay
                ? widget.state.modes.resolve(migration) ?? ModeRegistry.plain
                : ModeRegistry.plain)
      : ModeRegistry.plain;
  late final field = TextEditingController(
    text: initial?.settings[selected.fieldKey]?.toString() ?? '',
  );
  late final game = RpDraft(
    Roleplay.read(migratingRoleplay ? migration : initial),
  );
  Future<void> pickRole() async {
    final state = widget.state;
    final card = await showRpLibrary(
      context,
      cards: state.data.rpCards,
      save: state.saveRpCard,
      delete: state.deleteRpCard,
      pick: true,
      heading: 'Выберите роль',
    );
    if (mounted && card != null) setState(() => game.roleCard = card);
  }

  Future<void> pickPersona() async {
    final state = widget.state;
    final card = await showRpLibrary(
      context,
      cards: state.data.rpCards,
      save: state.saveRpCard,
      delete: state.deleteRpCard,
      pick: true,
      persona: true,
      heading: 'Выберите персону',
    );
    if (mounted && card != null) setState(() => game.personaCard = card);
  }

  final drafts = <JsonMode, Map<String, String>>{};
  bool get plain => selected == ModeRegistry.plain;

  void showPreview(ModeBinding binding, bool copy) {
    final source = widget.chat;
    final snapshot = ChatSession(
      id: source.id,
      serverId: source.serverId,
      systemPrompt: source.systemPrompt,
      maxTokens: source.maxTokens,
      mode: binding,
      messages: [
        for (final m in source.messages)
          if (!copy || selectedIds.contains(m.id)) m,
      ],
    );
    final limit = source.isLiteRt
        ? source.launch.contextLength
        : widget.state.contextUsage(source)?.limit;
    History rows;
    try {
      rows = ModeComposer.prepare(
        chat: snapshot,
        mode: selected,
        target: ChatMessage(id: newId(), role: 'assistant'),
        limit: limit,
        preview: true,
      ).history;
    } on ModeContextOverflow {
      rows = [];
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.all(14),
        title: const Text('Контекст сцены'),
        content: SizedBox(
          width: 540,
          child: rows.isEmpty
              ? const Text(
                  'Контекста недостаточно. Сократите запрос или инструкции режима.',
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: rows.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return const Text(
                        'До следующей реплики. При отправке история может сократиться.',
                      );
                    }
                    final row = rows[index - 1];
                    final body = row['content'];
                    final text = body is List
                        ? body
                              .map(
                                (p) => p['type'] == 'text'
                                    ? p['text']
                                    : L10n.t('Вложение'),
                              )
                              .join('\n')
                        : body.toString();
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            row['role'] as String,
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          SelectableText(text),
                        ],
                      ),
                    );
                  },
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    game.dispose();
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final chat = widget.chat;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final server = state.remoteForChat(chat);
    final busy = state.modeBusy(chat);
    final migrating = migratingRoleplay && selected is Roleplay;
    final unavailable =
        initial != null &&
        (!state.modeEnabled(initial!.id) ||
            (state.modes.resolve(initial) == null && !migrating));
    final stale = chat.mode != initial || state.activeChat != chat;
    final original = state.modes.resolve(initial);
    final package = selected is JsonMode ? selected as JsonMode : null;
    final values = package == null
        ? <String, String>{}
        : drafts.putIfAbsent(package, () {
            final saved = original == package
                ? initial?.settings['values']
                : null;
            return {
              for (final f in package.fields)
                f.id: saved is Map && saved[f.id] is String
                    ? saved[f.id] as String
                    : f.fallback,
            };
          });
    ModeBinding? candidate;
    String? preview;
    if (!plain) {
      try {
        final settings = selected is Roleplay
            ? game.value?.toJson() ?? const <String, Object?>{}
            : <String, Object?>{
                if (initial?.id == selected.id) ...initial!.settings,
                if (selected.fieldLabel != null)
                  selected.fieldKey: field.text.trim(),
              };
        candidate =
            package?.snapshot(values) ??
            state.modes.bind(selected.id, settings: settings);
        preview = [
          chat.systemPrompt.trim(),
          selected.instructions(candidate!.settings),
          selected.examples(candidate.settings),
        ].where((s) => s.isNotEmpty).join('\n\n');
      } catch (_) {
        candidate = null;
      }
    }
    final copy =
        !migrating &&
        (plain || candidate != null) &&
        state.requiresModeCopy(chat, candidate);
    final reviewOnly =
        busy &&
        initial != null &&
        !state.isGenerating(chat) &&
        candidate?.fingerprint == initial!.fingerprint;
    final valid =
        !stale && (!busy || reviewOnly) && (plain || candidate != null);
    void submit() {
      if (!valid) return;
      if (reviewOnly) {
        if (!state.approveMode(chat)) return;
      } else if (plain && initial == null) {
        Navigator.pop(context);
        return;
      } else if (migrating) {
        if (state.migrateMode(chat, candidate!) == null) return;
      } else if (state.applyMode(
            chat,
            candidate,
            selection: copy ? selectedIds : null,
          ) ==
          null) {
        return;
      }
      Navigator.pop(context);
    }

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 12, 10, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text('Режим чата', style: theme.textTheme.titleLarge),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 18),
              children: [
                if (unavailable)
                  const Text(
                    'Режим недоступен. Чат можно читать и экспортировать.',
                  ),
                if (migrating) ...[
                  const Text(
                    'Режим обновлён до новой версии: проверьте роль, персону и сцену, затем нажмите «Применить».',
                  ),
                  const SizedBox(height: 8),
                ],
                if (busy && !reviewOnly)
                  const Text('Дождитесь завершения ответа'),
                if (stale)
                  const Text('Чат изменился. Откройте настройки заново.'),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final mode in {
                      ...state.modes.modes,
                      if (original is JsonMode) original,
                    })
                      if (mode == ModeRegistry.plain ||
                          state.modeEnabled(mode.id))
                        ChoiceChip(
                          showCheckmark: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          selected: mode == selected,
                          avatar: mode is Roleplay
                              ? const Icon(
                                  Icons.theater_comedy_outlined,
                                  size: 18,
                                )
                              : null,
                          label: Text(
                            mode == ModeRegistry.plain
                                ? 'Обычный чат'
                                : mode is JsonMode
                                ? '${mode.title} · JSON v${mode.version}'
                                : mode.title,
                          ),
                          onSelected: busy
                              ? null
                              : (_) => setState(() => selected = mode),
                        ),
                  ],
                ),
                if (package != null) ...[
                  Text(package.id),
                  for (final f in package.fields)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextFormField(
                        key: ValueKey((package, f.id)),
                        initialValue: values[f.id],
                        enabled: !busy,
                        maxLength: f.limit,
                        decoration: InputDecoration(
                          labelText: f.mandatory ? '${f.label} *' : f.label,
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (v) => setState(() => values[f.id] = v),
                      ),
                    ),
                  if (candidate == null)
                    const Text('Проверьте настройки режима'),
                ],
                if (selected is Roleplay && candidate != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('Контекст сцены'),
                    onPressed: () => showPreview(candidate!, copy),
                  ),
                if (selected is Roleplay)
                  RpPanel(
                    draft: game,
                    enabled: !busy,
                    pickRole: pickRole,
                    pickPersona: pickPersona,
                    clearPersona: () => setState(() => game.personaCard = null),
                    changed: () => setState(() {}),
                  ),
                if (!plain && selected.fieldLabel != null) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: field,
                    enabled: !busy,
                    maxLength: selected.fieldLimit,
                    decoration: InputDecoration(
                      labelText: L10n.t(selected.fieldLabel!),
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => FocusScope.of(context).unfocus(),
                  ),
                  if (field.text.trim().isNotEmpty && candidate == null)
                    const Text('Проверьте настройки режима'),
                ],
                if (!plain || copy) ...[
                  const SizedBox(height: 10),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                chat.isLiteRt
                                    ? Icons.smartphone_rounded
                                    : Icons.cloud_outlined,
                                size: 19,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  chat.isLiteRt
                                      ? 'LiteRT-LM'
                                      : server?.name ??
                                            L10n.t('Сервер не выбран'),
                                  style: theme.textTheme.titleSmall,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            chat.isLiteRt ? 'Генерация на устройстве' : 'При отправке сервер получит инструкции и историю чата.',
                            style: theme.textTheme.bodyMedium,
                          ),
                          if (!chat.isLiteRt && server != null)
                            Text(
                              Uri.tryParse(server.normalizedBase)?.host ?? '',
                              style: theme.textTheme.bodySmall,
                            ),
                          if (chat.model.isNotEmpty)
                            Text(chat.model, style: theme.textTheme.bodySmall),
                          if (chat.syncEnabled && !copy)
                            const Text(
                              'Настройки режима входят в синхронизацию чата.',
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
                if (preview != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Инструкции для модели',
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 6),
                  SelectableText(preview),
                  const SizedBox(height: 6),
                  Text(
                    L10n.tf('Оценка: {count} токенов', {
                      'count': estimateTokens(preview),
                    }),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
                if (copy && (plain || candidate != null)) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'Исходный чат сохранится. Синхронизация копии будет выключена.',
                  ),
                  if (chat.messages.isNotEmpty) ...[
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Перенести сообщения'),
                      value: selectedIds.isEmpty
                          ? false
                          : selectedIds.length == chat.messages.length
                          ? true
                          : null,
                      tristate: true,
                      onChanged: (_) => setState(() {
                        if (selectedIds.length == chat.messages.length) {
                          selectedIds.clear();
                        } else {
                          selectedIds.addAll(chat.messages.map((m) => m.id));
                        }
                      }),
                    ),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        L10n.tf('Выбрано сообщений: {count}', {
                          'count': selectedIds.length,
                        }),
                      ),
                      children: [
                        for (final m in chat.messages)
                          CheckboxListTile(
                            value: selectedIds.contains(m.id),
                            title: Text(
                              m.displayContent.isEmpty
                                  ? 'Вложение'
                                  : m.displayContent,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onChanged: (v) => setState(() {
                              if (v == true) {
                                selectedIds.add(m.id);
                              } else {
                                selectedIds.remove(m.id);
                              }
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                icon: Icon(copy ? Icons.copy_rounded : Icons.check_rounded),
                label: Text(
                  copy
                      ? (plain ? 'Создать обычную копию' : 'Создать копию')
                      : 'Применить',
                ),
                onPressed: valid ? submit : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
