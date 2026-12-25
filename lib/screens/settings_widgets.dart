part of 'settings_screen.dart';

class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.keys, required this.label});

  final String keys;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 66),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.7),
            ),
          ),
          child: Text(
            keys,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'JetBrainsMono',
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

String _fontLabel(AppFontFamily font) => switch (font) {
  AppFontFamily.system => L10n.t('Системный'),
  AppFontFamily.inter => 'Inter',
  AppFontFamily.manrope => 'Manrope',
  AppFontFamily.custom => L10n.t('Свой шрифт'),
};

Future<void> _importFont(BuildContext context) async {
  final state = context.read<AppState>();
  final result = await state.importCustomFont();
  if (!context.mounted || result.cancelled) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(result.error ?? L10n.t('Шрифт добавлен'))),
    );
}

Future<void> _removeFont(BuildContext context) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Удалить шрифт?'),
      content: const Text(
        'Файл будет удалён с этого устройства, интерфейс вернётся '
        'к системному шрифту.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Удалить'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;
  await context.read<AppState>().removeCustomFont();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('Шрифт удалён')));
}

class _SettingChoices<T extends Object> extends StatelessWidget {
  const _SettingChoices({
    required this.segments,
    required this.value,
    required this.onChanged,
  });
  final List<ButtonSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final segment in segments)
          ChoiceChip(
            avatar: value == segment.value ? null : segment.icon,
            label: segment.label!,
            selected: value == segment.value,
            onSelected: (selected) {
              if (selected) onChanged(segment.value);
            },
          ),
      ],
    );
  }
}

