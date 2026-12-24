import '../models.dart';

abstract final class ContextBuilder {
  /// Builds the context from the answers that are currently selected, so a
  /// regenerated chat sends the variant the user sees.
  static List<Map<String, dynamic>> history(
    ChatSession chat,
    ChatMessage placeholder, {
    ChatMessage? pending,
  }) {
    final history = <Map<String, dynamic>>[];
    if (chat.systemPrompt.trim().isNotEmpty) {
      history.add({'role': 'system', 'content': chat.systemPrompt.trim()});
    }
    for (final message
        in pending == null ? chat.messages : [...chat.messages, pending]) {
      if (message.id == placeholder.id) continue;
      final content = message.displayContent.trim();
      if (message.isUser && message.attachments.isNotEmpty) {
        final parts = <Map<String, dynamic>>[
          if (content.isNotEmpty) {'type': 'text', 'text': content},
          for (final attachment in message.attachments)
            {
              'type': 'image_url',
              'image_url': {'url': attachment.dataUrl},
            },
        ];
        if (parts.isNotEmpty) {
          history.add({'role': message.role, 'content': parts});
        }
        continue;
      }
      if (content.isEmpty) continue;
      history.add({'role': message.role, 'content': content});
    }
    return history;
  }

  /// Conversation up to the answer being continued, with that answer as the
  /// final `assistant` message. Chat-completions servers treat a trailing
  /// assistant message as a prefill and continue from it.
  static List<Map<String, dynamic>> continuation(
    ChatSession chat,
    ChatMessage target, {
    bool asInstruction = false,
  }) {
    final history = ContextBuilder.history(chat, target);
    final content = target.displayContent.trim();
    if (content.isEmpty) return history;
    if (asInstruction) {
      history.add({
        'role': 'user',
        'content':
            'Продолжи свой предыдущий ответ с того места, где он остановился. '
            'Не повторяй уже написанное.\n\n'
            'Уже написанное:\n$content\n\nПродолжение:',
      });
    } else {
      history.add({'role': 'assistant', 'content': content});
    }
    return history;
  }
}
