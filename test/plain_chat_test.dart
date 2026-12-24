import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/inference/context_builder.dart';
import 'package:lm_chat/inference/contracts.dart';
import 'package:lm_chat/models.dart';

void main() {
  test('ordinary chat retains the pre-mode storage format', () {
    const saved = <String, dynamic>{
      'id': 'chat',
      'title': 'Plain',
      'serverId': 'pc',
      'source': {'version': 1, 'kind': 'remote', 'id': 'pc'},
      'model': 'model',
      'messages': [],
      'temperature': 0.7,
      'topP': 0.95,
      'maxTokens': -1,
      'systemPrompt': ' Help ',
      'launch': {
        'loadOnDemand': true,
        'physicalBatchSize': 512,
        'maxConcurrentPredictions': 4,
      },
      'createdAt': '2026-01-01T00:00:00.000Z',
      'updatedAt': '2026-01-01T00:00:00.000Z',
    };
    expect(ChatSession.fromJson(saved).toJson(), saved);
  });

  for (final local in [true, false]) {
    test('ordinary requests preserve context (local: $local)', () {
      final answer = ChatMessage(id: 'a', role: 'assistant', content: 'Start');
      final chat = ChatSession(
        id: 'chat',
        serverId: local ? 'litert-lm:weights' : 'pc',
        model: 'model',
        systemPrompt: ' Help ',
        messages: [
          ChatMessage(id: 'u', role: 'user', content: ' Hello '),
          answer,
        ],
      );
      final server = local
          ? null
          : ServerConfig(id: 'pc', name: 'PC', baseUrl: 'http://localhost');
      final before = chat.toJson();
      for (final op in [
        GenerationOperation.send,
        GenerationOperation.regenerate,
        GenerationOperation.continuation,
      ]) {
        final continuing = op == GenerationOperation.continuation;
        final request = GenerationRequest(
          chat: chat,
          source: SourceResolver.resolve(chat, server),
          operation: op,
          history: continuing
              ? ContextBuilder.continuation(chat, answer)
              : ContextBuilder.history(chat, answer),
        );
        expect(
          request.source,
          local
              ? (kind: SourceKind.liteRt, id: 'weights')
              : (kind: SourceKind.remote, id: 'pc'),
        );
        expect(request.history, [
          {'role': 'system', 'content': 'Help'},
          {'role': 'user', 'content': 'Hello'},
          if (continuing) {'role': 'assistant', 'content': 'Start'},
        ]);
      }
      expect(chat.toJson(), before);
    });
  }
}