class _FontOption extends StatelessWidget {
  const _FontOption({
    required this.family,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String? family;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected
            ? scheme.primary.withValues(alpha: 0.10)
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: BoxConstraints(
              minWidth: MediaQuery.textScalerOf(context).scale(74) + 20,
            ),
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected
                    ? scheme.primary
                    : scheme.outlineVariant.withValues(alpha: 0.7),
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Aa',
                  style: TextStyle(
                    fontFamily: family,
                    fontSize: 22,
                    height: 1,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CustomFontTile extends StatelessWidget {
  const _CustomFontTile({
    required this.name,
    required this.selected,
    required this.onSelect,
    required this.onImport,
    required this.onRemove,
  });

  final String name;
  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onImport;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasFont = name.isNotEmpty;
    final narrow =
        MediaQuery.sizeOf(context).width < 380 ||
        MediaQuery.textScalerOf(context).scale(14) > 16;
    return Material(
      color: selected
          ? scheme.primary.withValues(alpha: 0.08)
          : scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: hasFont ? onSelect : onImport,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? scheme.primary
                  : scheme.outlineVariant.withValues(alpha: 0.7),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                hasFont
                    ? Icons.font_download_rounded
                    : Icons.font_download_outlined,
                size: 22,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hasFont ? name : 'Свой TTF-шрифт',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: selected ? scheme.primary : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasFont
                          ? (selected
                                ? 'Используется'
                                : 'Нажмите, чтобы применить')
                          : 'Файл хранится только на этом устройстве',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (hasFont) ...[
                IconButton(
                  onPressed: onImport,
                  icon: const Icon(Icons.upload_file_rounded, size: 19),
                  tooltip: L10n.t('Заменить шрифт'),
                  visualDensity: VisualDensity.compact,
                ),
                IconButton(
                  onPressed: onRemove,
                  icon: const Icon(Icons.delete_outline_rounded, size: 19),
                  tooltip: L10n.t('Удалить шрифт'),
                  color: scheme.onSurfaceVariant,
                  visualDensity: VisualDensity.compact,
                ),
              ] else if (narrow)
                IconButton(
                  onPressed: onImport,
                  tooltip: L10n.t('Импорт'),
                  icon: const Icon(Icons.upload_file_rounded),
                )
              else
                TextButton.icon(
                  onPressed: onImport,
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('Импорт'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _defaultsSummary(BuildContext context, AppData data) {
  final format = data.defaultResponseFormat;
  return [
    'T ${data.defaultTemperature.toStringAsFixed(2)}',
    'top_p ${data.defaultTopP.toStringAsFixed(2)}',
    if (data.defaultTopK > 0) 'top_k ${data.defaultTopK}',
    if (data.defaultRepeatPenalty != 1.0)
      'repeat ${data.defaultRepeatPenalty.toStringAsFixed(2)}',
    data.defaultMaxTokens > 0
        ? '${data.defaultMaxTokens} ${L10n.t('ток.')}'
        : L10n.t('без лимита'),
    data.defaultSystemPrompt.isEmpty
        ? L10n.t('без системного промпта')
        : L10n.t('есть системный промпт'),
    if (!format.isText)
      switch (format.mode) {
        ResponseFormatMode.json => 'JSON',
        ResponseFormatMode.jsonSchema => L10n.t('JSON по схеме'),
        ResponseFormatMode.grammar => 'GBNF',
        ResponseFormatMode.text => '',
      },
  ].join(' · ');
}

String _launchSummary(LaunchSettings launch, {String? presetName}) => [
  if (presetName != null && presetName.isNotEmpty)
    L10n.tf('пресет: {name}', {'name': presetName}),
  launch.loadOnDemand
      ? L10n.t('загрузка по требованию')
      : L10n.t('загрузка заранее'),
  L10n.tf('контекст: {value}', {'value': formatContext(launch.contextLength)}),
  if (launch.gpuRatio != null)
    L10n.tf('GPU: {value}', {'value': formatGpuRatio(launch.gpuRatio)}),
  L10n.tf('TTL: {value}', {'value': formatDuration(launch.ttlSeconds)}),
].join(' · ');

String? _defaultPresetName(AppData data) {
  for (final preset in data.launchPresets) {
    if (preset.id == data.defaultLaunchPresetId) return preset.name;
  }
  return null;
}

String _hostOf(String url) =>
    url.replaceFirst('http://', '').replaceFirst('https://', '');

bool get _canScanQr =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

Future<void> _shareAllServers(BuildContext context, AppState state) {
  return showServerShareSheet(context, servers: state.servers, all: true);
}

Future<void> _addRelayAccount(BuildContext context, AppState state) async {
  final result = await showRelayAccountDialog(context);
  if (result == null || !context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          L10n.tf('Аккаунт добавлен · устройств: {count}', {
            'count': result.devices,
          }),
        ),
      ),
    );
}

Future<void> _addServerAction(BuildContext context, String value) async {
  switch (value) {
    case 'add':
      await _editServer(context);
    case 'import':
      await showServerImportDialog(context);
    case 'scan':
      await _scanServerQr(context);
  }
}

Future<void> _scanServerQr(BuildContext context) async {
  final code = await Navigator.of(context)
      .push<String>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
  if (code == null || !context.mounted) return;
  await showServerImportDialog(context, initialCode: code);
}

Future<void> _editServer(BuildContext context, {ServerConfig? server}) async {
  final state = context.read<AppState>();
  final result = await showDialog<ServerConfig>(
    context: context,
    builder: (_) => ServerEditDialog(server: server),
  );
  if (result == null) return;
  if (server == null) {
    state.addServer(result);
  } else {
    state.updateServer(result);
  }
}

class _ServerGroupHeader extends StatelessWidget {
  const _ServerGroupHeader({required this.group});

  final ServerListGroup group;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final account = group.account;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 7),
      child: Row(
        children: [
          Icon(
            account == null ? Icons.dns_outlined : Icons.cloud_outlined,
            size: 16,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  group.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (group.subtitle.isNotEmpty)
                  Text(
                    group.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${group.servers.length}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerTile extends StatelessWidget {
  const _ServerTile({required this.server});

  final ServerConfig server;

  Future<void> _test(BuildContext context) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('Проверяю подключение…')),
    );
    final result = await state.refreshModels(server);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.error ??
              'Подключено. Доступно моделей: ${result.models.length}',
        ),
      ),
    );
  }

  Future<void> _connect(BuildContext context) async {
    final state = context.read<AppState>();
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(
        content: Text(L10n.tf('Подключаюсь к {name}…', {'name': server.name})),
      ),
    );
    final original = state.activeChat;
    final result = await state.connectToServer(server);
    if (!context.mounted) return;
    if (result.error == null &&
        original?.isLiteRt == true &&
        state.activeChat == original) {
      final create = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Открыть новый чат?'),
          content: Text(
            L10n.tf(
              'Новый чат будет использовать сервер {name}. История локального чата останется отдельно.',
              {'name': server.name},
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Остаться в чате'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Новый чат'),
            ),
          ],
        ),
      );
      if (!context.mounted) return;
      if (create == true &&
          state.activeChat == original &&
          state.activeServer?.id == server.id) {
        state.newChat();
      }
    }
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.error ??
              'Подключено. Доступно моделей: ${result.models.length}',
        ),
      ),
    );
  }

  void _disconnect(BuildContext context) {
    context.read<AppState>().disconnectServer();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(L10n.t('Отключено от сервера'))));
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final active = state.activeServer?.id == server.id;
    final count = state.modelsFor(server.id).length;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 6, 12),
        child: Row(
          children: [
            Icon(switch (server.protocol) {
              ServerProtocol.auto => Icons.auto_awesome_rounded,
              ServerProtocol.lmStudio => Icons.dns_rounded,
              ServerProtocol.colibri => Icons.memory_rounded,
              ServerProtocol.openAiChat ||
              ServerProtocol.openAiResponses => Icons.smart_toy_outlined,
              ServerProtocol.anthropic => Icons.psychology_outlined,
            }, color: active ? scheme.primary : scheme.onSurfaceVariant),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: state.isServerOnline(server.id)
                              ? AppColors.of(context).success
                              : scheme.error,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          server.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      if (active) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'подключён',
                            style: TextStyle(
                              fontSize: 10,
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      if (server.isExternal) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.tertiary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _protocolShortLabel(server.protocol),
                            style: TextStyle(
                              fontSize: 10,
                              color: scheme.tertiary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      if (server.relayAccountId.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondary.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            server.relayAccess == 'shared'
                                ? (server.relayOwner.isEmpty
                                      ? 'общий'
                                      : 'общий · ${server.relayOwner}')
                                : 'аккаунт',
                            style: TextStyle(
                              fontSize: 10,
                              color: scheme.secondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    serverLabel(server),
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (!server.isExternal)
                    Text(switch (server.connectionMode) {
                      ServerConnectionMode.local => L10n.t('Локально'),
                      ServerConnectionMode.relay => L10n.t('Только relay'),
                      ServerConnectionMode.mixed => L10n.tf(
                        'Смешанный · сейчас {value}',
                        {'value': state.transportName(server)},
                      ),
                    }, style: TextStyle(fontSize: 11, color: scheme.secondary)),
                  if (count > 0)
                    Text(
                      L10n.tf('Моделей: {count}', {'count': count}),
                      style: TextStyle(fontSize: 11, color: scheme.primary),
                    ),
                  if (server.supportsModelManagement && server.hasBridge)
                    Text(
                      L10n.tf('Мостик GPU: {host}', {
                        'host': _hostOf(server.normalizedBridge),
                      }),
                      style: TextStyle(fontSize: 11, color: scheme.tertiary),
                    ),
                  if (server.securityError != null)
                    Text(
                      server.securityError!,
                      style: TextStyle(fontSize: 11, color: scheme.error),
                    ),
                ],
              ),
            ),
            if (ServerShareCodec.supports(
                  server,
                  ServerShareMode.withoutRelay,
                ) ||
                ServerShareCodec.supports(server, ServerShareMode.withRelay))
              IconButton(
                onPressed: () => showServerShareSheet(
                  context,
                  servers: [server],
                  all: false,
                ),
                icon: const Icon(Icons.ios_share_rounded, size: 20),
                tooltip: L10n.t('Поделиться сервером'),
                visualDensity: VisualDensity.compact,
              ),
            PopupMenuButton<String>(
              onSelected: (value) async {
                switch (value) {
                  case 'connect':
                    await _connect(context);
                  case 'disconnect':
                    _disconnect(context);
                  case 'test':
                    await _test(context);
                  case 'colibri':
                    await showColibriPanel(context, server: server);
                  case 'transport':
                    state.setTransport(server, relay: !server.usesRelay);
                  case 'edit':
                    await _editServer(context, server: server);
                  case 'delete':
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Удалить сервер?'),
                        content: Text(
                          L10n.tf(
                            '«{name}» будет удалён из списка. История чатов сохранится.',
                            {'name': server.name},
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                            child: const Text('Отмена'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(dialogContext, true),
                            child: const Text('Удалить'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed == true) state.deleteServer(server.id);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: active ? 'disconnect' : 'connect',
                  child: Row(
                    children: [
                      Icon(
                        active ? Icons.link_off_rounded : Icons.link_rounded,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Text(active ? 'Отключиться' : 'Подключиться'),
                    ],
                  ),
                ),
                const PopupMenuItem(value: 'test', child: Text('Проверить')),
                if (server.effectiveProtocol == ServerProtocol.colibri)
                  const PopupMenuItem(value: 'colibri', child: Text('colibri')),
                if (server.connectionMode == ServerConnectionMode.mixed &&
                    server.relayConfigured)
                  PopupMenuItem(
                    value: 'transport',
                    child: Text(
                      server.usesRelay
                          ? L10n.t('Переключить на LAN')
                          : L10n.t('Переключить на relay'),
                    ),
                  ),
                const PopupMenuItem(value: 'edit', child: Text('Изменить')),
                const PopupMenuItem(value: 'delete', child: Text('Удалить')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _protocolShortLabel(ServerProtocol protocol) => switch (protocol) {
  ServerProtocol.auto => 'Авто',
  ServerProtocol.lmStudio => 'LM Studio',
  ServerProtocol.colibri => 'colibri',
  ServerProtocol.openAiChat => 'OpenAI',
  ServerProtocol.openAiResponses => 'OpenAI Responses',
  ServerProtocol.anthropic => 'Anthropic',
};

class _RelayAccountTile extends StatelessWidget {
  const _RelayAccountTile({required this.account});

  final RelayAccount account;

  Future<void> _sync(BuildContext context) async {
    final state = context.read<AppState>();
    final result = await state.syncRelayAccount(account);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            result.ok
                ? L10n.tf('Устройств: {count}', {'count': result.devices})
                : result.error ?? L10n.t('Не удалось обновить аккаунт'),
          ),
        ),
      );
  }

  Future<void> _pairingCode(BuildContext context) async {
    final state = context.read<AppState>();
    try {
      final pairing = await state.createPairingCode(account);
      if (!context.mounted) return;
      final relay = pairing.relayUrl.isNotEmpty
          ? pairing.relayUrl
          : account.normalizedUrl;
      final minutes = pairing.expiresAt
          .difference(DateTime.now())
          .inMinutes
          .clamp(0, 10);
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Подключить сервер'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L10n.tf(
                  'Введите код на сервере. Он действует {minutes} мин и '
                  'срабатывает один раз.',
                  {'minutes': minutes},
                ),
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 14),
              SelectableText(
                pairing.code,
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                L10n.t('Команда на сервере:'),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 4),
              SelectableText(
                'lm-relay-agent enroll --relay $relay --code ${pairing.code}',
                style: const TextStyle(fontSize: 11.5),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: pairing.code));
                Navigator.pop(dialogContext);
              },
              child: const Text('Скопировать'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Закрыть'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('$error')));
    }
  }

  Future<void> _remove(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить аккаунт relay?'),
        content: const Text(
          'Серверы, созданные этим аккаунтом, будут удалены. '
          'История чатов сохранится.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await context.read<AppState>().removeRelayAccount(account);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final devices = state.servers
        .where((server) => server.relayAccountId == account.id)
        .length;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.cloud_done_outlined),
        title: Text(
          account.username.isEmpty ? account.url : account.username,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${account.normalizedUrl.replaceFirst('https://', '')} · '
          '${L10n.tf('устройств: {count}', {'count': devices})}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (value) {
            if (value == 'pair') {
              _pairingCode(context);
            } else if (value == 'sync') {
              _sync(context);
            } else if (value == 'remove') {
              _remove(context);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'pair',
              child: Text(L10n.t('Подключить сервер')),
            ),
            PopupMenuItem(
              value: 'sync',
              child: Text(L10n.t('Обновить устройства')),
            ),
            PopupMenuItem(
              value: 'remove',
              child: Text(
                L10n.t('Удалить аккаунт'),
                style: TextStyle(color: scheme.error),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Row(
        children: [
          Text(
            L10n.t(title).toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              letterSpacing: 0.8,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text);

  final String number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.16),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}
