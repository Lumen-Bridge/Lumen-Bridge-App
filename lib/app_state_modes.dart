part of 'app_state.dart';

extension AppStateModes on AppState {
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
    if (chat.mode == null) return true;
    if (modeBusy(chat) || rejectUnavailableGeneration(chat)) return false;
    final index = chat.messages.indexOf(message);
    if (index < 0) return false;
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
