import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../app_version.dart';
import '../format_utils.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../modes/json_mode.dart';
import '../modes/mode_registry.dart';
import '../modes/rp/library.dart';
import '../server_share.dart';
import '../theme.dart';
import '../widgets/appearance_editor.dart';
import '../widgets/colibri_panel.dart';
import '../widgets/local_models.dart';
import '../widgets/model_picker.dart';
import '../widgets/model_settings_sheet.dart';
import '../widgets/package_manager.dart';
import '../widgets/params_sheet.dart';
import '../widgets/profile_sheet.dart';
import '../widgets/prompt_library_sheet.dart';
import '../widgets/relay_account_dialog.dart';
import '../widgets/server_edit_dialog.dart';
import '../widgets/server_import_dialog.dart';
import '../widgets/server_share_sheet.dart';
import '../widgets/update_banner.dart';
import 'diagnostics_screen.dart';
import 'qr_scan_screen.dart';
import 'sync_screen.dart';

part 'settings_widgets.dart';

enum _Section {
  connections('Подключения', Icons.dns_outlined, 'Серверы и аккаунты'),
  models(
    'Модели и генерация',
    Icons.tune_rounded,
    'Параметры ответов и моделей',
  ),
  prompts('Промпты', Icons.bookmarks_outlined, 'Шаблоны и свои промпты'),
  appearance('Интерфейс', Icons.palette_outlined, 'Тема, шрифт и язык'),
  data(
    'Синхронизация и данные',
    Icons.sync_rounded,
    'Синхронизация чатов и профиль настроек',
  ),
  modes('Режимы', Icons.forum_outlined, 'Плагины чата на этом устройстве'),
  updates(
    'Обновления',
    Icons.system_update_alt_rounded,
    'Версия и проверка обновлений',
  );

  const _Section(this.title, this.icon, this.description);
  final String title;
  final IconData icon;
  final String description;
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  _Section? _selected;

  void _back() => setState(() => _selected = null);

  @override
  Widget build(BuildContext context) {
    context.select<AppState, AppLanguage>((state) => state.data.appLanguage);
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final detail = !wide && _selected != null;
    final current = _selected ?? _Section.connections;
    final scheme = Theme.of(context).colorScheme;
    final menu = ListView(
      key: const PageStorageKey('settings-menu'),
      padding: const EdgeInsets.all(12),
      children: [
        for (final section in _Section.values)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Material(
              color: wide && section == current
                  ? scheme.primaryContainer
                  : wide
                  ? Colors.transparent
                  : scheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 5,
                ),
                leading: Icon(
                  section.icon,
                  color: wide && section == current
                      ? scheme.onPrimaryContainer
                      : scheme.primary,
                ),
                title: Text(
                  section.title,
                  style: TextStyle(
                    fontSize: wide ? 14 : 16,
                    fontWeight: FontWeight.w600,
                    color: wide && section == current
                        ? scheme.onPrimaryContainer
                        : null,
                  ),
                ),
                subtitle: wide ? null : Text(section.description),
                trailing: wide ? null : const Icon(Icons.chevron_right_rounded),
                selected: wide && section == current,
                onTap: () => setState(() => _selected = section),
              ),
            ),
          ),
      ],
    );
    final body = _SettingsBody(section: current);
    return PopScope(
      canPop: !detail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && detail) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: detail ? BackButton(onPressed: _back) : null,
          title: Text(
            detail ? current.title : 'Серверы и настройки',
            maxLines: 2,
            style: detail ? const TextStyle(fontSize: 18) : null,
          ),
        ),
        body: SafeArea(
          top: false,
          child: wide
              ? Row(
                  children: [
                    SizedBox(
                      width: (MediaQuery.sizeOf(context).width * .26).clamp(
                        216.0,
                        292.0,
                      ),
                      child: menu,
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: body),
                  ],
                )
              : detail
              ? body
              : menu,
        ),
      ),
    );
  }
}

