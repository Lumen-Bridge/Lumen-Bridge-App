import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n.dart';
import '../models.dart';
import '../plugin_client.dart';

/// Shows the confirmation dialog for a tool call waiting in `lm-computer`.
///
/// The dialog is the app-side answer to the LM Studio/zenity prompt: while it
/// is open the model is blocked, and the decision is sent back over the plugin
/// REST API.
class ToolApprovalHost extends StatefulWidget {
  const ToolApprovalHost({
    super.key,
    required this.requests,
    required this.onRespond,
    required this.navigatorKey,
    required this.child,
  });

  final Stream<ToolApprovalRequest> requests;
  final Future<bool> Function(
    ToolApprovalRequest request, {
    required bool allow,
  })
  onRespond;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<ToolApprovalHost> createState() => _ToolApprovalHostState();
}

class _ToolApprovalHostState extends State<ToolApprovalHost> {
  StreamSubscription<ToolApprovalRequest>? _subscription;
  final List<ToolApprovalRequest> _queue = [];
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.requests.listen((request) {
      if (request.approval.isExpired || request.approval.id.isEmpty) return;
      _queue.add(request);
      unawaited(_showNext());
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _showNext() async {
    if (_showing || _queue.isEmpty) return;
    _showing = true;
    final request = _queue.removeAt(0);
    await Future<void>.delayed(Duration.zero);
    if (!mounted) {
      _showing = false;
      return;
    }
    final context = widget.navigatorKey.currentContext;
    if (context == null || !context.mounted) {
      _showing = false;
      return;
    }
    final approval = request.approval;
    final details = approval.details.isEmpty
        ? ''
        : const JsonEncoder.withIndent('  ').convert(approval.details);

    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.shield_outlined, size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(L10n.t('Подтверждение инструмента'))),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L10n.tf('Сервер: {name}', {'name': request.serverName}),
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 6),
              Text(
                '${toolDisplayName(approval.tool)} (${approval.tool})',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              if (approval.summary.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(approval.summary),
              ],
              if (approval.isHighRisk) ...[
                const SizedBox(height: 8),
                _RiskBadge(label: L10n.t('Высокий риск')),
              ],
              if (details.isNotEmpty) ...[
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 180),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        details,
                        style: const TextStyle(
                          fontFamily: 'JetBrainsMono',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                L10n.t(
                  'LM Studio ждёт ответа. Пока вы не решите, модель не продолжит.',
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(L10n.t('Запретить')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(L10n.t('Разрешить')),
          ),
        ],
      ),
    );

    final ok = await widget.onRespond(request, allow: allow ?? false);
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text(L10n.t('Подтверждение истекло.'))),
      );
    }
    _showing = false;
    unawaited(_showNext());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RiskBadge extends StatelessWidget {
  const _RiskBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, color: scheme.onErrorContainer),
      ),
    );
  }
}
