part of 'app_state.dart';

extension AppStateGeneration on AppState {
  String get liteRtLabel => switch (data.liteRtMode) {
    LiteRtMode.cpu => 'LiteRT-LM · CPU',
    LiteRtMode.gpu => 'LiteRT-LM · GPU / CPU',
    LiteRtMode.disabled => L10n.t('LiteRT-LM · выключено'),
  };

  void setLiteRtMode(LiteRtMode mode) {
    if (mode == data.liteRtMode) return;
    data.liteRtMode = mode;
    if (mode == LiteRtMode.disabled) {
      for (final chat in data.chats.where((chat) => chat.isLiteRt)) {
        _generation.stop(chat.id);
      }
    }
    unawaited(ModelStore.evict());
    _scheduleSave();
    notifyListeners();
  }

  bool rejectUnavailableGeneration(ChatSession chat) {
    // Transport discovery can suspend generation before the controller starts.
    if (chat.messages.any((m) => m.streaming)) return true;
    if (chat.isLiteRt && !LocalModel.validKey.hasMatch(chat.source.id)) {
      statusMessage = L10n.t('Импортируйте модель на это устройство');
      notifyListeners();
      return true;
    }
    if (chat.mode != null && !modeApproved(chat)) {
      statusMessage = L10n.t(
        'Режим недоступен. Чат можно читать и экспортировать.',
      );
      notifyListeners();
      return true;
    }
    if (!chat.isLiteRt || data.liteRtMode != LiteRtMode.disabled) return false;
    statusMessage = L10n.t('Локальная генерация отключена');
    notifyListeners();
    return true;
  }

  /// Re-attaches to answers whose bridge jobs were still running when the app
  /// was closed. The generation itself continued on the server.
  Future<void> _resumePendingJobs({ChatSession? onlyChat}) async {
    if (isDisconnected) return;
    final chats = onlyChat == null ? [...data.chats] : [onlyChat];
    for (final chat in chats) {
      if (!modeApproved(chat) || chat.isLiteRt || isGenerating(chat)) continue;
      final messages = [...chat.messages];
      for (final message in messages) {
        if (!message.hasPendingJob) continue;
        final server = serverById(message.jobServerId ?? chat.serverId);
        if (server == null || !server.hasBridge) {
          _clearPendingJob(message);
          _scheduleSave();
          continue;
        }
        await _resumeJob(chat, message, server);
      }
    }
  }

  /// Re-attaches to one answer after a network drop, without restarting the
  /// app. Used by the "Догрузить ответ" action in the message bubble.
  Future<void> resumeMessage(ChatSession chat, ChatMessage message) async {
    if (!modeApproved(chat) ||
        chat.isLiteRt ||
        isGenerating(chat) ||
        !message.hasPendingJob) {
      return;
    }
    if (isDisconnected) {
      _rejectDisconnected();
      return;
    }
    final server = serverById(message.jobServerId ?? chat.serverId);
    if (server == null || !server.hasBridge) {
      _clearPendingJob(message);
      _scheduleSave();
      notifyListeners();
      return;
    }
    await _resumeJob(chat, message, server);
  }

  void _clearPendingJob(ChatMessage message) {
    message.jobId = null;
    message.jobServerId = null;
    message.jobSeq = 0;
  }

  void _reportBridgeRetry(ChatMessage message, bool retrying) {
    if (_disposed || !message.streaming) return;
    message.status = retrying ? 'Восстанавливаем соединение…' : null;
    notifyListeners();
  }

