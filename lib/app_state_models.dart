part of 'app_state.dart';

bool _isOutOfMemoryError(Object error) {
  final text = error is ApiException ? error.message : error.toString();
  final lower = text.toLowerCase();
  return lower.contains('out of memory') ||
      lower.contains('cudamalloc') ||
      lower.contains('cuda malloc') ||
      lower.contains('failed to allocate') ||
      lower.contains('model_load_failed');
}

class _OomFallback {
  const _OomFallback({required this.launch});

  final LaunchSettings launch;
}

extension AppStateModels on AppState {
  // ------------------------------------------------------------- model loading

  LmModelInfo? _findModel(List<LmModelInfo> models, String key) {
    for (final model in models) {
      if (model.key == key) return model;
    }
    return null;
  }

  String _bridgeKey(ServerConfig server, ChatSession chat) =>
      '${server.id}|${chat.model}';

  String _bridgeSignature(LaunchSettings launch) => [
    launch.contextLength ?? 'auto',
    launch.ttlSeconds ?? 'auto',
    launch.gpuRatio ?? 'auto',
  ].join('|');

  /// Checks that the GPU bridge is reachable and `lms` is installed.
  Future<BridgeHealth> bridgeHealth(ServerConfig server) async {
    try {
      return await _client.bridgeHealth(server);
    } catch (error) {
      return BridgeHealth(ok: false, error: friendlyNetworkError(error));
    }
  }

  /// Asks the bridge how much memory the current launch settings would need.
  Future<BridgeEstimateResult> estimateLaunch(ChatSession chat) async {
    final server = serverById(chat.serverId) ?? activeServer;
    if (server == null || !server.hasBridge) {
      return const BridgeEstimateResult(error: 'Мостик не настроен');
    }
    if (chat.model.isEmpty) {
      return const BridgeEstimateResult(error: 'Сначала выберите модель');
    }
    try {
      return await _client.bridgeEstimate(
        server,
        chat.model,
        contextLength: chat.launch.contextLength,
        gpuRatio: chat.launch.gpuRatio,
      );
    } catch (error) {
      return BridgeEstimateResult(
        error: error is ApiException
            ? error.message
            : friendlyNetworkError(error),
      );
    }
  }

  /// Best-effort restore of the configuration that was loaded before a failed
  /// reload, so an unsuccessful "Загрузить" does not leave the server empty.
  Future<void> _restorePreviousInstance(
    ServerConfig server,
    ChatSession chat,
    LoadedInstance? previous,
  ) async {
    if (previous == null) return;
    try {
      if (server.hasBridge) {
        await _client.bridgeLoad(
          server,
          chat.model,
          contextLength: previous.contextLength,
        );
      } else {
        await _client.loadModel(
          server,
          chat.model,
          contextLength: previous.contextLength,
          evalBatchSize: previous.evalBatchSize,
          physicalBatchSize: previous.physicalBatchSize,
          maxConcurrentPredictions: previous.parallel,
          flashAttention: previous.flashAttention,
          offloadKvCache: previous.offloadKvCache,
        );
      }
      _catalog.set(server.id, await _client.fetchModelsInfo(server));
    } catch (_) {
      // The error that caused the reload failure is more useful to the user.
    }
  }

  /// A load configuration to try after an out-of-memory failure. The fallback
  /// always moves the model off the GPU; if necessary it also shrinks the
  /// context window.
  int? _reducedContext(int? context, int? maxContext) {
    final cap = maxContext != null && maxContext > 0 ? maxContext : 8192;
    final base = context != null && context > 0 ? context : cap;
    if (base <= 4096) return null;
    final half = base ~/ 2;
    if (half >= 4096) return half;
    return cap >= 4096 ? 4096 : cap;
  }

  List<_OomFallback> _oomFallbacks(LaunchSettings current, LmModelInfo? info) {
    final result = <_OomFallback>[];
    if (current.gpuRatio != 0.0) {
      result.add(_OomFallback(launch: current.copyWith(gpuRatio: 0.0)));
    }
    final reduced = _reducedContext(
      current.contextLength,
      info?.maxContextLength,
    );
    if (reduced != null && reduced != current.contextLength) {
      result.add(
        _OomFallback(
          launch: current.copyWith(gpuRatio: 0.0, contextLength: reduced),
        ),
      );
    }
    return result;
  }

