part of 'app_state.dart';

extension AppStateModes on AppState {
  JsonMode? installedPackage(String id) =>
      data.packages.reversed.where((p) => p.id == id).firstOrNull;

  bool installPackage(JsonMode mode, {required JsonMode? previous}) {
    if (!identical(installedPackage(mode.id), previous) ||
        _baseModes.modes.any((m) => m.id == mode.id) ||
        (previous != null && !mode.newerThan(previous))) {
      return false;
    }
    data.packages = List.unmodifiable([...data.packages, mode]);
    _scheduleSave();
    notifyListeners();
    return true;
  }

  bool removePackage(JsonMode mode) {
    if (installedPackage(mode.id) != mode ||
        data.chats.any((c) => c.mode?.id == mode.id && modeBusy(c))) {
      return false;
    }
    data.packages = List.unmodifiable(
      data.packages.where((p) => p.id != mode.id),
    );
    for (final chat in data.chats.where((c) => c.mode?.id == mode.id)) {
      _approvedModes.remove(chat.id);
    }
    _scheduleSave();
    notifyListeners();
    return true;
  }

  Future<File?> exportPackage(JsonMode mode) => _shareJson(
    mode.id,
    mode.title,
    jsonDecode(mode.source),
    modePackage: true,
  );

  String saveRpCard(RpCard card, {String? id}) {
    if (RpCard.parse(card.toJson()) == null) {
      throw ArgumentError('Invalid character');
    }
    final key = id ?? newId();
    data.rpCards[key] = card;
    _scheduleSave();
    notifyListeners();
    return key;
  }

  void deleteRpCard(String id) {
    data.rpCards.remove(id);
    _scheduleSave();
    notifyListeners();
  }

  String modeTitle(ChatSession chat) {
    final game = Roleplay.read(chat.mode);
    if (game != null) {
      final persona = game.personaCard?.name.trim() ?? '';
      return persona.isEmpty
          ? 'RP · ${game.roleCard.name}'
          : 'RP · ${game.roleCard.name} / $persona';
    }
    return chat.mode == null
        ? L10n.t('Обычный чат')
        : L10n.t(modes.resolve(chat.mode)?.title ?? 'Неизвестный режим');
  }

  void setModesEnabled(bool enabled, {String? id}) {
    if (data.chats.any(
      (chat) =>
          chat.mode != null &&
          (id == null || chat.mode!.id == id) &&
          (isGenerating(chat) || chat.messages.any((m) => m.streaming)),
    )) {
      return;
    }
    if (id == null) {
      data.chatModesEnabled = enabled;
    } else {
      final disabled = {...data.disabledModes};
      if (enabled) {
        disabled.remove(id);
      } else {
        disabled.add(id);
      }
      data.disabledModes = disabled;
    }
    _scheduleSave();
    notifyListeners();
  }

  bool requiresModeCopy(ChatSession chat, ModeBinding? next) {
    bool sameRpCards() {
      if (chat.mode?.id != Roleplay.key || next?.id != Roleplay.key) {
        return false;
      }
      final previous = Roleplay.read(chat.mode);
      final candidate = Roleplay.read(next);
      if (previous == null || candidate == null) return false;
      return jsonEncode(previous.roleCard.toJson()) ==
              jsonEncode(candidate.roleCard.toJson()) &&
          jsonEncode(previous.personaCard?.toJson()) ==
              jsonEncode(candidate.personaCard?.toJson());
    }

    return (chat.mode?.id != next?.id ||
            chat.mode?.settings['package'] != next?.settings['package'] ||
            (next?.id == Roleplay.key &&
                chat.mode?.id == Roleplay.key &&
                !sameRpCards())) &&
        (chat.messages.isNotEmpty || chat.mode != null);
  }

  /// Passing a selection (including an empty selection) confirms a copy.
  ChatSession? applyMode(
    ChatSession source,
    ModeBinding? next, {
    Set<String>? selection,
  }) {
    if (!data.chats.contains(source) ||
        source != activeChat ||
        modeBusy(source)) {
      return null;
    }
    if (next != null) {
      final implementation = modes.resolve(next);
      if (implementation == null || !modeEnabled(next.id)) return null;
      try {
        implementation.instructions(next.settings);
      } catch (_) {
        return null;
      }
    }
    var target = source;
    if (requiresModeCopy(source, next)) {
      if (selection == null) return null;
      final json = source.toJson()
        ..remove('mode')
        ..remove('modeAncestors')
        ..remove('branchFromMessageId')
        ..remove('branchFromVersion')
        ..['id'] = newId()
        ..['parentChatId'] = source.id
        ..['createdAt'] = DateTime.now().toIso8601String()
        ..['title'] = L10n.tf('Копия · {title}', {'title': source.title})
        ..['syncEnabled'] = false
        ..['archived'] = false
        ..['pinned'] = false;
      json['messages'] = (json['messages'] as List)
          .where((m) => selection.contains(m['id']))
          .toList();
      target = ChatSession.fromJson(json);
      _placeAtGroupTop(target);
      data.chats.add(target);
      activeChat = target;
    }
    if (next != null) {
      target.updateMode(next);
      _approvedModes[target.id] = _approvalKey(target);
    }
    target.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
    return target;
  }

