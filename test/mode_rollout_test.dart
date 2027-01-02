import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/export_options.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/rp/roleplay.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/sync/models.dart';

const scene = RpScene(
  roleCard: RpCard(name: 'Navigator'),
  scene: 'Harbour',
  facts: ['private clue'],
);

void main() {
  test(
    'legacy deletion skips RP, mode-aware deletion revokes consent',
    () async {
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      final chat = state.newChat();
      state.applyMode(
        chat,
        state.modes.bind(Roleplay.key, settings: scene.toJson()),
      );
      chat.messages.add(ChatMessage(id: 'a', role: 'user', content: 'go'));
      final saved = jsonEncode(state.exportPayload(chat: chat));
      for (final supportsModes in [false, true]) {
        final deletion = SyncBundle(
          deviceId: 'peer',
          deviceName: 'peer',
          exportedAt: DateTime.now(),
          servers: [],
          chats: [],
          supportsModes: supportsModes,
          tombstones: [
            SyncTombstone(
              chatId: chat.id,
              deletedAt: chat.updatedAt.add(const Duration(seconds: 1)),
              mode: supportsModes,
            ),
          ],
        );
        final result = await state.sync.applyBundle(
          SyncBundle.decode(deletion.encode()),
        );
        expect(result.chatsDeleted, supportsModes ? 1 : 0);
        expect(state.modeApproved(chat), !supportsModes);
      }
      expect(state.importHistoryJson(saved).ok, isTrue);
      expect(
        state.modeApproved(
          state.data.chats.singleWhere((c) => c.id == chat.id),
        ),
        isFalse,
      );
    },
  );

  for (final protocol in [ServerProtocol.lmStudio, ServerProtocol.openAiChat]) {
    test(
      'parallel RP and ordinary $protocol streams stay isolated through rollback',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final calls = <Map<String, dynamic>>[];
        final both = Completer<void>();
        server.listen((request) async {
          if (request.uri.path.endsWith('/chat/completions')) {
            final body = jsonDecode(
              await utf8.decodeStream(request),
            ) as Map<String, dynamic>;
            calls.add(body);
            if (calls.length == 2) both.complete();
            await both.future.timeout(const Duration(seconds: 10));
            request.response.headers.contentType = ContentType(
              'text',
              'event-stream',
              charset: 'utf-8',
            );
            final echo = body['messages'].last['content'];
            request.response.write(
              'data: {"choices":[{"delta":{"content":"$echo"}}]}\n\ndata: [DONE]\n\n',
            );
          } else {
            request.response.statusCode = 404;
          }
          await request.response.close();
        });
        final state = AppState(secretStore: MemorySecretStore());
        addTearDown(state.dispose);
        state.data.backgroundGeneration = false;
        final port = server.port;
        state.data.servers.add(
          ServerConfig(
            id: 'pc',
            name: 'test',
            protocol: protocol,
            baseUrl: 'http://127.0.0.1:$port',
            chatViaBridge: false,
          ),
        );
        state.data.activeServerId = 'pc';
        ChatSession create() => state.newChat()
          ..model = 'demo'
          ..systemPrompt = 'base'
          ..launch = const LaunchSettings(loadOnDemand: false);
        final rp = create();
        state.applyMode(
          rp,
          state.modes.bind(Roleplay.key, settings: scene.toJson()),
        );
        final first = state.send('story');
        final plain = create();
        final second = state.send('ordinary');
        await Future.wait([first, second]).timeout(const Duration(seconds: 15));
        expect(rp.messages.last.content, 'story');
        expect(plain.messages.last.content, 'ordinary');
        expect(calls, hasLength(2));
        final role = calls.singleWhere(
          (c) => c['messages'].last['content'] == 'story',
        );
        expect(jsonEncode(role), contains('private clue'));
        final ordinary = calls.singleWhere((c) => c != role);
        expect(jsonEncode(ordinary), isNot(contains('private clue')));
        state.setModesEnabled(false);
        create();
        await state.send('ordinary');
        expect(calls, hasLength(3));
        expect(calls.last, ordinary);
      },
    );
  }

  for (final bulk in [false, true]) {
    test('reimport after deletion requires renewed approval (bulk: $bulk)', () {
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      final chat = state.newChat()..syncEnabled = false;
      state.applyMode(
        chat,
        state.modes.bind(Roleplay.key, settings: scene.toJson()),
      );
      chat.messages.add(ChatMessage(id: 'a', role: 'user', content: 'hello'));
      final saved = jsonEncode(state.exportPayload(chat: chat));
      expect(state.modeApproved(chat), isTrue);
      if (bulk) {
        state.deleteChats([chat]);
      } else {
        state.deleteChat(chat);
      }
      expect(state.importHistoryJson(saved).ok, isTrue);
      final restored = state.data.chats.singleWhere((c) => c.id == chat.id);
      expect(restored.mode?.fingerprint, chat.mode?.fingerprint);
      expect(state.modeApproved(restored), isFalse);
      expect(state.approveMode(restored), isTrue);
    });
  }

  test(
    'legacy history survives migration, rollback, export and restart',
    () async {
      final dir = await Directory.systemTemp.createTemp('modes-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/data.json');
      final original = {
        'chats': [
          {
            'id': 'legacy',
            'serverId': 'pc',
            'title': 'Notes',
            'model': 'demo',
            'temperature': 0.3,
            'systemPrompt': 'original prompt',
            'messages': [
              {'id': 'one', 'role': 'user', 'content': 'original message'},
            ],
          },
        ],
      };
      await file.writeAsString(jsonEncode(original));
      Future<HistoryStore> load() async {
        final store = HistoryStore(secretStore: MemorySecretStore())
          ..dataFileOverride = () async => file;
        addTearDown(store.dispose);
        await store.load();
        return store;
      }

      final store = await load();
      final plain = store.data.chats.single;
      expect(plain.mode, isNull);
      expect(plain.messages.single.content, 'original message');
      expect(plain.temperature, 0.3);
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      state.data.chats.add(plain);
      final rp = state.newChat();
      state.applyMode(
        rp,
        state.modes.bind(Roleplay.key, settings: scene.toJson()),
      );
      rp.messages.add(ChatMessage(id: 'a', role: 'user', content: 'go'));
      final before = rp.toJson();
      state.setModesEnabled(false);
      await state.send('blocked');
      await state.regenerate();
      await state.continueGeneration();
      expect(rp.toJson(), before);
      expect(state.modeApproved(plain), isTrue);
      expect(state.exportPayload(chat: rp)['mode'], before['mode']);
      expect(
        jsonEncode(
          state.exportPayload(
            options: const ExportOptions(includeModes: false),
          ),
        ),
        isNot(contains('private clue')),
      );
      store.data = state.data;
      await store.saveNow();
      final backup = File('${file.path}.before-sources.bak');
      expect(
        jsonDecode(await backup.readAsString())['chats'],
        original['chats'],
      );
      final reloaded = await load();
      expect(reloaded.data.chatModesEnabled, isFalse);
      expect(
        reloaded.data.chats.singleWhere((c) => c.id == 'legacy').toJson(),
        plain.toJson(),
      );
      final restored = reloaded.data.chats.singleWhere((c) => c.id == rp.id);
      expect(Roleplay.read(restored.mode)?.toJson(), scene.toJson());
      state.setModesEnabled(true);
      expect(state.modeApproved(rp), isTrue);
      await store.saveNow();
      expect((await load()).data.chatModesEnabled, isTrue);
    },
  );
}
