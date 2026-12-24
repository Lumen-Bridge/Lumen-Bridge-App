import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../modes/chat_mode.dart';
import '../modes/mode_registry.dart';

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
  late final selectedIds = {for (final m in widget.chat.messages) m.id};
  late ChatMode selected = widget.state.modeEnabled(initial?.id ?? '')
      ? widget.state.modes.resolve(initial) ?? ModeRegistry.plain
      : ModeRegistry.plain;
  late final field = TextEditingController(
    text: initial?.settings[selected.fieldKey]?.toString() ?? '',
  );
  bool get plain => selected == ModeRegistry.plain;

  @override
  void dispose() {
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
    final unavailable =
        initial != null &&
        (!state.modeEnabled(initial!.id) ||
            state.modes.resolve(initial) == null);
    final stale = chat.mode != initial || state.activeChat != chat;
    ModeBinding? candidate;
    String? preview;
    if (!plain) {
      try {
        final settings = <String, Object?>{
          if (initial?.id == selected.id) ...initial!.settings,
          if (selected.fieldLabel != null) selected.fieldKey: field.text.trim(),
        };
        candidate = state.modes.bind(selected.id, settings: settings);
        preview = [
          chat.systemPrompt.trim(),
          selected.instructions(settings),
          selected.examples(settings),
        ].where((s) => s.isNotEmpty).join('\n\n');
      } catch (_) {
        candidate = null;
      }
    }
    final copy =
        (plain || candidate != null) && state.requiresModeCopy(chat, candidate);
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
                if (busy && !reviewOnly)
                  const Text('Дождитесь завершения ответа'),
                if (stale)
                  const Text('Чат изменился. Откройте настройки заново.'),
                for (final mode in state.modes.modes)
                  if (mode == ModeRegistry.plain || state.modeEnabled(mode.id))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Material(
                        color: mode == selected
                            ? colors.secondaryContainer
                            : colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(16),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          enabled: !busy,
                          selected: mode == selected,
                          selectedColor: colors.onSecondaryContainer,
                          leading: Icon(
                            mode == ModeRegistry.plain
                                ? Icons.chat_bubble_outline_rounded
                                : Icons.record_voice_over_outlined,
                          ),
                          title: Text(
                            mode == ModeRegistry.plain
                                ? 'Обычный чат'
                                : mode.title,
                          ),
                          trailing: Icon(
                            mode == selected
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                          ),
                          onTap: () => setState(() => selected = mode),
                        ),
                      ),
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