class _SettingsBody extends StatelessWidget {
  const _SettingsBody({required this.section});
  final _Section section;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);

    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: section == _Section.appearance ? 680 : 760,
        ),
        child: ListView(
          key: PageStorageKey(section),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
          children: switch (section) {
            _Section.connections => <Widget>[
              _SectionHeader(
                title: 'Серверы',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state.servers.isNotEmpty)
                      IconButton(
                        onPressed: () => _shareAllServers(context, state),
                        icon: const Icon(Icons.ios_share_rounded),
                        tooltip: L10n.t('Поделиться всеми'),
                      ),
                    PopupMenuButton<String>(
                      onSelected: (value) => _addServerAction(context, value),
                      icon: const Icon(Icons.add_rounded),
                      tooltip: L10n.t('Добавить сервер'),
                      itemBuilder: (_) => [
                        PopupMenuItem(
                          value: 'add',
                          child: Text(L10n.t('Добавить сервер')),
                        ),
                        PopupMenuItem(
                          value: 'import',
                          child: Text(L10n.t('Импортировать по коду')),
                        ),
                        if (_canScanQr)
                          PopupMenuItem(
                            value: 'scan',
                            child: Text(L10n.t('Сканировать QR')),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (state.servers.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      children: [
                        Icon(
                          Icons.dns_outlined,
                          size: 32,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(height: 8),
                        const Text(
                          'Пока нет ни одного сервера.\n'
                          'Добавьте адрес LM Studio или colibri.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                for (final group in state.serverGroups) ...[
                  if (state.data.relayAccounts.isNotEmpty)
                    _ServerGroupHeader(group: group),
                  for (final server in group.servers)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _ServerTile(server: server),
                    ),
                ],
              ],
              const SizedBox(height: 14),
              _SectionHeader(
                title: 'Аккаунт relay',
                trailing: IconButton(
                  onPressed: () => _addRelayAccount(context, state),
                  icon: const Icon(Icons.person_add_alt_1_rounded),
                  tooltip: L10n.t('Добавить аккаунт relay'),
                ),
              ),
              if (state.data.relayAccounts.isEmpty)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.cloud_outlined),
                    title: Text(L10n.t('Аккаунты не добавлены')),
                    subtitle: Text(
                      L10n.t(
                        'Войдите в аккаунт relay, и устройства появятся '
                        'автоматически.',
                      ),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                )
              else
                ...state.data.relayAccounts.map(
                  (account) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _RelayAccountTile(account: account),
                  ),
                ),
              const SizedBox(height: 14),
              if (supportsLiteRt) ...[
                const _SectionHeader(title: 'На устройстве'),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.memory_rounded),
                    title: const Text('LiteRT-LM'),
                    subtitle: const Text(
                      'Новый локальный чат и управление моделями',
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () async {
                      if (await chooseLocalModel(context) && context.mounted) {
                        Navigator.pop(context);
                      }
                    },
                  ),
                ),
              ],
              const _SectionHeader(title: 'Как подключить сервер'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Step(
                        'colibri',
                        'На машине с colibri: coli serve --host 0.0.0.0 '
                            '--port 8000 --api-key ... . Адрес в приложении — '
                            'http://IP:8000 (без /v1).',
                      ),
                      _Step(
                        '1',
                        'LM Studio: Developer → Start Server. '
                            'Порт по умолчанию — 1234.',
                      ),
                      _Step(
                        '2',
                        'Включите «Serve on Local Network». '
                            'Для web-клиентов также «Enable CORS».',
                      ),
                      _Step(
                        '3',
                        'Узнайте IP компьютера с Ubuntu: hostname -I или ip -4 addr. '
                            'Нужен адрес вида 192.168.x.x.',
                      ),
                      _Step(
                        '4',
                        'Телефон и компьютер должны быть в одной Wi-Fi сети. '
                            'Если на Ubuntu включён ufw, разрешите порт: '
                            'sudo ufw allow 1234/tcp.',
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Адрес сервера указывается без /v1: '
                        'http://192.168.1.50:1234',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            _Section.models => <Widget>[
              const _SectionHeader(title: 'Для новых чатов'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('Параметры генерации'),
                  subtitle: Text(
                    _defaultsSummary(context, state.data),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showChatParams(context, defaults: true),
                ),
              ),
              const SizedBox(height: 14),
              const _SectionHeader(title: 'Запуск модели по умолчанию'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('Контекст и загрузка'),
                  subtitle: Text(
                    _launchSummary(
                      state.data.defaultLaunch,
                      presetName: _defaultPresetName(state.data),
                    ),
                    style: const TextStyle(fontSize: 12),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showModelSettings(context, defaults: true),
                ),
              ),
              const SizedBox(height: 14),
              _SectionHeader(title: desktop ? 'Генерация' : 'Фон и генерация'),
              Card(
                child: Column(
                  children: [
                    if (!desktop) ...[
                      SwitchListTile(
                        value: state.data.backgroundGeneration,
                        onChanged: state.setBackgroundGeneration,
                        secondary: const Icon(Icons.nightlight_round),
                        title: const Text('Продолжать в фоне'),
                        subtitle: const Text(
                          'Foreground-сервис не даёт Android заморозить ответ. '
                          'На Xiaomi/Redmi/POCO также включите «Автозапуск» и '
                          '«Без ограничений» в настройках батареи.',
                        ),
                      ),
                      const Divider(height: 1),
                    ],
                    const ListTile(
                      leading: Icon(Icons.dns_outlined),
                      title: Text('Задания на мостике'),
                      subtitle: Text(
                        'Если у сервера указан мостик, ответ готовится на Ubuntu. '
                        'Сворачивание, потеря Wi-Fi и закрытие приложения его не '
                        'прерывают — при возврате текст догружается.',
                      ),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.bug_report_outlined),
                      title: const Text('Диагностика'),
                      subtitle: const Text(
                        'Последние запросы, ошибки и состояние сервера',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const DiagnosticsScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            _Section.modes => <Widget>[
              Card(
                child: SwitchListTile.adaptive(
                  title: const Text('Режимы чата'),
                  subtitle: const Text(
                    'Отключение сохраняет историю и настройки.',
                  ),
                  value: state.data.chatModesEnabled,
                  onChanged:
                      state.data.chats.any(
                        (c) => c.mode != null && state.isGenerating(c),
                      )
                      ? null
                      : (v) => state.setModesEnabled(v),
                ),
              ),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.theater_comedy_outlined),
                  title: const Text('Карточки персонажей'),
                  subtitle: const Text('Карточки для ролевых игр'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showRpLibrary(
                    context,
                    cards: state.data.rpCards,
                    save: state.saveRpCard,
                    delete: state.deleteRpCard,
                  ),
                ),
              ),
              PackageManager(state: state),
              const _SectionHeader(title: 'Встроенные режимы'),
              for (final mode in state.modes.modes)
                if (mode != ModeRegistry.plain && mode is! JsonMode)
                  Card(
                    child: SwitchListTile.adaptive(
                      title: Text(mode.title),
                      subtitle: Text('v${mode.version}'),
                      value: state.modeEnabled(mode.id),
                      onChanged:
                          !state.data.chatModesEnabled ||
                              state.data.chats.any(
                                (c) =>
                                    c.mode?.id == mode.id &&
                                    state.isGenerating(c),
                              )
                          ? null
                          : (v) => state.setModesEnabled(v, id: mode.id),
                    ),
                  ),
            ],
            _Section.prompts => <Widget>[
              const _SectionHeader(title: 'Промпты'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.bookmarks_outlined),
                  title: const Text('Библиотека промптов'),
                  subtitle: const Text(
                    'Встроенные шаблоны системного промпта и свои',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showPromptLibrary(context),
                ),
              ),
            ],
            _Section.appearance => <Widget>[
              const _SectionHeader(title: 'Оформление'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.tune_rounded),
                  title: const Text('Стиль чата'),
                  subtitle: const Text('Акцент, сообщения и ширина чата'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () async {
                    final value = await Navigator.push<ChatAppearance>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => AppearanceEditor(
                          initial: state.data.chatAppearance,
                        ),
                      ),
                    );
                    if (context.mounted && value != null) {
                      state.setChatAppearance(value);
                    }
                  },
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Тема приложения',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 10),
                      _SettingChoices<AppThemeMode>(
                        segments: const [
                          ButtonSegment(
                            value: AppThemeMode.system,
                            icon: Icon(Icons.brightness_auto_rounded, size: 18),
                            label: Text('Системная'),
                          ),
                          ButtonSegment(
                            value: AppThemeMode.light,
                            icon: Icon(Icons.light_mode_rounded, size: 18),
                            label: Text('Светлая'),
                          ),
                          ButtonSegment(
                            value: AppThemeMode.dark,
                            icon: Icon(Icons.dark_mode_rounded, size: 18),
                            label: Text('Тёмная'),
                          ),
                        ],
                        value: state.data.themeMode,
                        onChanged: state.setThemeMode,
                      ),
                      const Divider(height: 32),
                      Text(
                        'Шрифт интерфейса',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final font in const [
                            AppFontFamily.system,
                            AppFontFamily.inter,
                            AppFontFamily.manrope,
                          ])
                            _FontOption(
                              family: font.family,
                              label: _fontLabel(font),
                              selected: state.data.fontFamily == font,
                              onTap: () => state.setFontFamily(font),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _CustomFontTile(
                        name: state.data.customFontName,
                        selected: state.data.fontFamily == AppFontFamily.custom,
                        onSelect: () =>
                            state.setFontFamily(AppFontFamily.custom),
                        onImport: () => _importFont(context),
                        onRemove: () => _removeFont(context),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Размер текста',
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${(state.data.fontScale * 100).round()}%',
                            style: TextStyle(
                              color: scheme.primary,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      Slider(
                        value: state.data.fontScale.clamp(0.9, 1.2),
                        min: 0.9,
                        max: 1.2,
                        divisions: 3,
                        label: '${(state.data.fontScale * 100).round()}%',
                        onChanged: state.setFontScale,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Плотность интерфейса',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 10),
                      _SettingChoices<UiDensity>(
                        segments: const [
                          ButtonSegment(
                            value: UiDensity.normal,
                            icon: Icon(Icons.view_agenda_outlined, size: 18),
                            label: Text('Обычная'),
                          ),
                          ButtonSegment(
                            value: UiDensity.compact,
                            icon: Icon(Icons.view_headline_rounded, size: 18),
                            label: Text('Компактная'),
                          ),
                        ],
                        value: state.data.uiDensity,
                        onChanged: state.setUiDensity,
                      ),
                      if (desktop) ...[
                        const SizedBox(height: 14),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.view_sidebar_outlined,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Список чатов на широком экране можно свернуть '
                                'кнопкой в его заголовке или через Ctrl+B. '
                                'Ширина меняется перетаскиванием края, '
                                'двойной щелчок сбрасывает её.',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 18),
                      Row(
                        children: [
                          Icon(
                            Icons.code_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Шрифт кода',
                                  style: Theme.of(context).textTheme.bodyLarge,
                                ),
                                Text(
                                  'JetBrains Mono',
                                  style: Theme.of(context).textTheme.bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const _SectionHeader(title: 'Язык'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _SettingChoices<AppLanguage>(
                    segments: const [
                      ButtonSegment(
                        value: AppLanguage.system,
                        icon: Icon(Icons.language_rounded, size: 18),
                        label: Text('Системный'),
                      ),
                      ButtonSegment(
                        value: AppLanguage.ru,
                        label: Text('Русский'),
                      ),
                      ButtonSegment(
                        value: AppLanguage.en,
                        label: Text('English'),
                      ),
                    ],
                    value: state.data.appLanguage,
                    onChanged: state.setAppLanguage,
                  ),
                ),
              ),
              if (desktop) ...[
                const SizedBox(height: 14),
                const _SectionHeader(title: 'Горячие клавиши'),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Column(
                      children: const [
                        _ShortcutRow(keys: 'Ctrl+N', label: 'Новый чат'),
                        SizedBox(height: 10),
                        _ShortcutRow(keys: 'Ctrl+F', label: 'Поиск по чатам'),
                        SizedBox(height: 10),
                        _ShortcutRow(keys: 'Ctrl+B', label: 'Свернуть сайдбар'),
                        SizedBox(height: 10),
                        _ShortcutRow(keys: 'Ctrl+,', label: 'Настройки'),
                        SizedBox(height: 10),
                        _ShortcutRow(keys: 'Esc', label: 'Остановить ответ'),
                      ],
                    ),
                  ),
                ),
              ],
            ],
            _Section.data => <Widget>[
              const _SectionHeader(title: 'Профиль настроек'),
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.upload_file_rounded),
                      title: const Text('Экспорт профиля'),
                      subtitle: const Text(
                        'Серверы, параметры, оформление и промпты — без токенов',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _exportProfile(context),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.download_rounded),
                      title: const Text('Импорт профиля'),
                      subtitle: const Text(
                        'Перенести настройки с другого устройства',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _importProfile(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const _SectionHeader(title: 'Синхронизация чатов'),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: const Text('Устройства и чаты'),
                  subtitle: const Text(
                    'По локальной сети или через relay, с E2E',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute(builder: (_) => const SyncScreen())),
                ),
              ),
            ],
            _Section.updates => <Widget>[
              const _SectionHeader(title: 'Обновления'),
              const UpdateSettingsTile(),
              const SizedBox(height: 18),
              Center(
                child: Text(
                  'Lumen Bridge · $appVersionLabel\nLM Studio · OpenAI · Anthropic',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          },
        ),
      ),
    );
  }
}

Future<void> _exportProfile(BuildContext context) async {
  final result = await context.read<AppState>().exportProfile();
  if (!context.mounted || result.cancelled) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(result.error ?? L10n.t('Профиль сохранён'))),
    );
}

Future<void> _importProfile(BuildContext context) async {
  final state = context.read<AppState>();
  final preview = await state.pickProfilePreview();
  if (!context.mounted || preview.cancelled) return;
  if (!preview.ok) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            preview.error ?? L10n.t('Не удалось прочитать профиль'),
          ),
        ),
      );
    return;
  }

  final options = await showProfileImportSheet(context, preview);
  if (!context.mounted || options == null) return;
  final result = state.importProfile(preview, options: options);
  final parts = <String>[
    if (result.serversAdded > 0)
      L10n.tf('новых серверов: {count}', {'count': result.serversAdded}),
    if (result.serversUpdated > 0)
      L10n.tf('обновлено серверов: {count}', {'count': result.serversUpdated}),
    if (result.templates > 0)
      L10n.tf('промптов: {count}', {'count': result.templates}),
    if (result.relaysReset > 0)
      L10n.tf('relay: требуется повторная авторизация: {count}', {
        'count': result.relaysReset,
      }),
  ];
  final message =
      result.error ??
      (parts.isEmpty
          ? L10n.t('Профиль применён')
          : '${L10n.t('Профиль применён')} · ${parts.join(' · ')}');
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}
