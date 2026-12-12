part of 'app_state.dart';

extension AppStateRelay on AppState {
  /// Drops relay credentials whose account link no longer matches the origin.
  ///
  /// Older builds kept the token and account id when a profile changed the
  /// relay address. Run this after loading the data so such a server cannot
  /// send a leftover token to the address from the file.
  void sanitizeRelayLinks() {
    var changed = false;
    for (final server in data.servers) {
      final accountId = server.relayAccountId.trim();
      if (accountId.isEmpty) continue;
      final matches = data.relayAccounts.any(
        (account) =>
            account.id == accountId &&
            account.normalizedUrl.toLowerCase() ==
                server.normalizedRelay.toLowerCase(),
      );
      if (!matches) {
        server.clearRelayIdentity();
        changed = true;
      }
    }
    if (changed) {
      _store.markSecretsDirty();
      _scheduleSave();
    }
  }

  Future<RelayAccountResult> addRelayAccount({
    required String url,
    required String username,
    required String password,
  }) async {
    final client = RelayAuthClient(url);
    try {
      final normalized = client.baseUrl;
      if (normalized.isEmpty) {
        return const RelayAccountResult(error: 'Укажите адрес relay');
      }
      final session = await client.login(username.trim(), password);
      final devices = await client.devices(session.accessToken);
      final existing = data.relayAccounts
          .where(
            (account) =>
                account.normalizedUrl.toLowerCase() ==
                    normalized.toLowerCase() &&
                account.username.toLowerCase() == username.trim().toLowerCase(),
          )
          .toList();
      var account = existing.isEmpty
          ? RelayAccount(
              id: newId(),
              url: normalized,
              username: username.trim(),
            )
          : existing.first;
      account = account.copyWith(
        username: username.trim(),
        userId: session.user.id,
        displayName: session.user.username,
      );
      if (existing.isEmpty) {
        data.relayAccounts.add(account);
      } else {
        final index = data.relayAccounts.indexWhere(
          (item) => item.id == account.id,
        );
        if (index >= 0) data.relayAccounts[index] = account;
      }
      await _store.secretStore.writeSecret(
        AppState._relayRefreshKey(account.id),
        session.refreshToken,
      );
      _relayAccessExpiry[account.id] = session.accessExpiresAt;
      _relaySyncTokens[account.id] = session.accessToken;
      _applyRelayDevices(account, session.accessToken, devices);
      _store.markSecretsDirty();
      _scheduleSave();
      notifyListeners();
      return RelayAccountResult(
        account: account,
        devices: devices.length,
        accessToken: session.accessToken,
      );
    } on RelayAuthException catch (error) {
      return RelayAccountResult(error: error.message);
    } catch (error) {
      return RelayAccountResult(error: friendlyNetworkError(error));
    } finally {
      client.close();
    }
  }

  /// Refreshes the access token and devices of an account.
  Future<RelayAccountResult> syncRelayAccount(
    RelayAccount account, {
    bool notify = true,
  }) {
    final running = _relayRefreshes[account.id];
    if (running != null) return running;
    final future = _syncRelayAccountNow(account, notify: notify);
    _relayRefreshes[account.id] = future;
    return future.whenComplete(() => _relayRefreshes.remove(account.id));
  }

