import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../l10n_text.dart';
import '../models.dart';
import '../widgets/bridge_mark.dart';
import '../widgets/connection_status.dart';
import '../widgets/relay_account_dialog.dart';
import '../widgets/server_edit_dialog.dart';
import '../widgets/server_import_dialog.dart';
import 'qr_scan_screen.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _url = TextEditingController();
  final _key = TextEditingController();
  bool _local = false;
  bool _busy = false;
  String? _error;

  Future<void> _external() async {
    final server = await showDialog<ServerConfig>(
      context: context,
      builder: (_) =>
          const ServerEditDialog(initialProtocol: ServerProtocol.openAiChat),
    );
    if (!mounted || server == null) return;
    context.read<AppState>()
      ..addServer(server)
      ..setActiveServer(server.id)
      ..completeSetup();
  }

  Future<void> _relay() async {
    final result = await showRelayAccountDialog(context);
    if (mounted && result != null) _later();
  }

  Future<void> _import({bool scan = false}) async {
    String? code;
    if (scan) {
      code = await Navigator.of(
        context,
      ).push<String>(MaterialPageRoute(builder: (_) => const QrScanScreen()));
      if (!mounted || code == null) return;
    }
    if (await showServerImportDialog(context, initialCode: code) && mounted) {
      _later();
    }
  }

  Widget _sources(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('Выберите источник', style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => setState(() => _local = true),
        icon: const Icon(Icons.computer_outlined),
        label: const Text('LM Studio или colibri'),
      ),
      const SizedBox(height: 12),
      Card(
        child: Column(
          children: [
            for (final action in <(IconData, String, VoidCallback)>[
              (Icons.key_rounded, 'Внешний API', _external),
              (Icons.cloud_outlined, 'Добавить аккаунт relay', _relay),
              (
                Icons.download_rounded,
                'Импортировать по коду',
                () => _import(),
              ),
              if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                (
                  Icons.qr_code_scanner,
                  'Сканировать QR',
                  () => _import(scan: true),
                ),
            ])
              ListTile(
                leading: Icon(action.$1),
                title: Text(action.$2),
                trailing: const Icon(Icons.chevron_right),
                onTap: action.$3,
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      TextButton(onPressed: _later, child: const Text('Настроить позже')),
    ],
  );

  @override
  void dispose() {
    _url.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect({bool skipCheck = false}) async {
    final address = _url.text.trim();
    if (address.isEmpty) {
      setState(() => _error = 'Укажите адрес компьютера');
      return;
    }
    final state = context.read<AppState>();
    final server = ServerConfig(
      id: newId(),
      name: 'Мой ПК',
      protocol: ServerProtocol.auto,
      baseUrl: address,
      apiKey: _key.text.trim(),
    );
    final security = server.securityError;
    if (security != null) {
      setState(() => _error = security);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    if (!skipCheck) {
      final result = await state.refreshModels(server);
      if (!mounted) return;
      if (result.error != null) {
        setState(() {
          _busy = false;
          _error = result.error;
        });
        return;
      }
    }

    if (!mounted) return;
    state.addServer(server);
    state.setActiveServer(server.id);
    state.completeSetup();
  }

  void _later() {
    final state = context.read<AppState>();
    state.completeSetup();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 980;
            final intro = _IntroPanel(wide: wide);
            final form = _local
                ? _buildForm(context, scheme)
                : _sources(context);

            if (wide) {
              return Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            scheme.surfaceContainerLow,
                            scheme.surfaceContainerLowest,
                          ],
                        ),
                        border: Border(
                          right: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                      ),
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(48),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 430),
                            child: intro,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(40),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: form,
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }

            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [intro, const SizedBox(height: 28), form],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildForm(BuildContext context, ColorScheme scheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : () => setState(() => _local = false),
            icon: const Icon(Icons.arrow_back_rounded),
            label: const Text('Выберите источник'),
          ),
        ),
        Text(
          'Подключение к серверу',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 5),
        Text(
          'LM Studio, colibri или другой OpenAI-совместимый сервер '
          'в локальной сети.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 20),
        TextField(
          controller: _url,
          enabled: !_busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: L10n.t('Адрес сервера'),
            hintText: L10n.t('http://192.168.1.50:1234 или :8000'),
            prefixIcon: const Icon(Icons.computer_rounded, size: 20),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _key,
          enabled: !_busy,
          obscureText: true,
          decoration: InputDecoration(
            labelText: L10n.t('API-токен (необязательно)'),
            prefixIcon: const Icon(Icons.key_rounded, size: 20),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          ConnectionNotice(message: _error!),
        ],
        const SizedBox(height: 18),
        SizedBox(
          height: 50,
          child: FilledButton(
            onPressed: _busy ? null : () => _connect(),
            child: _busy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Подключиться', style: TextStyle(fontSize: 15)),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            TextButton(
              onPressed: _busy ? null : () => _connect(skipCheck: true),
              child: const Text('Сохранить без проверки'),
            ),
            TextButton(
              onPressed: _busy ? null : _later,
              child: const Text('Настроить позже'),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.lightbulb_outline_rounded,
                      size: 18,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'LM Studio или colibri',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'LM Studio: Developer → Start Server (порт 1234), '
                  'разрешите доступ по локальной сети.\n'
                  'colibri: `coli serve --host 0.0.0.0 --port 8000 '
                  '--api-key ...`.\n'
                  'IP на Ubuntu: hostname -I. Телефон и ПК — в одной Wi-Fi сети.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(height: 1.55, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _IntroPanel extends StatelessWidget {
  const _IntroPanel({required this.wide});

  final bool wide;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        const BridgeMark(width: 76),
        const SizedBox(height: 22),
        Text(
          'Lumen Bridge',
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: Theme.of(context).textTheme.displaySmall,
        ),
        const SizedBox(height: 8),
        Text(
          'Выберите источник для первого чата. Его можно сменить в любое время.',
          textAlign: wide ? TextAlign.start : TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(height: 1.5, color: scheme.onSurfaceVariant),
        ),
        if (wide) ...[
          const SizedBox(height: 28),
          const _Benefit(
            icon: Icons.lock_outline_rounded,
            text: 'Локальный режим без аккаунта',
          ),
          const SizedBox(height: 12),
          const _Benefit(
            icon: Icons.wifi_rounded,
            text: 'Работает в локальной сети и через Tailscale',
          ),
          const SizedBox(height: 12),
          const _Benefit(
            icon: Icons.devices_rounded,
            text: 'История, параметры и промпты остаются на устройстве',
          ),
        ],
      ],
    );
  }
}

class _Benefit extends StatelessWidget {
  const _Benefit({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 16, color: scheme.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}