  String _oomFallbackWarning(
    LaunchSettings original,
    LaunchSettings applied,
    LoadedInstance? instance,
  ) {
    final desired = formatContext(original.contextLength);
    final loaded = formatContext(
      instance?.contextLength ?? applied.contextLength,
    );
    if (desired != loaded) {
      return L10n.tf(
        'Не хватило памяти для контекста {desired}. Модель загружена на CPU '
        'с контекстом {loaded}. Ответы могут быть медленнее; настройки можно '
        'изменить в параметрах модели.',
        {'desired': desired, 'loaded': loaded},
      );
    }
    return L10n.t(
      'Не хватило памяти для GPU. Модель загружена на CPU. Ответы могут быть '
      'медленнее; настройки можно изменить в параметрах модели.',
    );
  }

  Future<String?> _loadBridgeWithOomFallback(
    ServerConfig server,
    ChatSession chat,
    LmModelInfo? info,
  ) async {
    final key = _bridgeKey(server, chat);
    for (final candidate in _oomFallbacks(chat.launch, info)) {
      try {
        await _client.bridgeLoad(
          server,
          chat.model,
          contextLength: candidate.launch.contextLength,
          ttlSeconds: candidate.launch.ttlSeconds,
          gpuRatio: candidate.launch.gpuRatio,
        );
        final after = await _client.fetchModelsInfo(server);
        _catalog.set(server.id, after);
        final current = _findModel(after, chat.model);
        if (current == null || !current.isLoaded) continue;
        _bridgeApplied[key] = _bridgeSignature(candidate.launch);
        return _oomFallbackWarning(
          chat.launch,
          candidate.launch,
          current.instance,
        );
      } catch (error) {
        if (!_isOutOfMemoryError(error)) rethrow;
      }
    }
    return null;
  }

  Future<String?> _loadDirectWithOomFallback(
    ServerConfig server,
    ChatSession chat,
    LmModelInfo? info,
  ) async {
    for (final candidate in _oomFallbacks(chat.launch, info)) {
      try {
        await _client.loadModel(
          server,
          chat.model,
          contextLength: candidate.launch.contextLength,
          evalBatchSize: candidate.launch.evalBatchSize,
          physicalBatchSize: candidate.launch.physicalBatchSize,
          maxConcurrentPredictions: candidate.launch.maxConcurrentPredictions,
          flashAttention: candidate.launch.flashAttention,
          offloadKvCache: candidate.launch.offloadKvCache,
          gpuRatio: candidate.launch.gpuRatio,
        );
        final after = await _client.fetchModelsInfo(server);
        _catalog.set(server.id, after);
        final current = _findModel(after, chat.model);
        if (current == null || !current.isLoaded) continue;
        return _oomFallbackWarning(
          chat.launch,
          candidate.launch,
          current.instance,
        );
      } catch (error) {
        if (!_isOutOfMemoryError(error)) rethrow;
      }
    }
    return null;
  }

  bool _hasExplicitLaunch(LaunchSettings launch) =>
      launch.contextLength != null ||
      launch.gpuRatio != null ||
      launch.flashAttention != null ||
      launch.offloadKvCache != null ||
      launch.evalBatchSize != null ||
      launch.physicalBatchSize != null ||
      launch.maxConcurrentPredictions != null;

  /// Unloads existing instances through REST, falling back to `lms unload`
  /// when the bridge is configured and the REST call fails.
  Future<void> _unloadInstances(
    ServerConfig server,
    ChatSession chat,
    LmModelInfo? info,
  ) async {
    if (info == null || info.loadedInstances.isEmpty) return;
    try {
      for (final instance in info.loadedInstances) {
        await _client.unloadModel(server, instance.id);
      }
    } catch (_) {
      if (!server.hasBridge) rethrow;
      await _client.bridgeUnload(server, model: chat.model);
    }
  }