  Future<RelayAccountResult> _syncRelayAccountNow(
    RelayAccount account, {
    bool notify = true,
  }) async {
    final refreshToken =
        await _store.secretStore.readSecret(
          AppState._relayRefreshKey(account.id),
        ) ??
        '';
    if (refreshToken.isEmpty) {
      return const RelayAccountResult(
        error: 'Сессия relay не найдена. Войдите в аккаунт заново.',
      );
    }
    final client = RelayAuthClient(account.url);
    try {
      final session = await client.refresh(refreshToken);
      await _store.secretStore.writeSecret(
        AppState._relayRefreshKey(account.id),
        session.refreshToken,
      );
      _relayAccessExpiry[account.id] = session.accessExpiresAt;
      _relaySyncTokens[account.id] = session.accessToken;
      final accountRelay = account.normalizedUrl.toLowerCase();
      for (final server in data.servers) {
        if (server.relayAccountId == account.id &&
            server.normalizedRelay.toLowerCase() == accountRelay) {
          server.relayToken = session.accessToken;
        }
      }
      final devices = await client.devices(session.accessToken);
      _applyRelayDevices(account, session.accessToken, devices);
      _store.markSecretsDirty();
      _scheduleSave();
      if (notify) notifyListeners();
      return RelayAccountResult(
        account: account,
        devices: devices.length,
        accessToken: session.accessToken,
      );
    } on RelayAuthException catch (error) {
      return RelayAccountResult(error: error.message);
    } catch (error) {
      return RelayAccountResult(error: friendlyNetworkError(error));
    } finally {
      client.close();
    }
  }

  /// Issues a one-time server pairing code for an account.
  Future<RelayPairingCode> createPairingCode(RelayAccount account) async {
    final refreshToken =
        await _store.secretStore.readSecret(
          AppState._relayRefreshKey(account.id),
        ) ??
        '';
    if (refreshToken.isEmpty) {
      throw const RelayAuthException(
        'Сессия relay не найдена. Войдите в аккаунт заново.',
      );
    }
    final client = RelayAuthClient(account.url);
    try {
      final session = await client.refresh(refreshToken);
      await _store.secretStore.writeSecret(
        AppState._relayRefreshKey(account.id),
        session.refreshToken,
      );
      _relayAccessExpiry[account.id] = session.accessExpiresAt;
      final pairing = await client.pairingCode(session.accessToken);
      _store.markSecretsDirty();
      return pairing;
    } finally {
      client.close();
    }
  }

  /// Best-effort refresh of all accounts after launch.
  Future<void> refreshRelayAccounts() async {
    for (final account in List.of(data.relayAccounts)) {
      _relayAccessExpiry.remove(account.id);
      await syncRelayAccount(account, notify: false);
    }
    notifyListeners();
  }

  /// Makes sure a server linked to an account has a fresh access token.
  Future<bool> ensureRelayToken(ServerConfig server) async {
    final accountId = server.relayAccountId.trim();
    if (accountId.isEmpty) return true;
    final account = data.relayAccounts
        .where((item) => item.id == accountId)
        .toList();
    if (account.isEmpty) return true;
    // An account id alone is not enough: the link is only valid while the
    // server points at the same relay origin. Otherwise a profile could move
    // the address and wait for the next refresh to receive a fresh token.
    if (server.normalizedRelay.toLowerCase() !=
        account.first.normalizedUrl.toLowerCase()) {
      // Fail closed: callers ignore the return value, so drop the credentials
      // here instead of letting relayHeaders send the old token to a new
      // address.
      server.clearRelayIdentity();
      _store.markSecretsDirty();
      _scheduleSave();
      return true;
    }
    final expiry = _relayAccessExpiry[accountId];
    if (server.relayToken.trim().isNotEmpty &&
        expiry != null &&
        DateTime.now().isBefore(expiry.subtract(const Duration(minutes: 2)))) {
      return true;
    }
    if (server.relayToken.trim().isNotEmpty && expiry == null) {
      // A token loaded from the keystore has no known expiry. Try it; a 401
      // triggers a refresh in refreshModels.
      return true;
    }
    final result = await syncRelayAccount(account.first);
    return result.ok;
  }

