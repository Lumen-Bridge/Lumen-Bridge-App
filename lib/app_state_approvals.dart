part of 'app_state.dart';

extension AppStateApprovals on AppState {
  /// Starts polling the `lm-computer` approval queue for [server].
  ///
  /// Only the servers that run MCP tools need it. The queue is kept for the
  /// whole generation, because a tool call may arrive after a minute of text.
  void _startApprovals(ServerConfig server) {
    if (!server.hasMcp ||
        !server.hasPlugin ||
        server.pluginToken.trim().isEmpty) {
      return;
    }
    final active = (_approvalActive[server.id] ?? 0) + 1;
    _approvalActive[server.id] = active;
    if (active > 1) return;
    _approvalClients[server.id] = PluginClient(server);
    _approvalSeen[server.id] = <String>{};
    unawaited(_pollApprovals(server.id));
    _approvalTimers[server.id] = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_pollApprovals(server.id)),
    );
  }

  void _stopApprovals(String serverId) {
    final active = (_approvalActive[serverId] ?? 1) - 1;
    if (active > 0) {
      _approvalActive[serverId] = active;
      return;
    }
    _approvalActive.remove(serverId);
    _approvalTimers.remove(serverId)?.cancel();
    _approvalClients.remove(serverId)?.close();
    _approvalSeen.remove(serverId);
  }

  void _stopAllApprovals() {
    for (final timer in _approvalTimers.values) {
      timer.cancel();
    }
    _approvalTimers.clear();
    for (final client in _approvalClients.values) {
      client.close();
    }
    _approvalClients.clear();
    _approvalActive.clear();
    _approvalSeen.clear();
    _approvalPolling.clear();
  }

  Future<void> _pollApprovals(String serverId) async {
    if (_disposed || _approvalPolling.contains(serverId)) return;
    final client = _approvalClients[serverId];
    if (client == null) return;
    _approvalPolling.add(serverId);
    try {
      final approvals = await client.approvals();
      final seen = _approvalSeen.putIfAbsent(serverId, () => <String>{});
      for (final approval in approvals) {
        if (approval.id.isEmpty || approval.isExpired) continue;
        if (!seen.add(approval.id)) continue;
        final server = serverById(serverId);
        if (server == null) continue;
        _approvalController.add(
          ToolApprovalRequest(
            serverId: serverId,
            serverName: server.name,
            approval: approval,
          ),
        );
      }
    } catch (_) {
      // An older plugin or an unreachable server: LM Studio keeps showing its
      // own confirmation dialog, so there is nothing to report here.
    } finally {
      _approvalPolling.remove(serverId);
    }
  }

  /// Sends the user's decision to `lm-computer`. Returns `false` when the
  /// plugin could not accept it, for example because the request expired.
  Future<bool> respondToApproval(
    ToolApprovalRequest request, {
    required bool allow,
  }) async {
    final server = serverById(request.serverId);
    if (server == null) return false;
    final client = _approvalClients[request.serverId] ?? PluginClient(server);
    try {
      await client.respondApproval(request.approval.id, allow: allow);
      return true;
    } on PluginException catch (error) {
      statusMessage = L10n.tf('Не удалось ответить на подтверждение: {error}', {
        'error': error.message,
      });
      notifyListeners();
      return false;
    } catch (error) {
      statusMessage = L10n.tf('Не удалось ответить на подтверждение: {error}', {
        'error': error,
      });
      notifyListeners();
      return false;
    } finally {
      if (_approvalClients[request.serverId] == null) client.close();
    }
  }
}