  /// Ensures the model is loaded before the first chat request. Applies the
  /// context window and other launch settings; on old LM Studio builds without
  /// `/api/v1` it silently falls back to server-side JIT loading.
  Future<void> _ensureModelLoaded(
    ServerConfig server,
    ChatSession chat,
    ChatMessage placeholder,
  ) async {
    if (!server.supportsModelManagement) return;
    if (server.relayAccountId.isNotEmpty) {
      await ensureRelayToken(server);
    }
    await resolveTransport(server);
    await _detectProtocolIfNeeded(server);
    if (!server.supportsNativeModels) {
      // colibri and generic OpenAI servers have no load/unload endpoint: the
      // model is selected when the server starts. Refresh the list so the
      // header and context indicator stay current, then let the chat proceed.
      try {
        final infos = await _client.fetchModelsInfo(server);
        _catalog.set(server.id, infos);
      } catch (_) {
        // The chat request itself will report an unreachable or unauthorised
        // server with a better message than this best-effort refresh.
      }
      notifyListeners();
      return;
    }
    try {
      final infos = await _client.fetchModelsInfo(server);
      _catalog.set(server.id, infos);
      final info = _findModel(infos, chat.model);

      if (server.hasBridge) {
        final key = _bridgeKey(server, chat);
        final signature = _bridgeSignature(chat.launch);
        final applied = _bridgeApplied[key] == signature;
        if (info != null && info.isLoaded) {
          final loadedContext = info.instance?.contextLength;
          final desiredContext = chat.launch.contextLength;
          final mismatch =
              loadedContext != null &&
              desiredContext != null &&
              loadedContext != desiredContext;
          if (mismatch) {
            // Never unload a working model on the first message after a
            // restart: a larger context can fail with CUDA OOM and leave the
            // chat without an answer. Applying a new launch configuration is
            // an explicit action ("Перезагрузить" in the model settings).
            placeholder.notice = L10n.tf(
              'Модель уже загружена с контекстом {loaded}, выбран {desired}. '
              'Автоперезагрузка отключена, чтобы не потерять память. '
              'Нажмите «Перезагрузить» в настройках модели, чтобы применить '
              'новый контекст.',
              {
                'loaded': formatNumber(loadedContext),
                'desired': formatNumber(desiredContext),
              },
            );
          } else if (!applied) {
            // The loaded instance already satisfies the visible limits; do
            // not reload just because the app restarted and lost its
            // in-memory "already applied" marker.
            _bridgeApplied[key] = signature;
          }
          notifyListeners();
          return;
        }
        placeholder.status = 'Загружаю модель на GPU через мостик…';
        notifyListeners();
        final previous = info?.instance;
        var unloaded = false;
        try {
          await _unloadInstances(server, chat, info);
          unloaded = true;
          await _client.bridgeLoad(
            server,
            chat.model,
            contextLength: chat.launch.contextLength,
            ttlSeconds: chat.launch.ttlSeconds,
            gpuRatio: chat.launch.gpuRatio,
          );
        } catch (error) {
          if (unloaded) {
            await _restorePreviousInstance(server, chat, previous);
          }
          try {
            final after = await _client.fetchModelsInfo(server);
            _catalog.set(server.id, after);
            final current = _findModel(after, chat.model);
            if (current != null && current.isLoaded) {
              // The engine reported a crash but a model instance is alive and
              // the chat can continue. Do not turn a working answer into an
              // error message.
              _bridgeApplied[key] = signature;
              placeholder.status = null;
              placeholder.notice = L10n.t(
                'Модель загружена после сбоя движка: параметры GPU могли '
                'не примениться.',
              );
              notifyListeners();
              return;
            }
          } catch (_) {
            // Report the original load error below.
          }
          if (_isOutOfMemoryError(error)) {
            final warning = await _loadBridgeWithOomFallback(
              server,
              chat,
              info,
            );
            if (warning != null) {
              placeholder.status = null;
              placeholder.notice = warning;
              notifyListeners();
              return;
            }
          }
          rethrow;
        }
        _bridgeApplied[key] = signature;
        placeholder.status = null;
        _catalog.set(server.id, await _client.fetchModelsInfo(server));
        notifyListeners();
        return;
      }

      if (info == null || info.isLoaded) {
        notifyListeners();
        return;
      }
      placeholder.status = 'Загружаю модель…';
      notifyListeners();
      try {
        final loadResult = await _client.loadModel(
          server,
          chat.model,
          contextLength: chat.launch.contextLength,
          evalBatchSize: chat.launch.evalBatchSize,
          physicalBatchSize: chat.launch.physicalBatchSize,
          maxConcurrentPredictions: chat.launch.maxConcurrentPredictions,
          flashAttention: chat.launch.flashAttention,
          offloadKvCache: chat.launch.offloadKvCache,
          gpuRatio: chat.launch.gpuRatio,
        );
        if (loadResult.gpuConfirmed == false) {
          placeholder.notice =
              'Передача на GPU не применилась: LM Studio использует '
              'настройки сервера.';
        }
        placeholder.status = null;
        _catalog.set(server.id, await _client.fetchModelsInfo(server));
      } catch (error) {
        if (_isOutOfMemoryError(error)) {
          final warning = await _loadDirectWithOomFallback(server, chat, info);
          if (warning != null) {
            placeholder.status = null;
            placeholder.notice = warning;
            notifyListeners();
            return;
          }
        }
        rethrow;
      }
    } catch (error) {
      placeholder.status = null;
      final message = error is ApiException
          ? error.message
          : friendlyNetworkError(error);
      AppLog.instance.warning(
        'Не удалось подготовить модель',
        detail: '${chat.model}: $message',
      );
      if (error is! ApiException) _serverOnline[server.id] = false;
      if (server.hasBridge) {
        placeholder.notice = 'Модель не загружена через мостик: $message';
        statusMessage = L10n.tf(
          'Не удалось загрузить через мостик: {message}',
          {'message': message},
        );
      } else if (message.contains('404')) {
        // Older LM Studio builds have no native model API. JIT loading still
        // works, but the launch settings cannot be applied.
        if (_hasExplicitLaunch(chat.launch)) {
          placeholder.notice =
              'LM Studio не поддерживает /api/v1: контекст и '
              'параметры запуска не применены.';
        }
      } else {
        statusMessage = L10n.tf('Не удалось подготовить модель: {message}', {
          'message': message,
        });
      }
    } finally {
      notifyListeners();
    }
  }

