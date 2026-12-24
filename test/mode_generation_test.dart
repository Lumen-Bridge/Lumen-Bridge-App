import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/model_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/chat_mode.dart';
import 'package:lm_chat/modes/mode_composer.dart';
import 'package:lm_chat/modes/mode_registry.dart';

class _Trial extends ChatMode {
  @override
  String get id => 'test.example';
  @override
  int get apiVersion => 1;
  @override
  int get schemaVersion => 1;
  @override
  String get version => '1';
  @override
  String instructions(Map<String, Object?> settings) => 'persona';
  @override
  String examples(Map<String, Object?> settings) => 'example' * 100;
}

void main() {
  test(
    'budget drops examples then whole old turns without changing storage',
    () {
      final trial = _Trial();
      final chat = ChatSession(
        id: '1',
        serverId: 'pc',
        systemPrompt: 'base',
        maxTokens: 10,
        mode: ModeRegistry([trial]).bind(trial.id),
        messages: [
          ChatMessage(id: 'a', role: 'user', content: 'old' * 100),
          ChatMessage(id: 'b', role: 'assistant', content: 'prior'),
          ChatMessage(id: 'c', role: 'user', content: 'new'),
        ],
      );
      final before = chat.toJson();
      ModeRequest prepare(int limit) => ModeComposer.prepare(
        chat: chat,
        mode: trial,
        target: ChatMessage(id: 'd', role: 'assistant'),
        limit: limit,
      );
      expect(prepare(150).history, hasLength(4));
      expect(prepare(48).history, [
        {'role': 'system', 'content': 'base\n\npersona'},
        {'role': 'user', 'content': 'new'},
      ]);
      expect(() => prepare(10), throwsA(isA<ModeContextOverflow>()));
      expect(chat.toJson(), before);
    },
  );
  test('remote mode needs review and uses one instruction per send, regeneration and continuation', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final calls = <List>[];
    server.listen((request) async {
      if (request.uri.path == '/v1/chat/completions') {
        calls.add(
          jsonDecode(await utf8.decodeStream(request))['messages'] as List,
        );
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(
          'data: {"choices":[{"delta":{"content":"yes"}}]}\n\ndata: [DONE]\n\n',
        );
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    final state = AppState();
    addTearDown(state.dispose);
    state.data.backgroundGeneration = false;
    state.data.servers.add(
      ServerConfig(
        id: 'pc',
        name: 'PC',
        baseUrl: 'http://127.0.0.1:${server.port}',
      ),
    );
    state.data.activeServerId = 'pc';
    final chat = state.newChat()
      ..model = 'demo'
      ..systemPrompt = 'base'
      ..launch = const LaunchSettings(loadOnDemand: false);
    chat.updateMode(
      state.modes.bind('builtin.interviewer', settings: {'topic': 'Dart'})!,
    );
    await state.send('go');
    expect(chat.messages, isEmpty);
    state.approveMode(chat);
    await state.send('go');
    await state.regenerate();
    await state.continueGeneration();
    expect(calls, hasLength(3));
    for (final rows in calls) {
      expect(rows.where((r) => r['role'] == 'system'), hasLength(1));
      expect(rows.first['content'], startsWith('base\n\n'));
      expect('Dart'.allMatches(rows.first['content'] as String), hasLength(1));
    }
    expect(chat.systemPrompt, 'base');
    expect(chat.messages, hasLength(2));
    expect(chat.messages.last.content, 'yesyes');
    chat.model = 'changed';
    expect(state.modeApproved(chat), isFalse);
  });
  test(
    'invalid settings and overflow never archive an existing answer',
    () async {
      final state = AppState();
      addTearDown(state.dispose);
      final chat = state.newChat(local: LocalModel('a' * 64, 'demo'));
      chat.messages.addAll([
        ChatMessage(id: 'u', role: 'user', content: 'hi'),
        ChatMessage(id: 'a', role: 'assistant', content: 'answer'),
      ]);
      for (final topic in ['', 'dart']) {
        chat.launch = const LaunchSettings(contextLength: 32);
        chat.updateMode(
          state.modes.bind('builtin.interviewer', settings: {'topic': topic})!,
        );
        state.approveMode(chat);
        final before = chat.toJson();
        await state.regenerate();
        await state.continueGeneration();
        await state.send('next');
        expect(chat.toJson(), before);
      }
    },
  );
}