  Future<void> _resumeJob(
    ChatSession chat,
    ChatMessage message,
    ServerConfig server,
  ) async {
    if (isGenerating(chat)) return;
    final keepAlive = data.backgroundGeneration;
    message.streaming = true;
    message.activeVersion = 0;
    message.error = null;
    message.generationStartedAt ??= DateTime.now();
    AppLog.instance.info(
      'Догрузка ответа с мостика',
      detail: 'задание ${message.jobId}, модель ${message.model}',
    );
    notifyListeners();
    if (keepAlive) await BackgroundKeepAlive.start('Догружаю ответ…');
    final generation = Stopwatch()..start();
    final partial = Stopwatch()..start();
    final uiTicker = Stopwatch()..start();
    var lastUiMs = -1000;
    var hadError = false;
    int? serverElapsedMs;
    try {
      final stream = _generation.attachBridgeJob(
        server: server,
        chat: chat,
        message: message,
        since: message.jobSeq,
        onSeq: (next) => message.jobSeq = next,
        onRetryChanged: (retrying) => _reportBridgeRetry(message, retrying),
      );
      await for (final chunk in stream) {
        if (chunk.usage != null) _applyUsage(message, chunk.usage!);
        if (chunk.elapsedMs != null) serverElapsedMs = chunk.elapsedMs;
        message.content += chunk.content;
        message.reasoning += chunk.reasoning;
        if (partial.elapsed >= const Duration(seconds: 2)) {
          partial.reset();
          _scheduleSave();
        }
        // Same coalescing as a normal generation: do not rebuild the whole
        // chat for every token.
        final uiMs = uiTicker.elapsedMilliseconds;
        if (uiMs - lastUiMs >= 50) {
          lastUiMs = uiMs;
          notifyListeners();
        }
      }
    } catch (error) {
      if (!_generation.isAborted(chat.id)) {
        hadError = true;
        final text = error is ApiException
            ? error.message
            : friendlyNetworkError(error);
        AppLog.instance.warning('Не удалось догрузить ответ', detail: text);
        if (error is! ApiException) _serverOnline[server.id] = false;
        if (message.content.trim().isEmpty) {
          message.error = text;
        } else {
          statusMessage = L10n.tf('Не удалось догрузить ответ: {text}', {
            'text': text,
          });
        }
      }
    } finally {
      generation.stop();
      final aborted = _generation.isAborted(chat.id);
      message.streaming = false;
      final producedNothing =
          message.content.trim().isEmpty && message.reasoning.trim().isEmpty;
      if (producedNothing) {
        message.promptTokens = null;
        message.completionTokens = null;
        message.totalTokens = null;
        message.generationMs = null;
        message.firstTokenMs = null;
        message.tokensEstimated = false;
      } else {
        final started = message.generationStartedAt;
        message.generationMs =
            serverElapsedMs ??
            (started != null
                ? DateTime.now().difference(started).inMilliseconds
                : generation.elapsedMilliseconds);
        _applyTokenFallback(message, ContextBuilder.history(chat, message));
      }
      message.generationStartedAt = null;
      // Keep the job id after a network failure so "Догрузить ответ" can try
      // again. It is only safe to forget once the answer completed or the user
      // explicitly stopped it.
      if (!hadError || aborted) {
        message.jobId = null;
        message.jobServerId = null;
        message.jobSeq = 0;
      }
      chat.updatedAt = DateTime.now();
      _scheduleSave();
      _generation.finish(chat.id);
      AppLog.instance.info(
        'Догрузка завершена',
        detail: '${generation.elapsedMilliseconds} мс',
      );
      notifyListeners();
      if (keepAlive) await BackgroundKeepAlive.stop();
    }
  }

  Future<void> send(
    String text, {
    List<ChatAttachment> attachments = const [],
    VoidCallback? onAccepted,
  }) async {
    final chat = activeChat;
    final trimmed = text.trim();
    if (chat == null ||
        isGenerating(chat) ||
        (trimmed.isEmpty && attachments.isEmpty)) {
      return;
    }

    if (rejectUnavailableGeneration(chat)) return;
    if (isDisconnected && !chat.isLiteRt) {
      _rejectDisconnected();
      return;
    }

    final server = remoteForChat(chat);
    if (server == null && !chat.isLiteRt) {
      statusMessage = L10n.t('Сначала добавьте сервер в настройках');
      notifyListeners();
      return;
    }
    if (chat.model.isEmpty) {
      statusMessage = L10n.t('Выберите модель');
      notifyListeners();
      return;
    }
    final formatError =
        chat.responseFormat.validationError ??
        server?.responseFormatError(chat.responseFormat);
    if (formatError != null) {
      statusMessage = L10n.t(formatError);
      notifyListeners();
      return;
    }
    final security = server?.generationSecurityError;
    if (security != null) {
      statusMessage = security;
      notifyListeners();
      return;
    }
    final capabilities = capabilitiesFor(chat);
    if ((!capabilities.images && attachments.isNotEmpty) ||
        (!capabilities.structuredOutput && !chat.responseFormat.isText)) {
      statusMessage = L10n.t(
        chat.isLiteRt
            ? 'LiteRT-LM поддерживает только текст'
            : 'Модель не поддерживает изображения',
      );
      notifyListeners();
      return;
    }
    final outgoing = ChatMessage(
      id: newId(),
      role: 'user',
      content: trimmed,
      attachments: attachments,
    );
    final placeholder = ChatMessage(
      id: newId(),
      role: 'assistant',
      model: chat.model,
    )..streaming = true;
    final prepared = _prepareMode(chat, placeholder, pending: outgoing);
    if (chat.mode != null && prepared == null) return;
    onAccepted?.call();
    if (chat.archived) chat.archived = false;
    chat.messages.add(outgoing);
    chat.messages.add(placeholder);
    if (chat.title == 'Новый чат') {
      chat.title = trimmed.isEmpty
          ? L10n.t('Изображение')
          : titleFromPrompt(trimmed);
    }
    await _generate(
      chat: chat,
      server: server,
      placeholder: placeholder,
      prepared: prepared,
    );
  }

