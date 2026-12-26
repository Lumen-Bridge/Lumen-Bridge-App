part of 'app_state.dart';

extension AppStateChats on AppState {
  /// Apply a confirmed setup choice without redirecting an existing conversation.
  bool prepareFirstChat(
    ServerConfig server,
    String model, {
    required bool addServerProfile,
  }) {
    if (server.relayAccessLost) return false;
    if (addServerProfile) {
      addServer(server);
    } else if (serverById(server.id) == null) {
      return false;
    }
    final current = activeChat;
    if (current == null || current.isLiteRt || current.messages.isNotEmpty) {
      setActiveServer(server.id);
      newChat();
    }
    final chat = activeChat!;
    setChatServer(chat, server);
    setChatModel(chat, model);
    return true;
  }

  ChatSession newChat({LocalModel? local}) {
    final server = activeServer;
    final models = server == null
        ? const <LmModelInfo>[]
        : modelsFor(server.id);
    final firstModel = models.where((m) => m.isLlm).toList();
    final preferred = server?.defaultModel.trim() ?? '';
    final initialModel = server?.isExternal == true
        ? (preferred.isNotEmpty
              ? preferred
              : firstModel.isNotEmpty
              ? firstModel.first.key
              : '')
        : (_lastModel ??
              (firstModel.isNotEmpty ? firstModel.first.key : preferred));
    final chat = ChatSession(
      id: newId(),
      serverId: local == null
          ? server?.id ?? ''
          : '${ChatSession.localPrefix}${local.key}',
      model: local?.name ?? initialModel,
      temperature: data.defaultTemperature,
      topP: data.defaultTopP,
      topK: data.defaultTopK,
      repeatPenalty: data.defaultRepeatPenalty,
      maxTokens: data.defaultMaxTokens,
      systemPrompt: data.defaultSystemPrompt,
      responseFormat: local == null
          ? data.defaultResponseFormat
          : const ResponseFormat(),
      launch: data.defaultLaunch,
      sortOrder: _topSortOrder(archived: false, pinned: false),
    );
    data.chats.add(chat);
    activeChat = chat;
    _scheduleSave();
    notifyListeners();
    return chat;
  }

  /// Opens the composer for a new chat without collecting empty chats.
  ///
  /// Returns null when the active chat is already empty. Otherwise reuses an
  /// existing empty chat, or creates a new one when none is left.
  ChatSession? openNewChat() {
    final current = activeChat;
    if (current != null &&
        current.mode == null &&
        !current.isLiteRt &&
        current.messages.isEmpty) {
      return null;
    }
    for (final chat in activeChats) {
      if (chat.mode == null && !chat.isLiteRt && chat.messages.isEmpty) {
        selectChat(chat);
        return chat;
      }
    }
    return newChat();
  }

  Future<void> start() async {
    if (activeChat != null) return;
    final pruned = _pruneEmptyChats();
    if (pruned.isNotEmpty) _scheduleSave();
    final available = activeChats;
    if (available.isNotEmpty) {
      activeChat = available.first;
    } else {
      newChat();
    }
    notifyListeners();

    final chat = activeChat;
    final server = serverById(chat?.serverId);
    if (chat != null && server != null && !isDisconnected) {
      if (chat.model.isEmpty) {
        final result = await refreshModels(server);
        final preferred = server.defaultModel.trim();
        final llm = result.models.where((m) => m.isLlm).toList();
        if (chat.model.isEmpty && preferred.isNotEmpty) {
          chat.model = preferred;
          notifyListeners();
        } else if (chat.model.isEmpty && llm.isNotEmpty) {
          chat.model = llm.first.key;
          notifyListeners();
        }
      } else {
        // Needed for the context-window indicator; harmless when offline.
        unawaited(refreshModels(server));
      }
    }
  }

  void selectChat(ChatSession chat) {
    activeChat = chat;
    if (!chat.isLiteRt && chat.serverId.isNotEmpty && !isDisconnected) {
      data.activeServerId = chat.serverId;
    }
    final server = serverById(chat.serverId);
    if (server != null && !isDisconnected && _catalog.isStale(server.id)) {
      unawaited(refreshModels(server));
    }
    notifyListeners();
  }

