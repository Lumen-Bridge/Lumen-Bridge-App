part of 'package_manager.dart';

class PackageCatalog extends StatefulWidget {
  const PackageCatalog({super.key, required this.state, this.client});
  final AppState state;
  final http.Client? client;
  @override
  State<PackageCatalog> createState() => _PackageCatalogState();
}

enum _Filter { all, installed, custom, updates }

class _PackageCatalogState extends State<PackageCatalog> {
  List<JsonMode>? packages;
  bool checking = false;
  String? notice;
  final search = TextEditingController();
  String query = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _edit({JsonMode? source, bool copy = false}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            _PackageEditor(state: widget.state, source: source, copy: copy),
      ),
    );
    if (!mounted || saved != true) return;
    search.clear();
    setState(() {
      query = '';
      filter = _Filter.custom;
    });
  }

  var filter = _Filter.all;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await ModeCatalog.bundled();
      if (mounted) setState(() => packages = data);
    } on Exception {
      if (mounted) setState(() => notice = 'Не удалось открыть каталог');
    }
  }

  Future<void> _check() async {
    setState(() {
      checking = true;
      notice = null;
    });
    final result = await ModeCatalog.refresh(packages!, client: widget.client);
    if (!mounted) return;
    setState(() {
      checking = false;
      packages = result.packages;
      notice = result.failed == 0
          ? 'Каталог проверен'
          : 'Не удалось проверить все версии. Сохранены доступные пакеты.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    return Scaffold(
      appBar: AppBar(title: Text(L10n.t('Каталог плагинов'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListenableBuilder(
              listenable: state,
              builder: (context, _) {
                final items = {
                  for (final mode in packages ?? const <JsonMode>[])
                    mode.id: mode,
                };
                for (final installed
                    in state.modes.modes.whereType<JsonMode>()) {
                  items.putIfAbsent(installed.id, () => installed);
                }
                bool update(JsonMode mode) {
                  final old = state.installedPackage(mode.id);
                  return old != null && mode.newerThan(old);
                }

                final visible = items.values.where((mode) {
                  if (filter == _Filter.installed &&
                      state.installedPackage(mode.id) == null) {
                    return false;
                  }
                  if (filter == _Filter.custom &&
                      !mode.id.startsWith('custom.')) {
                    return false;
                  }
                  if (filter == _Filter.updates && !update(mode)) return false;
                  return [
                    mode.title,
                    mode.id,
                    ...mode.replies,
                  ].join(' ').toLowerCase().contains(query);
                });
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    TextField(
                      controller: search,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search),
                        hintText: L10n.t('Поиск плагинов'),
                      ),
                      onChanged: (v) =>
                          setState(() => query = v.trim().toLowerCase()),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton.icon(
                        onPressed: () => _edit(),
                        icon: const Icon(Icons.add),
                        label: Text(L10n.t('Создать плагин')),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final f in _Filter.values)
                          ChoiceChip(
                            label: Text(
                              L10n.t(switch (f) {
                                _Filter.all => 'Все',
                                _Filter.installed => 'Установленные',
                                _Filter.updates => 'Обновления',
                                _Filter.custom => 'Свои',
                              }),
                            ),
                            selected: filter == f,
                            onSelected: (_) => setState(() => filter = f),
                          ),
                      ],
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: checking || packages == null ? null : _check,
                        icon: const Icon(Icons.refresh),
                        label: Text(L10n.t('Проверить обновления')),
                      ),
                    ),
                    if (checking || (packages == null && notice == null))
                      const LinearProgressIndicator(),
                    if (notice != null) Text(L10n.t(notice!)),
                    if (visible.isEmpty && packages != null)
                      Text(L10n.t('Ничего не найдено')),
                    for (final mode in visible)
                      _card(
                        mode,
                        state.installedPackage(mode.id),
                        update(mode),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(JsonMode mode, JsonMode? old, bool update) {
    final shown = update ? mode : old ?? mode;
    final theme = Theme.of(context);
    return Card(
      key: ValueKey(mode.id),
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(shown.title, style: theme.textTheme.titleMedium),
            Text(
              old == null
                  ? 'v${mode.version}'
                  : update
                  ? 'v${old.version} → v${mode.version}'
                  : '${L10n.t("Установлено")} · v${old.version}',
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            if (shown.replies.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(shown.replies.take(3).join(' · ')),
              ),
            Wrap(
              spacing: 8,
              children: [
                if (old == null || update)
                  FilledButton.tonal(
                    onPressed: () => reviewPackage(context, widget.state, mode),
                    child: Text(
                      L10n.t(update ? 'Обновить режим' : 'Установить'),
                    ),
                  ),
                if (old != null && old.id.startsWith('custom.'))
                  TextButton.icon(
                    onPressed: () => _edit(source: old),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(L10n.t('Редактировать')),
                  ),
                IconButton(
                  tooltip: L10n.t('Создать копию'),
                  onPressed: () => _edit(source: shown, copy: true),
                  icon: const Icon(Icons.copy_rounded),
                ),
                if (old != null && old.id.startsWith('custom.'))
                  IconButton(
                    tooltip: L10n.t('Экспорт'),
                    icon: const Icon(Icons.ios_share),
                    onPressed: () => _export(context, widget.state, old),
                  ),
                if (old != null)
                  TextButton.icon(
                    onPressed: () => _remove(context, widget.state, old),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(L10n.t('Удалить')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