  /// Continues the last answer instead of starting a new one or replacing it.
  Future<void> continueGeneration() async {
    final chat = activeChat;
    if (chat == null || isGenerating(chat)) return;
    if (rejectUnavailableGeneration(chat)) return;
    if (isDisconnected && !chat.isLiteRt) {
      _rejectDisconnected();
      return;
    }
    final index = chat.messages.lastIndexWhere((m) => m.role == 'assistant');
    if (index == -1) return;
    if (index != chat.messages.length - 1) {
      statusMessage = L10n.t('Продолжить можно только последний ответ');
      notifyListeners();
      return;
    }
    final message = chat.messages[index];
    if (message.displayContent.trim().isEmpty) return;
    final server = remoteForChat(chat);
    if (server == null && !chat.isLiteRt) {
      statusMessage = L10n.t('Сначала добавьте сервер в настройках');
      notifyListeners();
      return;
    }
    if (chat.model.isEmpty) {
      statusMessage = L10n.t('Выберите модель');
      notifyListeners();
      return;
    }
    final prepared = _prepareMode(chat, message, continuation: true);
    if (chat.mode != null && prepared == null) return;
    if (!message.viewingLatest) {
      final selected = message.displayContent;
      message.archiveCurrent(model: message.model);
      message.content = selected;
    }
    message.activeVersion = 0;
    message.error = null;
    message.streaming = true;
    final before = message.content;
    final canRetry = await _generate(
      chat: chat,
      server: server,
      placeholder: message,
      prepared: prepared,
      isContinuation: true,
    );

    // Some chat templates reject a trailing assistant message or return
    // nothing. Retry once with the partial answer inside a user instruction.
    if (!chat.isLiteRt &&
        canRetry &&
        message.content == before &&
        (prepared == null || prepared.continuationFallback != null)) {
      message.error = null;
      await _generate(
        chat: chat,
        server: server,
        placeholder: message,
        prepared: prepared,
        isContinuation: true,
        continuationInstruction: true,
      );
    }
  }