  /// Creates a new chat from the messages up to [from] (inclusive).
  ///
  /// The source chat is never mutated. Branch metadata points at the immediate
  /// parent, so branches of branches form a flat list with a parent chain.
  ChatSession createBranch(ChatSession source, ChatMessage from) {
    final index = source.messages.indexWhere(
      (message) => message.id == from.id,
    );
    if (index < 0) {
      throw ArgumentError.value(from.id, 'from', 'Message is not in the chat');
    }
    final displayedVersion = !from.isUser ? from.displayedVersionNumber : null;
    final messages = <ChatMessage>[];
    for (var i = 0; i <= index; i++) {
      final copy = ChatMessage.fromJson(source.messages[i].toJson())
        ..jobId = null
        ..jobServerId = null
        ..jobSeq = 0
        ..streaming = false
        ..status = null;
      if (i == index && displayedVersion != null) {
        copy.activeVersion = displayedVersion == copy.versionCount
            ? 0
            : displayedVersion;
      }
      messages.add(copy);
    }

    final branch = ChatSession(
      id: newId(),
      title: L10n.tf('Ветка: {title}', {'title': source.title}),
      serverId: source.serverId,
      syncEnabled: source.syncEnabled,
      model: source.model,
      messages: messages,
      temperature: source.temperature,
      topP: source.topP,
      topK: source.topK,
      repeatPenalty: source.repeatPenalty,
      maxTokens: source.maxTokens,
      systemPrompt: source.systemPrompt,
      mode: source.mode,
      responseFormat: source.responseFormat,
      launch: source.launch,
      parentChatId: source.id,
      branchFromMessageId: from.id,
      branchFromVersion: displayedVersion,
    );
    data.chats.add(branch);
    activeChat = branch;
    if (!source.isLiteRt && source.serverId.isNotEmpty && !isDisconnected) {
      data.activeServerId = source.serverId;
    }
    _scheduleSave();
    notifyListeners();
    AppLog.instance.info(
      'Создана ветка',
      detail:
          'чат ${source.id}, сообщение ${from.id}, '
          'вариант ${displayedVersion ?? '-'}',
    );
    return branch;
  }

  void renameChat(ChatSession chat, String title) {
    chat.title = title.trim().isEmpty ? 'Новый чат' : title.trim();
    chat.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
  }

  void togglePinned(ChatSession chat) {
    chat.pinned = !chat.pinned;
    _placeAtGroupTop(chat);
    _scheduleSave();
    notifyListeners();
  }

  /// Pins or unpins several chats with a single save and notification.
  void setPinnedChats(Iterable<ChatSession> chats, bool pinned) {
    var changed = false;
    for (final chat in chats) {
      if (chat.pinned == pinned) continue;
      chat.pinned = pinned;
      _placeAtGroupTop(chat);
      changed = true;
    }
    if (!changed) return;
    _scheduleSave();
    notifyListeners();
  }

  void archiveChat(ChatSession chat) {
    if (chat.archived) return;
    chat.archived = true;
    chat.pinned = false;
    _placeAtGroupTop(chat);
    if (activeChat?.id == chat.id) {
      final available = activeChats;
      activeChat = available.isEmpty ? null : available.first;
      if (activeChat == null) newChat();
    }
    _scheduleSave();
    notifyListeners();
  }

  /// Archives or restores several chats at once.
  void archiveChats(Iterable<ChatSession> chats, {bool archived = true}) {
    final ids = <String>{};
    var changed = false;
    for (final chat in chats) {
      ids.add(chat.id);
      if (chat.archived == archived) continue;
      chat.archived = archived;
      if (archived) {
        chat.pinned = false;
      } else {
        chat.updatedAt = DateTime.now();
      }
      _placeAtGroupTop(chat);
      changed = true;
    }
    if (!changed) return;
    if (archived && ids.contains(activeChat?.id)) {
      final available = activeChats;
      activeChat = available.isEmpty ? null : available.first;
      if (activeChat == null) newChat();
    }
    _scheduleSave();
    notifyListeners();
  }

  void unarchiveChat(ChatSession chat) {
    if (!chat.archived) return;
    chat.archived = false;
    chat.updatedAt = DateTime.now();
    _placeAtGroupTop(chat);
    _scheduleSave();
    notifyListeners();
  }

