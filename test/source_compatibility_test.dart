import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/sync/merge.dart';
import 'package:lm_chat/sync/models.dart';
import 'package:lm_chat/sync/relay_sync.dart';
import 'package:lm_chat/widgets/params_sheet.dart';
import 'package:provider/provider.dart';

final localId = 'litert-lm:${'a' * 64}';
ChatSession chat(String id, String source) => ChatSession(
  id: id,
  serverId: source,
  model: 'example',
  messages: [
    ChatMessage(id: 'u-$source', role: 'user', content: 'private message'),
  ],
);
SyncBundle bundle(List<ChatSession> chats) => SyncBundle.fromData(
  AppData(chats: chats),
  deviceId: 'peer',
  deviceName: 'peer',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState state;
  setUp(() {
    state = AppState(
      generationClientFactory: () =>
          throw StateError('unexpected network generation'),
    );
    state.data.servers.add(
      ServerConfig(id: 'pc', name: 'PC', baseUrl: 'https://example.org'),
    );
    state.data.activeServerId = 'pc';
  });
  tearDown(() => state.dispose());

  test('legacy history gets a separate token-free snapshot before its first rewrite', () async {
    final dir = await Directory.systemTemp.createTemp('source-migration');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/data.json');
    final original = chat('a', localId).toJson()..remove('source');
    await file.writeAsString(
      jsonEncode({
        'chats': [original],
        'servers': [
          {
            'id': 'pc',
            'name': 'PC',
            'baseUrl': 'https://example.org',
            'apiKey': 'legacy-secret',
          },
        ],
      }),
    );
    final store = HistoryStore(secretStore: MemorySecretStore())
      ..dataFileOverride = () async => file;
    await store.load();
    final archive = File('${file.path}.before-sources.bak');
    final snapshot = await archive.readAsString();
    expect(snapshot, isNot(contains('legacy-secret')));
    expect(jsonDecode(snapshot)['chats'].single, original);
    expect(
      jsonDecode(await file.readAsString())['chats'].single['source']['kind'],
      'liteRt',
    );
    store.data.chats.single.messages.clear();
    await store.saveNow();
    expect(await archive.readAsString(), snapshot);
  });

  test('source-only import and branch retain the local identity', () {
    final json = chat('a', localId).toJson()..remove('serverId');
    expect(state.importHistoryJson(jsonEncode(json)).ok, isTrue);
    final imported = state.data.chats.single;
    expect(imported.serverId, localId);
    state.setChatServer(imported, state.activeServer!);
    state.setChatModel(imported, 'remote');
    expect(imported.model, 'example');
    state.setChatSync(imported, false);
    final branch = state.createBranch(imported, imported.messages.first);
    expect(branch.source, imported.source);
    expect(branch.syncEnabled, isFalse);
    expect(ChatSession.fromJson(branch.toJson()).syncEnabled, isFalse);
    expect(state.remoteForChat(branch), isNull);
  });

  test('unknown and conflicting sources cannot select a network client', () {
    for (final ref in [
      {'version': 2, 'kind': 'remote', 'id': 'pc'},
      {'version': 1, 'kind': 'future', 'id': 'pc'},
      {'version': 1, 'kind': 'liteRt', 'id': 'a' * 64},
      {'version': 1, 'kind': 'remote', 'id': 'other'},
      null,
    ]) {
      final json = chat('a', 'pc').toJson()..['source'] = ref;
      final restored = ChatSession.fromJson(json);
      expect(state.remoteForChat(restored), isNull);
      expect(
        state.remoteForChat(ChatSession.fromJson(restored.toJson())),
        isNull,
      );
      expect(restored.messages.single.content, 'private message');
    }
  });

  test('a versioned missing server never silently uses the default', () {
    expect(
      state.importHistoryJson(jsonEncode(chat('a', 'missing').toJson())).ok,
      isTrue,
    );
    expect(state.data.chats.single.serverId, 'missing');
    expect(state.remoteForChat(state.data.chats.single), isNull);
    expect(state.activeServer?.id, 'pc');
  });

  test(
    'LAN legacy snapshot omits local messages but retains remote history',
    () {
      final mixed = bundle([chat('a', localId), chat('b', 'pc')]);
      expect(mixed.toJson()['formatVersion'], 2);
      final legacy = mixed.forPeer(acceptsSources: false);
      expect(legacy.toJson()['formatVersion'], 1);
      expect(legacy.chats.single['id'], 'b');
      expect(
        SyncBundle.fromJson(legacy.toJson()..remove('sourceVersion'))
            .supportsSources,
        isFalse,
      );
      expect(mixed.forPeer(acceptsSources: true).chatCount, 2);
    },
  );

  test('relay exposes no top-level messages to a legacy reader', () {
    final local = chat('a', localId).toJson();
    final envelope = RelayChatPayload.encode(local);
    expect(ChatSession.fromJson(envelope).messages, isEmpty);
    expect(RelayChatPayload.decode(envelope), local);
    expect(RelayChatPayload.decode(local), local);
    expect(
      () => RelayChatPayload.decode(envelope..['sourceVersion'] = 2),
      throwsFormatException,
    );
  });

  test(
    'same chat ID cannot mix local and remote messages in either direction',
    () {
      for (final (a, b) in [(localId, 'pc'), ('pc', localId)]) {
        final original = chat('same', a);
        final incoming = chat('same', b)..updatedAt = DateTime.utc(2099);
        final data = AppData(chats: [original]);
        final result = mergeSyncBundle(
          data: data,
          remote: bundle([incoming]),
          localDeviceId: 'here',
        );
        expect(result.changed, isFalse);
        expect(original.messages, hasLength(1));
        expect(original.serverId, a);
      }
    },
  );

  test('disabled sync blocks both incoming edits and tombstones', () {
    final local = chat('chat', localId)..syncEnabled = false;
    expect(bundle([local]).chatCount, 0);
    final data = AppData(chats: [local]);
    final incoming = chat('chat', localId)
      ..title = 'changed'
      ..updatedAt = DateTime.utc(2098);
    final remote = SyncBundle.fromData(
      AppData(chats: [incoming]),
      deviceId: 'other',
      deviceName: 'other',
      tombstones: [
        SyncTombstone(chatId: 'chat', deletedAt: DateTime.utc(2099)),
      ],
    );
    mergeSyncBundle(data: data, remote: remote, localDeviceId: 'here');
    expect(data.chats.single.title, isNot('changed'));
  });

  testWidgets('local chat sync setting is applied on save', (tester) async {
    final local = chat('a', localId);
    state.data.chats.add(local);
    state.activeChat = local;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showChatParams(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(local.syncEnabled, isTrue);
    final save = find.widgetWithText(FilledButton, 'Сохранить');
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(local.syncEnabled, isFalse);
  });
}