  /// Loads (or reloads) the chat model with the configured launch settings.
  Future<LaunchApplyResult> applyLaunchSettings(ChatSession chat) async {
    final server = serverById(chat.serverId) ?? activeServer;
    if (server == null) {
      return const LaunchApplyResult(error: 'Сервер не найден');
    }
    if (server.relayAccountId.isNotEmpty) {
      await ensureRelayToken(server);
    }
    await resolveTransport(server);
    await _detectProtocolIfNeeded(server);
    if (chat.model.isEmpty) {
      return const LaunchApplyResult(error: 'Сначала выберите модель');
    }
    if (!server.supportsLaunchSettings) {
      return LaunchApplyResult(
        error: server.isColibri
            ? 'colibri задаёт модель и контекст при запуске `coli serve`; '
                  'перезапустите сервер с нужными параметрами.'
            : 'Этот сервер не поддерживает загрузку моделей через API.',
      );
    }
    try {
      final infos = await _client.fetchModelsInfo(server);
      _catalog.set(server.id, infos);
      final info = _findModel(infos, chat.model);
      final previous = info?.instance;
      var unloaded = false;

      try {
        if (server.hasBridge) {
          await _unloadInstances(server, chat, info);
          unloaded = true;
          await _client.bridgeLoad(
            server,
            chat.model,
            contextLength: chat.launch.contextLength,
            ttlSeconds: chat.launch.ttlSeconds,
            gpuRatio: chat.launch.gpuRatio,
          );
          _bridgeApplied[_bridgeKey(server, chat)] = _bridgeSignature(
            chat.launch,
          );
          _catalog.set(server.id, await _client.fetchModelsInfo(server));
          AppLog.instance.info(
            'Модель загружена через мостик',
            detail: chat.model,
          );
          notifyListeners();
          return const LaunchApplyResult(viaBridge: true);
        }

        await _unloadInstances(server, chat, info);
        unloaded = true;
        final result = await _client.loadModel(
          server,
          chat.model,
          contextLength: chat.launch.contextLength,
          evalBatchSize: chat.launch.evalBatchSize,
          physicalBatchSize: chat.launch.physicalBatchSize,
          maxConcurrentPredictions: chat.launch.maxConcurrentPredictions,
          flashAttention: chat.launch.flashAttention,
          offloadKvCache: chat.launch.offloadKvCache,
          gpuRatio: chat.launch.gpuRatio,
        );
        _catalog.set(server.id, await _client.fetchModelsInfo(server));
        AppLog.instance.info(
          result.warning == null
              ? 'Модель загружена'
              : 'Модель загружена с предупреждением',
          detail: result.warning ?? chat.model,
        );
        notifyListeners();
        return LaunchApplyResult(
          warning: result.warning,
          command: result.command,
        );
      } catch (error) {
        // Never leave the user with an unloaded model after a failed reload.
        if (unloaded) {
          await _restorePreviousInstance(server, chat, previous);
        }
        // A larger context than the GPU can hold is the common OOM case. If
        // the previous instance is back, report a warning instead of an
        // error: the chat can continue with the smaller context.
        if (previous != null && _isOutOfMemoryError(error)) {
          try {
            final after = await _client.fetchModelsInfo(server);
            _catalog.set(server.id, after);
            final current = _findModel(after, chat.model);
            if (current != null && current.isLoaded) {
              _bridgeApplied.remove(_bridgeKey(server, chat));
              notifyListeners();
              return LaunchApplyResult(
                viaBridge: server.hasBridge,
                warning: L10n.tf(
                  'Не хватило памяти для контекста {desired}. Модель '
                  'восстановлена с контекстом {loaded}. Уменьшите контекст '
                  'или GPU-ratio.',
                  {
                    'desired': formatContext(chat.launch.contextLength),
                    'loaded': formatContext(current.instance?.contextLength),
                  },
                ),
              );
            }
          } catch (_) {
            // Fall through to the original error.
          }
        }
        if (_isOutOfMemoryError(error)) {
          final warning = server.hasBridge
              ? await _loadBridgeWithOomFallback(server, chat, info)
              : await _loadDirectWithOomFallback(server, chat, info);
          if (warning != null) {
            notifyListeners();
            return LaunchApplyResult(
              viaBridge: server.hasBridge,
              warning: warning,
            );
          }
        }
        rethrow;
      }
    } catch (error) {
      final message = error is ApiException
          ? error.message
          : friendlyNetworkError(error);
      AppLog.instance.error(
        'Не удалось применить настройки запуска',
        detail: '${chat.model}: $message',
      );
      if (error is! ApiException) _serverOnline[server.id] = false;
      return LaunchApplyResult(
        error: server.hasBridge ? 'Мостик: $message' : message,
      );
    }
  }

  Future<String?> unloadChatModel(ChatSession chat) async {
    final server = serverById(chat.serverId) ?? activeServer;
    if (server == null) return 'Сервер не найден';
    if (chat.model.isEmpty) return 'Модель не выбрана';
    await resolveTransport(server);
    await _detectProtocolIfNeeded(server);
    if (!server.supportsNativeModels) {
      return server.isColibri
          ? 'colibri обслуживает модель постоянно; выгрузки через API нет.'
          : 'Этот сервер не поддерживает выгрузку моделей через API.';
    }
    try {
      final infos = await _client.fetchModelsInfo(server);
      _catalog.set(server.id, infos);
      final info = _findModel(infos, chat.model);
      if (info == null || !info.isLoaded) {
        return 'Модель не загружена';
      }
      if (server.hasBridge) {
        await _unloadInstances(server, chat, info);
        _bridgeApplied.remove(_bridgeKey(server, chat));
      } else {
        for (final instance in info.loadedInstances) {
          await _client.unloadModel(server, instance.id);
        }
      }
      _catalog.set(server.id, await _client.fetchModelsInfo(server));
      notifyListeners();
      return null;
    } catch (error) {
      return error is ApiException
          ? error.message
          : friendlyNetworkError(error);
    }
  }
}