  /// Drops stale empty drafts on startup so a phantom "Новый чат" does not
  /// survive every restart. Empty chats carry no messages, so nothing is lost.
  /// If all chats are empty, the most recent one is kept.
  List<String> _pruneEmptyChats() {
    final hasHistory = data.chats.any((chat) => chat.messages.isNotEmpty);
    final removed = <String>[];
    if (hasHistory) {
      for (final chat in data.chats) {
        if (chat.mode == null && chat.messages.isEmpty) removed.add(chat.id);
      }
    } else {
      final empties =
          data.chats
              .where((chat) => chat.mode == null && chat.messages.isEmpty)
              .toList()
            ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      for (var i = 1; i < empties.length; i++) {
        removed.add(empties[i].id);
      }
    }
    if (removed.isEmpty) return removed;
    final ids = removed.toSet();
    data.chats.removeWhere((chat) => ids.contains(chat.id));
    return removed;
  }

  void deleteChat(ChatSession chat) {
    final existed = data.chats.any((c) => c.id == chat.id);
    data.chats.removeWhere((c) => c.id == chat.id);
    _approvedModes.remove(chat.id);
    if (existed && chat.syncEnabled && chat.messages.isNotEmpty) {
      unawaited(
        sync.recordDeletedChats(
          [chat.id],
          modeIds: {if (chat.mode != null) chat.id},
          localIds: {if (chat.isLiteRt) chat.id},
        ),
      );
    }
    if (activeChat?.id == chat.id) {
      final available = activeChats;
      activeChat = available.isEmpty ? null : available.first;
      if (activeChat == null) newChat();
    }
    _scheduleSave();
    notifyListeners();
  }

  /// Deletes several chats and returns how many were removed.
  int deleteChats(Iterable<ChatSession> chats) {
    final ids = {for (final chat in chats) chat.id};
    if (ids.isEmpty) return 0;
    final existing = {for (final chat in data.chats) chat.id: chat};
    final before = data.chats.length;
    data.chats.removeWhere((chat) => ids.contains(chat.id));
    final removed = before - data.chats.length;
    if (removed == 0) return 0;
    for (final id in ids) {
      _approvedModes.remove(id);
    }
    final removedIds = ids
        .where(
          (id) =>
              existing[id]?.syncEnabled == true &&
              existing[id]!.messages.isNotEmpty,
        )
        .toList(growable: false);
    if (removedIds.isNotEmpty) {
      unawaited(
        sync.recordDeletedChats(
          removedIds,
          localIds: {
            for (final id in removedIds)
              if (existing[id]!.isLiteRt) id,
          },
          modeIds: {
            for (final id in removedIds)
              if (existing[id]?.mode != null) id,
          },
        ),
      );
    }
    if (ids.contains(activeChat?.id)) {
      final available = activeChats;
      activeChat = available.isEmpty ? null : available.first;
      if (activeChat == null) newChat();
    }
    _scheduleSave();
    notifyListeners();
    return removed;
  }

  void clearChat(ChatSession chat) {
    chat.messages.clear();
    chat.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
  }

  void setChatSync(ChatSession chat, bool enabled) {
    chat.syncEnabled = enabled;
    if (!enabled) {
      // Removing an opted-out chat later must not emit a relay deletion.
      sync.store.relay.synced.remove(RelayChatPayload.recordId(chat));
      if (sync.store.relay.enabled) unawaited(sync.store.saveRelay());
    }
    _scheduleSave();
    notifyListeners();
  }

  void changeLocalModel(ChatSession chat, LocalModel model) {
    if (!chat.isLiteRt || isGenerating(chat)) return;
    chat.serverId = '${ChatSession.localPrefix}${model.key}';
    chat.model = model.name;
    chat.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
  }

  void setChatModel(ChatSession chat, String model) {
    if (chat.isLiteRt) return;
    chat.model = model;
    _lastModel = model;
    _scheduleSave();
    notifyListeners();
  }

  void setChatServer(ChatSession chat, ServerConfig server) {
    if (chat.isLiteRt) return;
    chat.serverId = server.id;
    data.activeServerId = server.id;
    _scheduleSave();
    notifyListeners();
  }
}