  Future<void> removeRelayAccount(RelayAccount account) async {
    String? access;
    for (final server in data.servers) {
      if (server.relayAccountId == account.id) {
        if (server.relayToken.isNotEmpty) access = server.relayToken;
        break;
      }
    }
    if (access != null) {
      final client = RelayAuthClient(account.url);
      await client.logout(access);
      client.close();
    }
    await _store.secretStore.deleteSecret(
      AppState._relayRefreshKey(account.id),
    );
    _relayAccessExpiry.remove(account.id);
    data.relayAccounts.removeWhere((item) => item.id == account.id);
    final removed = data.servers
        .where((server) => server.relayAccountId == account.id)
        .map((server) => server.id)
        .toList();
    for (final id in removed) {
      data.servers.removeWhere((server) => server.id == id);
      _catalog.remove(id);
      _bridgeApplied.removeWhere((key, _) => key.startsWith('$id|'));
      _generation.resetBridgeForServer(id);
      unawaited(_deleteServerSecrets(id));
    }
    if (removed.contains(data.activeServerId)) {
      data.activeServerId = data.servers.isNotEmpty
          ? data.servers.first.id
          : null;
    }
    _scheduleSave();
    notifyListeners();
  }

  /// Creates or updates server profiles for the devices of an account.
  void _applyRelayDevices(
    RelayAccount account,
    String accessToken,
    List<RelayDevice> devices,
  ) {
    final relayUrl = account.normalizedUrl.toLowerCase();
    final accessible = <String>{};
    for (final device in devices) {
      accessible.add(device.id);
      ServerConfig? server;
      for (final candidate in data.servers) {
        if (candidate.relayAccountId == account.id &&
            candidate.relayDevice == device.id) {
          server = candidate;
          break;
        }
      }
      if (server == null) {
        for (final candidate in data.servers) {
          if (candidate.relayDevice == device.id &&
              candidate.normalizedRelay.toLowerCase() == relayUrl) {
            server = candidate;
            break;
          }
        }
      }
      final created = server == null;
      if (server == null) {
        server = ServerConfig(
          id: newId(),
          name: device.name,
          baseUrl: device.localLMStudio,
          bridgeUrl: device.localBridge,
          pluginUrl: device.localPlugin,
          apiKey: device.isOwner ? device.apiKey : '',
          pluginToken: device.isOwner ? device.pluginToken : '',
          relayUrl: account.url,
          relayDevice: device.id,
          relayToken: accessToken,
          relayAccountId: account.id,
          relayAccess: device.isOwner ? 'owner' : 'shared',
          relayOwner: device.owner,
          connectionMode: ServerConnectionMode.mixed,
        );
        data.servers.add(server);
      }
      server.relayUrl = account.url;
      server.relayDevice = device.id;
      server.relayToken = accessToken;
      server.relayAccountId = account.id;
      server.relayAccess = device.isOwner ? 'owner' : 'shared';
      server.relayOwner = device.owner;
      server.relayAccessLost = false;
      server.connectionMode = ServerConnectionMode.mixed;
      server.relayActive = null;
      if (device.localLMStudio.isNotEmpty) {
        server.baseUrl = device.localLMStudio;
      }
      if (device.localBridge.isNotEmpty) server.bridgeUrl = device.localBridge;
      if (device.localPlugin.isNotEmpty) server.pluginUrl = device.localPlugin;
      if (device.isOwner) {
        if (device.apiKey.isNotEmpty) server.apiKey = device.apiKey;
        if (device.pluginToken.isNotEmpty) {
          server.pluginToken = device.pluginToken;
        }
      }
      server.connectionMode = device.isOwner && device.localLMStudio.isNotEmpty
          ? ServerConnectionMode.mixed
          : ServerConnectionMode.relay;
      if (device.e2ePublicKey.isNotEmpty) {
        server.relayE2e = true;
        server.relayPublicKey = device.e2ePublicKey;
      }
      if (created ||
          server.name.isEmpty ||
          server.name == 'LM Studio' ||
          server.name == device.id) {
        server.name = device.name;
      }
    }
    for (final server in data.servers) {
      if (server.relayAccountId == account.id &&
          !accessible.contains(server.relayDevice)) {
        server.relayAccessLost = true;
      }
    }
    if (data.activeServerId != null) {
      final active = serverById(data.activeServerId);
      if (active != null && active.relayAccessLost) {
        final visible = servers;
        data.activeServerId = visible.isNotEmpty ? visible.first.id : null;
      }
    }
    data.activeServerId ??= servers.isNotEmpty ? servers.first.id : null;
  }
}
