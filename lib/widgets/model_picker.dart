import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../api.dart';
import '../app_state.dart';
import '../format_utils.dart';
import '../l10n_text.dart';
import '../models.dart';
import 'connection_status.dart';

typedef ModelChoice = ({ServerConfig server, String model});

/// During setup, the server can be a draft. Do not write to the current
/// conversation or server list until the user confirms a choice.
Future<ModelChoice?> pickModel(
  BuildContext context, {
  ServerConfig? setupServer,
}) {
  return showModalBottomSheet<ModelChoice>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ModelPickerSheet(setupServer: setupServer),
  );
}

Future<bool> showModelPicker(BuildContext context) async {
  final state = context.read<AppState>();
  final chat = state.activeChat;
  if (chat == null) return false;
  final choice = await pickModel(context);
  if (!context.mounted || choice == null || state.activeChat != chat) {
    return false;
  }
  final server = state.serverById(choice.server.id);
  if (server == null || server.relayAccessLost) return false;
  state.setChatServer(chat, server);
  state.setChatModel(chat, choice.model);
  return true;
}

class _ModelPickerSheet extends StatefulWidget {
  const _ModelPickerSheet({this.setupServer});
  final ServerConfig? setupServer;

  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  late String _serverId;
  List<LmModelInfo> _models = const [];
  int _request = 0;
  String _query = '';
  String? _error;
  String? _warning;
  bool _loading = false;
  bool _offline = false;
  bool _onlyLoaded = false;
  bool _onlyVision = false;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _serverId =
        widget.setupServer?.id ??
        state.activeChat?.serverId ??
        state.activeServer?.id ??
        '';
    if (widget.setupServer == null) _models = state.modelsFor(_serverId);
    _load();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final server =
        widget.setupServer ?? state.serverById(_serverId) ?? state.activeServer;
    if (server == null) return;
    if (mounted) {
      setState(() {
        _serverId = server.id;
        _loading = true;
        _error = null;
        _warning = null;
      });
    }
    final request = ++_request;
    ModelFetchResult result;
    try {
      result = await state.refreshModels(server);
    } catch (error) {
      result = ModelFetchResult(
        error: error is ApiException
            ? error.message
            : friendlyNetworkError(error),
        statusCode: error is ApiException ? error.statusCode : null,
      );
    }
    if (!mounted || request != _request) return;
    setState(() {
      _loading = false;
      _models = result.models;
      _offline = result.error != null && !state.isServerOnline(server.id);
      _error = result.statusCode == 401 && !server.usesRelay
          ? L10n.t('Проверьте API-ключ или токен сервера (401).')
          : result.error;
      _warning = result.warning;
    });
  }

  void _choose(String model) {
    final server =
        widget.setupServer ?? context.read<AppState>().serverById(_serverId);
    if (server == null || server.relayAccessLost) return;
    Navigator.of(context).pop((server: server, model: model));
  }

  Future<void> _enterModelId() async {
    final state = context.read<AppState>();
    final server = widget.setupServer ?? state.serverById(_serverId);
    final chat = state.activeChat;
    var typed =
        widget.setupServer == null && chat != null && chat.serverId == _serverId
        ? chat.model
        : server?.defaultModel ?? '';
    final id = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(L10n.t('ID модели')),
        content: TextFormField(
          initialValue: typed,
          onChanged: (value) => typed = value,
          autofocus: true,
          autocorrect: false,
          decoration: InputDecoration(
            hintText: server?.protocol == ServerProtocol.anthropic
                ? 'claude-sonnet-4-20250514'
                : 'gpt-4.1-mini',
            helperText: L10n.t(
              'Можно ввести ID вручную, если список моделей недоступен.',
            ),
          ),
          onFieldSubmitted: (value) => Navigator.pop(dialogContext, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(L10n.t('Отмена')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, typed),
            child: Text(L10n.t('Выбрать')),
          ),
        ],
      ),
    );
    final value = id?.trim() ?? '';
    if (value.isNotEmpty && mounted) _choose(value);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final chat = widget.setupServer == null ? state.activeChat : null;
    final server =
        widget.setupServer ?? state.serverById(_serverId) ?? state.activeServer;
    final external = server?.isExternal ?? false;
    final isColibri = server?.isColibri ?? false;
    final currentMissing =
        chat != null &&
        chat.serverId == _serverId &&
        chat.model.isNotEmpty &&
        !_models.any((model) => model.key == chat.model);
    final query = _query.toLowerCase();
    final filtered = _models
        .where((m) => m.isLlm)
        .where((m) => !_onlyLoaded || m.isLoaded)
        .where((m) => !_onlyVision || m.vision)
        .where(
          (m) =>
              query.isEmpty ||
              m.displayName.toLowerCase().contains(query) ||
              m.key.toLowerCase().contains(query),
        )
        .toList();

    return FractionallySizedBox(
      heightFactor: 0.85,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          0,
          16,
          12 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: CustomScrollView(
          slivers: [
            SliverList.list(
              children: [
                if (widget.setupServer != null) const SetupStep(3),
                Row(
                  children: [
                    if (widget.setupServer != null) const BackButton(),
                    Expanded(
                      child: Text(
                        widget.setupServer == null
                            ? 'Модель'
                            : 'Выберите модель',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      onPressed: _loading ? null : _load,
                      icon: _loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                      tooltip: L10n.t('Обновить список'),
                    ),
                  ],
                ),
                ConnectionStatus(
                  source: sourceLabel(server),
                  available: server != null,
                  checking: _loading,
                  offline: _offline && !_loading,
                ),
                if (widget.setupServer == null && state.servers.length > 1)
                  SizedBox(
                    height: 44,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: state.servers.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final server = state.servers[index];
                        final selected = server.id == _serverId;
                        return ChoiceChip(
                          label: Text(server.name),
                          selected: selected,
                          onSelected: (_) {
                            setState(() {
                              _query = '';
                              _onlyLoaded = false;
                              _onlyVision = false;
                              _serverId = server.id;
                              _models = state.modelsFor(server.id);
                            });
                            _load();
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 10),
                if (_models.length > 8 || _query.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: TextField(
                      key: ValueKey(_serverId),
                      decoration: InputDecoration(
                        hintText: L10n.t('Поиск модели'),
                        prefixIcon: Icon(Icons.search_rounded, size: 20),
                        isDense: true,
                      ),
                      onChanged: (value) => setState(() => _query = value),
                    ),
                  ),
                if (widget.setupServer == null || _models.any((m) => m.isLlm))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        if (!external)
                          FilterChip(
                            label: const Text('В памяти'),
                            selected: _onlyLoaded,
                            onSelected: (value) =>
                                setState(() => _onlyLoaded = value),
                          ),
                        FilterChip(
                          label: const Text('Vision'),
                          selected: _onlyVision,
                          onSelected: (value) =>
                              setState(() => _onlyVision = value),
                        ),
                      ],
                    ),
                  ),
                if (currentMissing)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: Icon(
                      Icons.check_circle_rounded,
                      size: 20,
                      color: scheme.primary,
                    ),
                    title: Text(
                      chat.model,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      L10n.t('Текущая модель — нет в списке'),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    onTap: () => _choose(chat.model),
                  ),
                if (_warning != null)
                  ConnectionNotice(message: _warning!, error: false),
                if (_error != null)
                  ConnectionNotice(
                    message: _error!,
                    trailing: IconButton(
                      onPressed: _load,
                      tooltip: L10n.t('Повторить'),
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ),
              ],
            ),
            if (widget.setupServer != null &&
                !_loading &&
                _error == null &&
                !_models.any((m) => m.isLlm))
              const SliverToBoxAdapter(
                child: ConnectionNotice(
                  message: 'Сервер доступен, но нет моделей для чата.',
                  error: false,
                ),
              ),
            if (filtered.isEmpty &&
                _error == null &&
                (widget.setupServer == null ||
                    _loading ||
                    _models.any((m) => m.isLlm)))
              SliverToBoxAdapter(
                child: Center(
                  child: _loading
                      ? const CircularProgressIndicator()
                      : Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _models.any((m) => m.isLlm)
                                ? 'Нет совпадений. Измените запрос или фильтры.'
                                : external
                                ? 'Сервер не вернул список моделей.\n'
                                      'Введите ID модели вручную.'
                                : isColibri
                                ? 'colibri не вернул моделей.\n'
                                      'Проверьте, что сервер '
                                      'запущен с параметром --model.'
                                : 'Сервер не вернул ни одной модели.\n'
                                      'Загрузите модель в LM Studio.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                ),
              ),
            if (filtered.isNotEmpty)
              SliverList.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  final model = filtered[index];
                  final selected =
                      chat?.serverId == _serverId && model.key == chat?.model;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    leading: Icon(
                      selected
                          ? Icons.radio_button_checked_rounded
                          : Icons.radio_button_unchecked_rounded,
                      color: selected ? scheme.primary : scheme.outline,
                      size: 20,
                    ),
                    title: Text(
                      model.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: selected ? scheme.primary : scheme.onSurface,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    subtitle: _ModelMeta(model: model),
                    trailing: model.isLoaded
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              isColibri ? 'на сервере' : 'в памяти',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: scheme.primary,
                              ),
                            ),
                          )
                        : null,
                    onTap: () => _choose(model.key),
                  );
                },
              ),
            if (widget.setupServer != null &&
                !_loading &&
                !_models.any((m) => m.isLlm))
              SliverToBoxAdapter(
                child: TextButton(
                  onPressed: () => _choose(''),
                  child: const Text('Выбрать модель позже'),
                ),
              ),
            if (external || _error == null)
              SliverToBoxAdapter(
                child: external
                    ? Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          onPressed: _enterModelId,
                          icon: const Icon(Icons.keyboard_rounded, size: 18),
                          label: Text(L10n.t('Ввести ID модели вручную')),
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          isColibri
                              ? 'colibri обслуживает одну модель; модель и контекст '
                                    'задаются при запуске `coli serve`.'
                              : 'Контекст, TTL и параметры загрузки — в меню '
                                    '«Запуск модели» на экране чата.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModelMeta extends StatelessWidget {
  const _ModelMeta({required this.model});

  final LmModelInfo model;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 11.5,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final parts = <String>[
      if (model.parameters != null && model.parameters!.isNotEmpty)
        model.parameters!,
      if (model.quantization != null && model.quantization!.isNotEmpty)
        model.quantization!,
      if (model.maxContextLength != null)
        L10n.tf('контекст до {value}', {
          'value': formatNumber(model.maxContextLength!),
        }),
      if (model.sizeBytes != null) formatSize(model.sizeBytes),
      if (model.vision) 'vision',
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text(
      parts.join(' · '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}

String serverLabel(ServerConfig server) {
  final base = server.normalizedBase;
  return base.replaceFirst('http://', '').replaceFirst('https://', '');
}