  /// Commits an explicit mode schema migration in place, without creating a
  /// copy. The old snapshot is kept in [ChatSession.modeAncestors] and the
  /// migrated settings get the usual per-device approval.
  ChatSession? migrateMode(ChatSession source, ModeBinding next) {
    if (!data.chats.contains(source) ||
        source != activeChat ||
        modeBusy(source)) {
      return null;
    }
    final implementation = modes.resolve(next);
    if (implementation == null || !modeEnabled(next.id)) return null;
    try {
      implementation.instructions(next.settings);
    } catch (_) {
      return null;
    }
    source.updateMode(next);
    _approvedModes[source.id] = _approvalKey(source);
    source.updatedAt = DateTime.now();
    _scheduleSave();
    notifyListeners();
    return source;
  }

  bool modeEnabled(String id) =>
      data.chatModesEnabled && !data.disabledModes.contains(id);

  bool modeBusy(ChatSession chat) =>
      isGenerating(chat) ||
      chat.messages.any((m) => m.streaming || m.hasPendingJob);

  // Consent belongs to this device/session and destination, never the
  // imported or synchronized chat.
  (String, String, String, String) _approvalKey(ChatSession chat) {
    final server = remoteForChat(chat);
    return (
      chat.mode!.fingerprint,
      chat.serverId,
      chat.model,
      jsonEncode([
        server?.id,
        server?.baseUrl,
        server?.normalizedRelay,
        server?.normalizedBridge,
        server?.mcpIntegrationId,
      ]),
    );
  }

  bool modeApproved(ChatSession chat) =>
      chat.mode == null ||
      (modeEnabled(chat.mode!.id) &&
          modes.resolve(chat.mode) != null &&
          _approvedModes[chat.id] == _approvalKey(chat));

  bool approveMode(ChatSession chat) {
    final binding = chat.mode;
    if (binding == null ||
        !modeEnabled(binding.id) ||
        modes.resolve(binding) == null) {
      return false;
    }
    _approvedModes[chat.id] = _approvalKey(chat);
    notifyListeners();
    return true;
  }

  bool canRegenerateEdit(ChatSession chat, ChatMessage message, String text) {
    if (modeBusy(chat) || rejectUnavailableGeneration(chat)) return false;
    final index = chat.messages.indexOf(message);
    if (index < 0 || !message.isUser || text.trim().isEmpty) return false;
    // Editing with regeneration truncates subsequent turns. Reject known
    // invalid destinations before committing this destructive edit.
    final server = remoteForChat(chat);
    final capabilities = capabilitiesFor(chat);
    final error = (!chat.isLiteRt && (isDisconnected || server == null))
        ? L10n.t('Сначала добавьте сервер в настройках')
        : chat.model.isEmpty
        ? L10n.t('Выберите модель')
        : server?.generationSecurityError ??
              chat.responseFormat.validationError ??
              server?.responseFormatError(chat.responseFormat) ??
              ((!capabilities.structuredOutput &&
                          !chat.responseFormat.isText) ||
                      (!capabilities.images &&
                          chat.messages
                              .take(index + 1)
                              .any((m) => m.attachments.isNotEmpty))
                  ? L10n.t('Источник не поддерживает формат чата')
                  : null);
    if (error != null) {
      statusMessage = L10n.t(error);
      notifyListeners();
      return false;
    }
    if (chat.mode == null) return true;
    final preview = ChatSession.fromJson(chat.toJson());
    preview.messages.length = index + 1;
    preview.messages.last.content = text.trim();
    return _prepareMode(preview, ChatMessage(id: newId(), role: 'assistant')) !=
        null;
  }

  ModeRequest? _prepareMode(
    ChatSession chat,
    ChatMessage target, {
    ChatMessage? pending,
    bool continuation = false,
  }) {
    if (chat.mode == null) return null;
    final capabilities = capabilitiesFor(chat);
    if ((!capabilities.structuredOutput && !chat.responseFormat.isText) ||
        (!capabilities.images &&
            chat.messages.any((m) => m.attachments.isNotEmpty)) ||
        chat.responseFormat.validationError != null ||
        remoteForChat(chat)?.responseFormatError(chat.responseFormat) != null) {
      statusMessage = L10n.t('Источник не поддерживает формат чата');
    } else {
      try {
        return ModeComposer.prepare(
          chat: chat,
          target: target,
          pending: pending,
          continuation: continuation,
          mode: modes.resolve(chat.mode)!,
          limit: chat.isLiteRt
              ? chat.launch.contextLength
              : contextUsage(chat)?.limit,
        );
      } on ModeContextOverflow {
        statusMessage = L10n.t(
          'Контекста недостаточно. Сократите запрос или инструкции режима.',
        );
      } catch (_) {
        statusMessage = L10n.t('Проверьте настройки режима');
      }
    }
    notifyListeners();
    return null;
  }
}
