import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../app_version.dart';
import '../format_utils.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../server_share.dart';
import '../theme.dart';
import '../widgets/colibri_panel.dart';
import '../widgets/model_picker.dart';
import '../widgets/model_settings_sheet.dart';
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

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scheme = Theme.of(context).colorScheme;
    final desktop =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);

    return Scaffold(
      appBar: AppBar(title: const Text('Серверы и настройки')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
            children: [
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
              const _SectionHeader(title: 'Параметры по умолчанию'),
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
              const SizedBox(height: 14),
              const _SectionHeader(title: 'Оформление'),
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
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SegmentedButton<AppThemeMode>(
                          segments: const [
                            ButtonSegment(
                              value: AppThemeMode.system,
                              icon: Icon(
                                Icons.brightness_auto_rounded,
                                size: 18,
                              ),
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
                          selected: {state.data.themeMode},
                          onSelectionChanged: (selection) =>
                              state.setThemeMode(selection.first),
                        ),
                      ),
                      const SizedBox(height: 22),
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
                          Text(
                            'Размер текста',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const Spacer(),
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
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SegmentedButton<UiDensity>(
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
                          selected: {state.data.uiDensity},
                          onSelectionChanged: (selection) =>
                              state.setUiDensity(selection.first),
                        ),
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
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SegmentedButton<AppLanguage>(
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
                      selected: {state.data.appLanguage},
                      onSelectionChanged: (selection) =>
                          state.setAppLanguage(selection.first),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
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
              const SizedBox(height: 14),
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
              const SizedBox(height: 14),
              const _SectionHeader(title: 'Обновления'),
              const UpdateSettingsTile(),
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
              const SizedBox(height: 14),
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
          ),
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
