import 'package:flutter/material.dart' hide Text;

import '../l10n_text.dart';
import '../models.dart';
import '../theme.dart';

String sourceLabel(ServerConfig? server) {
  if (server == null) return L10n.t('нет сервера');
  final route = server.usesRelay
      ? 'Relay'
      : L10n.t(serverProtocolLabel(server.effectiveProtocol));
  return '${server.name} · $route';
}

/// The transport comes from the current route, not from saved credentials.
class ConnectionStatus extends StatelessWidget {
  const ConnectionStatus({
    super.key,
    required this.source,
    this.available = true,
    this.offline = false,
    this.checking = false,
    this.title,
  });
  final String source;
  final bool available;
  final bool offline;
  final bool checking;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final twoLines =
        title?.isNotEmpty == true &&
        MediaQuery.sizeOf(context).width < LumenStyle.phone;
    final status = [
      if (checking)
        L10n.t('Проверка соединения')
      else if (offline)
        L10n.t('Нет связи с сервером'),
      source,
    ].join(' · ');
    final label = twoLines
        ? '$status\n$title'
        : [status, if (title?.isNotEmpty == true) title!].join(' · ');
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          checking
              ? Icons.sync
              : offline
              ? Icons.cloud_off_rounded
              : available
              ? Icons.circle
              : Icons.circle_outlined,
          size: checking || offline ? 14 : 8,
          color: checking
              ? AppColors.of(context).warning
              : offline
              ? scheme.error
              : available
              ? scheme.primary
              : scheme.onSurfaceVariant,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            maxLines: twoLines ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

class ConnectionNotice extends StatelessWidget {
  const ConnectionNotice({
    super.key,
    required this.message,
    this.trailing,
    this.error = true,
  });
  final String message;
  final Widget? trailing;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = error ? scheme.error : AppColors.of(context).warning;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: .09),
          borderRadius: LumenStyle.control,
          border: Border.all(color: accent.withValues(alpha: .4)),
        ),
        child: Row(
          children: [
            Icon(
              error ? Icons.error_outline : Icons.info_outline,
              size: 18,
              color: accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: scheme.onSurface,
                ),
              ),
            ),
            if (trailing != null) ...[const SizedBox(width: 6), trailing!],
          ],
        ),
      ),
    );
  }
}

class SetupStep extends StatelessWidget {
  const SetupStep(this.step, {super.key}) : assert(step >= 1 && step <= 3);
  final int step;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Text(
          switch (step) {
            1 => 'Шаг 1 из 3',
            2 => 'Шаг 2 из 3',
            _ => 'Шаг 3 из 3',
          },
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: LinearProgressIndicator(
            value: step / 3,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    ),
  );
}
