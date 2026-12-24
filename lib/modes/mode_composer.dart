import '../inference/context_builder.dart';
import '../models.dart';
import 'chat_mode.dart';

typedef History = List<Map<String, dynamic>>;

/// Prepared before mutating the chat. Retries reuse these same instructions.
class ModeRequest {
  const ModeRequest(this.history, this.continuationFallback);
  final History history;
  final History? continuationFallback;
}

abstract final class ModeComposer {
  static ModeRequest prepare({
    required ChatSession chat,
    required ChatMode mode,
    required ChatMessage target,
    ChatMessage? pending,
    bool continuation = false,
    bool preview = false,
    int? limit,
  }) {
    final settings = chat.mode!.settings;
    final instructions = mode.instructions(settings).trim();
    final examples = mode.examples(settings).trim();
    final system = [
      chat.systemPrompt.trim(),
      instructions,
    ].where((s) => s.isNotEmpty).join('\n\n');
    final capacity = limit ?? (chat.isLiteRt ? 4096 : null);
    final reserve = chat.maxTokens > 0 ? chat.maxTokens : 256;

    History? build(bool asInstruction) {
      final rows = continuation
          ? ContextBuilder.continuation(
              chat,
              target,
              asInstruction: asInstruction,
            )
          : ContextBuilder.history(chat, target, pending: pending);
      rows.removeWhere((row) => row['role'] == 'system');
      final lastUser = preview
          ? rows.length
          : rows.lastIndexWhere((row) => row['role'] == 'user');
      if (lastUser < 0) throw const FormatException('Missing user turn');
      // In an instruction continuation the final user turn is synthetic.
      final protect = asInstruction && lastUser > 0 ? lastUser - 1 : lastUser;
      var start = 0;
      var prompt = examples.isEmpty ? system : '$system\n\n$examples'.trim();
      if (capacity != null) {
        final costs = rows.map(_tokens).toList();
        var available =
            capacity - reserve - 8 - costs.fold<int>(0, (a, b) => a + b);
        if (estimateTokens(prompt) > available) prompt = system;
        final requiredTokens = estimateTokens(prompt);
        while (requiredTokens > available &&
            start + 1 < protect &&
            rows[start]['role'] == 'user' &&
            rows[start + 1]['role'] == 'assistant') {
          available += costs[start] + costs[start + 1];
          start += 2;
        }
        if (requiredTokens > available) return null;
      }
      return [
        if (prompt.isNotEmpty) {'role': 'system', 'content': prompt},
        ...rows.skip(start),
      ];
    }

    final primary = build(continuation && chat.isLiteRt);
    if (primary == null) throw const ModeContextOverflow();
    return ModeRequest(
      primary,
      continuation && !chat.isLiteRt ? build(true) : null,
    );
  }

  static int _tokens(Map<String, dynamic> row) {
    final content = row['content'];
    if (content is List) {
      return 4 +
          content.fold<int>(
            0,
            (n, part) =>
                n +
                (part['type'] == 'text'
                    ? estimateTokens(part['text'] as String)
                    : 256),
          );
    }
    return 4 + estimateTokens(content as String);
  }
}

class ModeContextOverflow implements Exception {
  const ModeContextOverflow();
}
