import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/rp/roleplay.dart';
import 'package:lm_chat/secret_store.dart';

void main() {
  group('parseRpCardResponse', () {
    test('parses plain JSON and a fenced JSON block', () {
      const raw =
          '{"name":"Лиора","description":"картограф","voice":"кратко",'
          '"greeting":"*кивает*","example":"Привет"}';
      final plain = parseRpCardResponse(raw);
      expect(plain.name, 'Лиора');
      expect(plain.description, 'картограф');
      expect(plain.voice, 'кратко');
      expect(plain.greeting, '*кивает*');
      expect(plain.example, 'Привет');

      final fenced = parseRpCardResponse(
        'Вот карточка:\n```json\n$raw\n```\nГотово.',
      );
      expect(fenced.toJson(), plain.toJson());
    });

    test('rejects broken JSON, unknown fields, bad types and limits', () {
      expect(
        () => parseRpCardResponse('не JSON'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseRpCardResponse('{"name":"A","unknown":"x"}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseRpCardResponse('{"name":42}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseRpCardResponse('{"name":"${'x' * 81}"}'),
        throwsA(isA<FormatException>()),
      );
    });

    test('edit keeps omitted fields from the fallback card', () {
      const current = RpCard(
        name: 'Старая',
        description: 'old',
        voice: 'calm',
        example: 'ex',
        greeting: 'hi',
      );
      final card = parseRpCardResponse(
        '{"name":"Новая","description":"new"}',
        fallback: current,
      );
      expect(card.name, 'Новая');
      expect(card.description, 'new');
      expect(card.voice, 'calm');
      expect(card.example, 'ex');
      expect(card.greeting, 'hi');
    });
  });

  test(
    'assistant uses the active chat model and does not touch chat history',
    () async {
      final requests = <Map<String, dynamic>>[];
      var reply = jsonEncode({
        'name': 'Лиора',
        'description': 'эльфийка-картограф',
        'voice': 'кратко',
        'greeting': '*кивает*',
        'example': 'Привет',
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        if (request.uri.path.endsWith('/chat/completions')) {
          requests.add(
            jsonDecode(await utf8.decodeStream(request))
                as Map<String, dynamic>,
          );
          request.response.headers.contentType = ContentType(
            'text',
            'event-stream',
            charset: 'utf-8',
          );
          request.response.write(
            'data: ${jsonEncode({
              'choices': [
                {
                  'delta': {'content': '```json\n$reply\n```'},
                },
              ],
            })}\n\n',
          );
          request.response.write('data: [DONE]\n\n');
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      state.data.backgroundGeneration = false;
      state.data.servers.add(
        ServerConfig(
          id: 'pc',
          name: 'PC',
          protocol: ServerProtocol.openAiChat,
          baseUrl: 'http://127.0.0.1:${server.port}',
          chatViaBridge: false,
        ),
      );
      state.data.activeServerId = 'pc';
      final chat = state.newChat()
        ..model = 'demo'
        ..launch = const LaunchSettings(loadOnDemand: false);

      expect(state.rpAssistantTarget?.label, 'PC · demo');
      final card = await state.generateRpCard(
        description: 'эльфийка-картограф, говорит кратко',
      );
      expect(card.name, 'Лиора');
      expect(card.description, 'эльфийка-картограф');
      expect(card.voice, 'кратко');
      expect(requests, hasLength(1));
      final body = requests.single;
      expect(body['model'], 'demo');
      expect(body['tools'], isNull);
      final messages = body['messages'] as List;
      expect(messages.first['role'], 'system');
      expect(messages.first['content'], contains('Ты помощник'));
      expect(messages.last['role'], 'user');
      expect(messages.last['content'], contains('эльфийка-картограф'));
      expect(chat.messages, isEmpty);
      expect(state.data.chats, hasLength(1));
      expect(state.rpAssistantBusy, isFalse);

      reply = jsonEncode({'name': 'Новая'});
      final edited = await state.generateRpCard(
        description: 'сделай имя другим',
        current: const RpCard(name: 'Лиора', description: 'old', voice: 'calm'),
      );
      expect(edited.name, 'Новая');
      expect(edited.description, 'old');
      expect(edited.voice, 'calm');
      expect(
        (requests.last['messages'] as List).last['content'] as String,
        contains('Текущая карточка'),
      );

      reply = jsonEncode({
        'name': 'Игрок',
        'description': 'описание',
        'voice': 'спокойно',
        'greeting': '',
        'example': '',
      });
      await state.generateRpCard(
        description: 'персона для игрока',
        persona: true,
      );
      expect(
        (requests.last['messages'] as List).first['content'] as String,
        contains('персоны игрока'),
      );
    },
  );

  test('assistant reports invalid JSON and missing model', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
        charset: 'utf-8',
      );
      request.response.write(
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': 'not json'},
            },
          ],
        })}\n\n',
      );
      request.response.write('data: [DONE]\n\n');
      await request.response.close();
    });
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.data.backgroundGeneration = false;
    expect(state.rpAssistantTarget, isNull);
    await expectLater(
      state.generateRpCard(description: 'кто-то'),
      throwsA(isA<RpAssistantException>()),
    );
    state.data.servers.add(
      ServerConfig(
        id: 'pc',
        name: 'PC',
        protocol: ServerProtocol.openAiChat,
        baseUrl: 'http://127.0.0.1:${server.port}',
        chatViaBridge: false,
      ),
    );
    state.data.activeServerId = 'pc';
    final chat = state.newChat()
      ..model = 'demo'
      ..launch = const LaunchSettings(loadOnDemand: false);
    expect(chat.model, 'demo');
    await expectLater(
      state.generateRpCard(description: 'кто-то'),
      throwsA(
        isA<RpAssistantException>().having(
          (error) => error.message,
          'message',
          contains('JSON'),
        ),
      ),
    );
    await expectLater(
      state.generateRpCard(description: '   '),
      throwsA(isA<RpAssistantException>()),
    );
  });

  test('active server default model is used when the active chat has none', () {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.data.servers.add(
      ServerConfig(
        id: 'pc',
        name: 'PC',
        protocol: ServerProtocol.openAiChat,
        baseUrl: 'http://127.0.0.1:1',
        defaultModel: 'server-default',
        chatViaBridge: false,
      ),
    );
    state.data.activeServerId = 'pc';
    state.newChat();
    expect(state.rpAssistantTarget?.label, 'PC · server-default');
  });
}