  /// Streams one answer into [placeholder]. Shared by a new message and by
  /// regeneration, so both paths persist partial text and bridge jobs the same
  /// way.
  /// Returns false if validation or cancellation rules out a fallback.
  Future<bool> _generate({
    required ChatSession chat,
    required ServerConfig? server,
    required ChatMessage placeholder,
    required ModeRequest? prepared,
    bool isRegeneration = false,
    bool isContinuation = false,
    bool continuationInstruction = false,
    bool allowTransportRetry = true,
    bool allowAuthRetry = true,
    bool manageApprovals = true,
  }) async {
    final formatError =
        chat.responseFormat.validationError ??
        server?.responseFormatError(chat.responseFormat);
    if (formatError != null) {
      placeholder.streaming = false;
      placeholder.error = L10n.t(formatError);
      chat.updatedAt = DateTime.now();
      _scheduleSave();
      notifyListeners();
      return false;
    }
    if (server != null &&
        !server.isExternal &&
        server.relayAccountId.isNotEmpty) {
      await ensureRelayToken(server);
    }
    final transportProbe = server == null ? null : prepareTransport(server);
    if (transportProbe != null) await transportProbe;
    if (prepared != null && !modeApproved(chat)) {
      placeholder.streaming = false;
      placeholder.error = L10n.t('Проверьте настройки режима');
      notifyListeners();
      return false;
    }
    final security = server?.generationSecurityError;
    if (security != null) {
      placeholder.streaming = false;
      placeholder.error = security;
      chat.updatedAt = DateTime.now();
      _scheduleSave();
      notifyListeners();
      return false;
    }
    final contentBefore = placeholder.content;
    final reasoningBefore = placeholder.reasoning;
    final promptBefore = placeholder.promptTokens;
    final completionBefore = placeholder.completionTokens;
    final totalBefore = placeholder.totalTokens;
    final generationBefore = placeholder.generationMs;
    final firstTokenBefore = placeholder.firstTokenMs;
    final estimatedBefore = placeholder.tokensEstimated;
    final toolsBefore = placeholder.toolCalls.length;
    if (isGenerating(chat)) return false;
    if (server != null) _lastModel = chat.model;
    placeholder.model = chat.model;
    placeholder.promptTokens = null;
    placeholder.completionTokens = null;
    placeholder.totalTokens = null;
    placeholder.generationMs = null;
    placeholder.firstTokenMs = null;
    placeholder.tokensEstimated = false;
    placeholder.generationStartedAt = null;
    placeholder.editedAt = null;
    placeholder.notice = null;
    placeholder.error = null;
    statusMessage = null;
    chat.updatedAt = DateTime.now();
    notifyListeners();

    final history = prepared != null
        ? (continuationInstruction
              ? prepared.continuationFallback!
              : prepared.history)
        : isContinuation
        ? ContextBuilder.continuation(
            chat,
            placeholder,
            asInstruction: continuationInstruction || chat.isLiteRt,
          )
        : ContextBuilder.history(chat, placeholder);
    AppLog.instance.info(
      isContinuation ? 'Продолжение генерации' : 'Начало генерации',
      detail:
          'чат ${chat.id}, модель ${chat.model}, сообщений ${history.length}',
    );

    final stream = _generation.begin(
      liteRtMode: data.liteRtMode,
      server: server,
      chat: chat,
      placeholder: placeholder,
      history: history,
      operation: isContinuation
          ? GenerationOperation.continuation
          : isRegeneration
          ? GenerationOperation.regenerate
          : GenerationOperation.send,
      onBridgeUnsupported: (message) {
        statusMessage = message;
        notifyListeners();
      },
      onJobChanged: _scheduleSave,
      onRetryChanged: (retrying) => _reportBridgeRetry(placeholder, retrying),
    );
    if (server != null && manageApprovals) _startApprovals(server);

    final keepAlive = data.backgroundGeneration;
    if (keepAlive) await BackgroundKeepAlive.start('Готовится ответ…');
    final partial = Stopwatch()..start();
    final uiTicker = Stopwatch()..start();
    var lastUiMs = -1000;
    final generation = Stopwatch();
    int? serverElapsedMs;
    var retryTransport = false;
    var retryAuth = false;
    var willRetry = false;
    late final bool aborted;

    try {
      if (server != null && chat.launch.loadOnDemand) {
        await _ensureModelLoaded(server, chat, placeholder);
      }
      // Do not count model loading in the generation speed.
      placeholder.generationStartedAt = DateTime.now();
      generation.start();
      _scheduleSave();
      await for (final chunk in stream) {
        if (chunk.usage != null) _applyUsage(placeholder, chunk.usage!);
        if (chunk.elapsedMs != null) serverElapsedMs = chunk.elapsedMs;
        if (chunk.notice != null && chunk.notice!.trim().isNotEmpty) {
          placeholder.notice = chunk.notice!.trim();
          _scheduleSave();
          notifyListeners();
        }
        final toolCall = chunk.toolCall;
        if (toolCall != null) {
          applyToolCallEvent(placeholder.toolCalls, toolCall);
          _scheduleSave();
        }
        if (chunk.notice != null) {
          placeholder.notice = chunk.notice;
          statusMessage = chunk.notice;
          _scheduleSave();
        }
        if (placeholder.firstTokenMs == null &&
            (chunk.content.isNotEmpty || chunk.reasoning.isNotEmpty)) {
          placeholder.firstTokenMs = generation.elapsedMilliseconds;
        }
        placeholder.content += chunk.content;
        placeholder.reasoning += chunk.reasoning;
        if (partial.elapsed >= const Duration(seconds: 2)) {
          partial.reset();
          _scheduleSave();
        }
        // A model can emit dozens of chunks per second. Rebuilding the whole
        // chat for each token is wasteful; coalesce UI updates to ~20 fps.
        final uiMs = uiTicker.elapsedMilliseconds;
        if (uiMs - lastUiMs >= 50) {
          lastUiMs = uiMs;
          notifyListeners();
        }
      }
    } catch (error) {
      if (!_generation.isAborted(chat.id)) {
        final producedNothing =
            placeholder.content == contentBefore &&
            placeholder.reasoning == reasoningBefore &&
            placeholder.toolCalls.length == toolsBefore;
        if (server != null &&
            allowAuthRetry &&
            producedNothing &&
            error is ApiException &&
            error.message.contains('401') &&
            server.relayAccountId.isNotEmpty) {
          final account = data.relayAccounts
              .where((item) => item.id == server.relayAccountId)
              .toList();
          if (account.isNotEmpty) {
            final synced = await syncRelayAccount(account.first, notify: false);
            if (synced.ok) {
              retryAuth = true;
              placeholder.error = null;
            }
          }
        }
        if (retryAuth) {
          // The access token was refreshed; retry below.
          willRetry = true;
        } else if (server != null &&
            allowTransportRetry &&
            producedNothing &&
            error is! ApiException) {
          // The connection dropped before the first token. In mixed mode flip
          // to the other transport; otherwise give the network one short
          // second chance. The answer is still empty, so a retry cannot
          // duplicate visible text.
          retryTransport = true;
          willRetry = true;
          if (server.connectionMode == ServerConnectionMode.mixed &&
              server.relayConfigured) {
            server.relayActive = !(server.relayActive ?? true);
            _transportCheckedAt[server.id] = DateTime.now();
          }
          placeholder.error = null;
          statusMessage = 'Соединение прервалось, повторяю…';
        } else {
          placeholder.error = error is ApiException
              ? error.message
              : friendlyNetworkError(error);
          AppLog.instance.error(
            'Ошибка генерации',
            detail: '${placeholder.model}: ${placeholder.error}',
          );
          if (server != null && error is! ApiException) {
            _serverOnline[server.id] = false;
          }
        }
      }
    } finally {
      generation.stop();
      aborted = _generation.isAborted(chat.id);
      placeholder.streaming = false;
      placeholder.status = null;
      // Tools run only on the native MCP stream, which cannot be resumed after
      // it closes. A call still `running` here will never get its result, so
      // mark it interrupted instead of leaving the card spinning forever.
      interruptPendingToolCalls(placeholder.toolCalls);
      final addedContent = placeholder.content.length > contentBefore.length
          ? placeholder.content.substring(contentBefore.length)
          : '';
      final addedReasoning =
          placeholder.reasoning.length > reasoningBefore.length
          ? placeholder.reasoning.substring(reasoningBefore.length)
          : '';
      final producedNothing =
          addedContent.trim().isEmpty &&
          addedReasoning.trim().isEmpty &&
          placeholder.toolCalls.length == toolsBefore;
      if (willRetry) {
        // The request below starts from the same empty placeholder.
      } else if (placeholder.error == null && producedNothing) {
        if (isContinuation) {
          statusMessage = aborted
              ? 'Продолжение остановлено'
              : 'Модель не продолжила ответ';
        } else {
          placeholder.error = aborted
              ? 'Остановлено'
              : 'Модель вернула пустой ответ';
        }
      }
      // A failed regeneration should not replace the answer the user already
      // had: put the previous variant back and report the problem separately.
      if (isRegeneration && producedNothing && placeholder.hasVersions) {
        final problem = placeholder.error;
        placeholder.restoreLatestArchived();
        placeholder.jobId = null;
        placeholder.jobServerId = null;
        placeholder.jobSeq = 0;
        if (problem != null) {
          statusMessage = L10n.tf('Новый вариант не получен: {problem}', {
            'problem': problem,
          });
        }
      } else if (producedNothing) {
        if (isContinuation) {
          // Keep the statistics that described the original answer.
          placeholder.promptTokens = promptBefore;
          placeholder.completionTokens = completionBefore;
          placeholder.totalTokens = totalBefore;
          placeholder.generationMs = generationBefore;
          placeholder.firstTokenMs = firstTokenBefore;
          placeholder.tokensEstimated = estimatedBefore;
        } else {
          // No answer means no meaningful speed or token statistics.
          placeholder.promptTokens = null;
          placeholder.completionTokens = null;
          placeholder.totalTokens = null;
          placeholder.generationMs = null;
          placeholder.firstTokenMs = null;
          placeholder.tokensEstimated = false;
        }
      } else {
        placeholder.generationMs =
            serverElapsedMs ?? generation.elapsedMilliseconds;
        _applyTokenFallback(
          placeholder,
          history,
          completionText: isContinuation ? addedContent : null,
          reasoningText: isContinuation ? addedReasoning : null,
        );
      }
      placeholder.generationStartedAt = null;
      // A failed bridge job may still be running on the server: keep its id so
      // the next launch can pick the rest of the answer up.
      if (placeholder.error == null || aborted) {
        placeholder.jobId = null;
        placeholder.jobServerId = null;
        placeholder.jobSeq = 0;
      }
      chat.updatedAt = DateTime.now();
      _scheduleSave();
      if (server != null && manageApprovals) _stopApprovals(server.id);
      _generation.finish(chat.id);
      AppLog.instance.info(
        aborted ? 'Генерация остановлена' : 'Генерация завершена',
        detail:
            '${generation.elapsedMilliseconds} мс, '
            'токенов ${placeholder.completionTokens ?? 0}',
      );
      notifyListeners();
      if (keepAlive) await BackgroundKeepAlive.stop();
    }

    if ((retryTransport || retryAuth) && !aborted) {
      placeholder.error = null;
      placeholder.streaming = false;
      if (retryTransport) {
        notifyListeners();
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      return _generate(
        chat: chat,
        server: server,
        placeholder: placeholder,
        isRegeneration: isRegeneration,
        isContinuation: isContinuation,
        continuationInstruction: continuationInstruction,
        prepared: prepared,
        allowTransportRetry: retryTransport ? false : allowTransportRetry,
        allowAuthRetry: retryAuth ? false : allowAuthRetry,
      );
    }
    return !aborted;
  }

  void _applyUsage(ChatMessage message, ChatUsage usage) {
    if (usage.promptTokens != null) message.promptTokens = usage.promptTokens;
    if (usage.completionTokens != null) {
      message.completionTokens = usage.completionTokens;
    }
    if (usage.totalTokens != null) message.totalTokens = usage.totalTokens;
    message.tokensEstimated = false;
  }

  /// Fills in token counts when LM Studio did not return `usage`.
  void _applyTokenFallback(
    ChatMessage message,
    List<Map<String, dynamic>> history, {
    String? completionText,
    String? reasoningText,
  }) {
    if (message.promptTokens == null) {
      var prompt = 0;
      for (final item in history) {
        final content = item['content'];
        if (content is String) {
          prompt += estimateTokens(content);
        } else if (content is List) {
          for (final part in content) {
            if (part is Map && part['type'] == 'text') {
              prompt += estimateTokens(part['text']?.toString() ?? '');
            } else if (part is Map && part['type'] == 'image_url') {
              // Rough vision-token estimate; the server's usage is exact.
              prompt += 256;
            }
          }
        }
      }
      message.promptTokens = prompt;
      message.tokensEstimated = true;
    }
    if (message.completionTokens == null) {
      message.completionTokens =
          estimateTokens(completionText ?? message.content) +
          estimateTokens(reasoningText ?? message.reasoning);
      message.tokensEstimated = true;
    }
    message.totalTokens ??=
        (message.promptTokens ?? 0) + (message.completionTokens ?? 0);
  }

  void stop() {
    final chat = activeChat;
    if (chat == null || !isGenerating(chat)) return;
    AppLog.instance.info('Пользователь остановил генерацию');
    _generation.stop(chat.id);
    notifyListeners();
  }

  /// Generates the last answer again, keeping the previous one as a version.
  Future<void> regenerate() async {
    final chat = activeChat;
    if (chat == null || isGenerating(chat)) return;
    final lastUser = chat.messages.lastIndexWhere((m) => m.role == 'user');
    if (lastUser == -1) return;
    await generateAnswerFrom(chat, chat.messages[lastUser]);
  }

  /// Generates or regenerates the answer that follows [userMessage].
  ///
  /// Used by the user-message actions: a branch created from a user message has
  /// no answer yet, while a normal chat can regenerate the first answer. For
  /// older exchanges the caller must create a branch instead, so later messages
  /// are never silently discarded.
  Future<void> generateAnswerFrom(
    ChatSession chat,
    ChatMessage userMessage,
  ) async {
    if (!userMessage.isUser || isGenerating(chat)) return;
    if (rejectUnavailableGeneration(chat)) return;
    if (isDisconnected && !chat.isLiteRt) {
      _rejectDisconnected();
      return;
    }
    final index = chat.messages.indexWhere(
      (message) => message.id == userMessage.id,
    );
    if (index < 0) return;

    final server = remoteForChat(chat);
    if (server == null && !chat.isLiteRt) {
      statusMessage = L10n.t('Сначала добавьте сервер в настройках');
      notifyListeners();
      return;
    }
    if (chat.model.isEmpty) {
      statusMessage = L10n.t('Выберите модель');
      notifyListeners();
      return;
    }

    final next = index + 1 < chat.messages.length
        ? chat.messages[index + 1]
        : null;
    ChatMessage placeholder;
    var isRegeneration = false;
    if (next != null && next.role == 'assistant') {
      if (index + 2 < chat.messages.length) {
        statusMessage = L10n.t('Создайте ветку, чтобы изменить старый ответ');
        notifyListeners();
        return;
      }
      placeholder = next;
      isRegeneration = true;
    } else if (next == null) {
      placeholder = ChatMessage(
        id: newId(),
        role: 'assistant',
        model: chat.model,
      );
    } else {
      // The next message is another user message: there is no answer to
      // regenerate in this position.
      return;
    }

    final prepared = _prepareMode(chat, placeholder);
    if (chat.mode != null && prepared == null) return;
    if (isRegeneration) {
      placeholder.activeVersion = 0;
      placeholder.archiveCurrent(model: placeholder.model);
    } else {
      chat.messages.add(placeholder);
    }
    placeholder.streaming = true;
    placeholder.error = null;
    await _generate(
      prepared: prepared,
      chat: chat,
      server: server,
      placeholder: placeholder,
      isRegeneration: isRegeneration,
    );
  }

  void selectMessageVersion(ChatMessage message, int ordinal) {
    message.selectVersion(ordinal);
    _scheduleSave();
    notifyListeners();
  }

  void deleteMessageVersion(ChatMessage message, int ordinal) {
    message.deleteVersion(ordinal);
    _scheduleSave();
    notifyListeners();
  }

  /// Edits a user message. With [dropFollowing] the rest of the conversation
  /// is removed so the answer can be generated again from this message.
  void editUserMessage(
    ChatSession chat,
    ChatMessage message,
    String text, {
    bool dropFollowing = false,
  }) {
    if (!message.isUser) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty || message.content.trim() == trimmed) return;

    message.content = trimmed;
    if (dropFollowing) {
      final index = chat.messages.indexWhere((m) => m.id == message.id);
      if (index >= 0 && index + 1 < chat.messages.length) {
        chat.messages.removeRange(index + 1, chat.messages.length);
      }
    }
    chat.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
  }

  /// Replaces the answer with hand-written text. The previous answer stays in
  /// [ChatMessage.versions], so an edit never destroys history.
  void editMessage(ChatSession chat, ChatMessage message, String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty || message.streaming || message.isUser) return;
    if (message.displayContent.trim() == trimmed) return;

    message.archiveCurrent(model: message.model);
    message.content = trimmed;
    message.reasoning = '';
    message.error = null;
    message.editedAt = DateTime.now();
    message.activeVersion = 0;
    // The old token statistics described the original generation.
    message.promptTokens = null;
    message.completionTokens = null;
    message.totalTokens = null;
    message.generationMs = null;
    message.firstTokenMs = null;
    message.tokensEstimated = false;
    message.generationStartedAt = null;

    chat.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
  }

  void deleteMessage(ChatSession chat, ChatMessage message) {
    chat.messages.removeWhere((m) => m.id == message.id);
    _scheduleSave();
    notifyListeners();
  }
}
