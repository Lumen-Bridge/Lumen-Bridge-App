part of 'app_state.dart';

/// Resolved source for the RP card assistant: the active chat first, then the
/// active server. [chat] is only a template and is never persisted.
class RpAssistantTarget {
  const RpAssistantTarget({
    required this.label,
    required this.server,
    required this.chat,
  });
  final String label;
  final ServerConfig? server;
  final ChatSession chat;
  bool get isLocal => server == null;
}

class RpAssistantException implements Exception {
  const RpAssistantException(this.message);
  final String message;
  @override
  String toString() => message;
}

extension AppStateRpAssistant on AppState {
  bool get rpAssistantBusy => _rpAssistantChatId != null;

  /// Model that the card editor assistant will use. Prefers the active chat
  /// (including a loaded LiteRT-LM model), otherwise the active server.
  RpAssistantTarget? get rpAssistantTarget {
    final current = activeChat;
    if (current != null) {
      if (current.isLiteRt) {
        if (data.liteRtMode != LiteRtMode.disabled &&
            LocalModel.validKey.hasMatch(current.source.id)) {
          final model = current.model.trim().isEmpty
              ? 'LiteRT-LM'
              : current.model.trim();
          return RpAssistantTarget(
            label: '$liteRtLabel · $model',
            server: null,
            chat: ChatSession(
              id: 'rp-assistant-template',
              serverId: current.serverId,
              model: model,
              launch: current.launch,
            ),
          );
        }
      } else if (current.model.trim().isNotEmpty) {
        final server = current.serverId.trim().isEmpty
            ? activeServer
            : serverById(current.serverId);
        if (server != null && !server.relayAccessLost) {
          return RpAssistantTarget(
            label: '${server.name} · ${current.model.trim()}',
            server: server,
            chat: ChatSession(
              id: 'rp-assistant-template',
              serverId: server.id,
              model: current.model.trim(),
              launch: current.launch,
            ),
          );
        }
      }
    }
    final server = activeServer;
    if (server != null) {
      final model = server.defaultModel.trim().isNotEmpty
          ? server.defaultModel.trim()
          : (_lastModel ?? '').trim();
      if (model.isNotEmpty) {
        return RpAssistantTarget(
          label: '${server.name} · $model',
          server: server,
          chat: ChatSession(
            id: 'rp-assistant-template',
            serverId: server.id,
            model: model,
          ),
        );
      }
    }
    return null;
  }

  void cancelRpAssistant() {
    final id = _rpAssistantChatId;
    if (id != null) _generation.stop(id);
  }

  /// Generates or edits one card through the existing inference pipeline,
  /// using a temporary non-persisted chat. The result is validated but never
  /// saved into the library here: the editor shows it for review first.
  Future<RpCard> generateRpCard({
    required String description,
    RpCard? current,
    bool persona = false,
  }) async {
    final prompt = description.trim();
    if (prompt.isEmpty) {
      throw const RpAssistantException('Введите описание или инструкцию.');
    }
    if (_rpAssistantChatId != null) {
      throw const RpAssistantException('Помощник уже выполняет запрос.');
    }
    final target = rpAssistantTarget;
    if (target == null) {
      throw const RpAssistantException(
        'Нет доступной модели. Откройте чат с выбранной моделью или подключите сервер.',
      );
    }
    final request = RpAssistantRequest.build(
      description: prompt,
      current: current,
      persona: persona,
    );
    final id = 'rp-assistant-${newId()}';
    final template = target.chat;
    final temporary = ChatSession(
      id: id,
      serverId: template.serverId,
      model: template.model,
      systemPrompt: request.systemPrompt,
      messages: [
        ChatMessage(id: '$id-user', role: 'user', content: request.userPrompt),
      ],
      responseFormat: const ResponseFormat(),
      launch: template.launch,
    );
    final placeholder = ChatMessage(
      id: '$id-answer',
      role: 'assistant',
      model: template.model,
    )..streaming = true;

    ServerConfig? server;
    if (!temporary.isLiteRt) {
      final source = target.server;
      if (source == null) {
        throw const RpAssistantException('Сервер не найден.');
      }
      if (source.relayAccountId.isNotEmpty) {
        await ensureRelayToken(source);
      }
      await resolveTransport(source);
      await _detectProtocolIfNeeded(source);
      final security = source.generationSecurityError;
      if (security != null) throw RpAssistantException(security);
      server = source.clone()
        ..mcpEnabled = false
        ..relayActive = source.relayActive;
    } else {
      if (data.liteRtMode == LiteRtMode.disabled) {
        throw const RpAssistantException('Локальная генерация отключена');
      }
      if (!LocalModel.validKey.hasMatch(temporary.source.id)) {
        throw const RpAssistantException(
          'Импортируйте модель на это устройство',
        );
      }
    }

    _rpAssistantChatId = id;
    notifyListeners();
    try {
      final ok = await _generate(
        chat: temporary,
        server: server,
        placeholder: placeholder,
        prepared: null,
        manageApprovals: false,
      );
      if (!ok) {
        throw const RpAssistantException('Генерация остановлена.');
      }
      if (placeholder.error != null) {
        throw RpAssistantException(placeholder.error!);
      }
      try {
        return parseRpCardResponse(placeholder.content, fallback: current);
      } on FormatException catch (error) {
        throw RpAssistantException(error.message);
      }
    } catch (error) {
      if (error is RpAssistantException) rethrow;
      throw RpAssistantException(friendlyNetworkError(error));
    } finally {
      _rpAssistantChatId = null;
      notifyListeners();
    }
  }
}
