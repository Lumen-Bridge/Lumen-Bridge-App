import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';

/// Emits a tool call and closes the stream without its result, the way the
/// native MCP endpoint behaves when LM Studio never answers (for example, a
/// destructive tool that waits for a confirmation nobody can give).
class _PendingToolClient extends LmClient {
  @override
  Stream<ChatChunk> streamChatWithMcp({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required String integrationId,
    required double temperature,
    required double topP,
    int topK = 0,
    double repeatPenalty = 1.0,
    required int maxTokens,
    int? contextLength,
  }) async* {
    yield const ChatChunk(
      '',
      '',
      toolCall: ToolCallEvent(kind: ToolCallEventKind.start, name: ''),
    );
    yield const ChatChunk(
      '',
      '',
      toolCall: ToolCallEvent(kind: ToolCallEventKind.name, name: 'fs_delete'),
    );
    yield const ChatChunk(
      '',
      '',
      toolCall: ToolCallEvent(
        kind: ToolCallEventKind.arguments,
        name: 'fs_delete',
        arguments: '{"path":"mcp-test.txt"}',
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a tool left running when the stream ends is marked failed', () async {
    final state = AppState(generationClientFactory: _PendingToolClient.new);
    addTearDown(state.dispose);

    final dir = await Directory.systemTemp.createTemp('lm_chat_tool_');
    addTearDown(() => dir.delete(recursive: true));
    state.dataFileOverride = () async =>
        File('${dir.path}${Platform.pathSeparator}lm_chat_data.json');

    final config = ServerConfig(
      id: 'server',
      name: 'PC',
      baseUrl: 'http://127.0.0.1:1234',
      mcpEnabled: true,
    );
    final user = ChatMessage(id: 'u1', role: 'user', content: 'удали файл');
    final chat = ChatSession(
      id: 'chat',
      serverId: config.id,
      model: 'model',
      launch: const LaunchSettings(loadOnDemand: false),
      messages: [user],
    );
    state.data.servers.add(config);
    state.data.activeServerId = config.id;
    state.data.chats.add(chat);
    state.activeChat = chat;

    await state.generateAnswerFrom(chat, user);

    final answer = chat.messages.last;
    expect(answer.toolCalls, hasLength(1));
    final call = answer.toolCalls.single;
    expect(call.name, 'fs_delete');
    expect(call.isRunning, isFalse);
    expect(call.status, ToolCallStatus.failure);
    expect(call.error, 'Инструмент не ответил');
    expect(call.finishedAt, isNotNull);
    expect(answer.streaming, isFalse);
  });
}
