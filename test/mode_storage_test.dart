import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/export_options.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/chat_mode.dart';
import 'package:lm_chat/modes/mode_registry.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/sync/merge.dart';
import 'package:lm_chat/sync/models.dart';
import 'package:lm_chat/sync/relay_sync.dart';

ModeBinding scene(String name) => ModeBinding(
  id: 'example.scene',
  version: '1.0',
  schemaVersion: 1,
  settings: {
    'place': name,
    'facts': ['private note'],
  },
);
ChatSession chat() => ChatSession(
  id: 'scene',
  serverId: 'litert-lm:weights',
  mode: scene('forest'),
  messages: [ChatMessage(id: 'a', role: 'user', content: 'go')],
);
SyncBundle bundle(ChatSession c) => SyncBundle.fromData(
  AppData(chats: [c]),
  deviceId: 'peer',
  deviceName: 'peer',
);
SyncMergeResult merge(AppData data, SyncBundle remote) =>
    mergeSyncBundle(data: data, remote: remote, localDeviceId: 'here');

class _Upgrade extends ChatMode {
  @override
  String get id => 'example.scene';
  @override
  int get apiVersion => 1;
  @override
  int get schemaVersion => 2;
  @override
  String get version => '2.0';
  @override
  String instructions(Map<String, Object?> settings) => '';
  @override
  Map<String, Object?>? migrateSettings(ModeBinding previous) =>
      previous.schemaVersion == 1 ? {...previous.settings, 'stage': 1} : null;
}

void main() {
  test(
    'migration requires explicit commit and preserves original snapshot',
    () {
      final original = chat();
      final registry = ModeRegistry([_Upgrade()]);
      final before = original.mode!;
      expect(registry.resolve(before), isNull);
      final candidate = registry.migrate(before)!;
      expect(original.mode, same(before));
      expect(candidate.settings['stage'], 1);
      expect(before.settings.containsKey('stage'), isFalse);
      original.updateMode(candidate);
      expect(registry.resolve(original.mode), isA<_Upgrade>());
      expect(
        registry.migrate(ModeBinding.fromJson({'formatVersion': 9})),
        isNull,
      );
      expect(ModeRegistry().migrate(before), isNull);
    },
  );
  test('settings key order alone cannot create a conflict', () {
    final previous = scene('garden');
    final changed = ModeBinding(
      id: previous.id,
      version: previous.version,
      schemaVersion: 1,
      settings: {
        'facts': ['private note'],
        'place': 'garden',
      },
    );
    expect(changed.fingerprint, previous.fingerprint);
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('history store reloads known and opaque bindings without changing old chats', () async {
    final dir = await Directory.systemTemp.createTemp('modes');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/data.json');
    HistoryStore store() =>
        HistoryStore(secretStore: MemorySecretStore())
          ..dataFileOverride = () async => file;
    final old = chat().toJson()
      ..remove('mode')
      ..['id'] = 'old';
    final unknown = {
      'formatVersion': 22,
      'future': [1, true],
    };
    await file.writeAsString(
      jsonEncode({
        'chats': [
          old,
          chat().toJson(),
          chat().toJson()
            ..['id'] = 'future'
            ..['mode'] = unknown,
        ],
      }),
    );
    final first = store();
    await first.load();
    await first.saveNow();
    final second = store();
    await second.load();
    expect(second.data.chats.first.toJson(), old);
    expect(second.data.chats[1].mode!.settings, chat().mode!.settings);
    expect(second.data.chats.last.toJson()['mode'], unknown);
  });
  test(
    'opaque data survives clone, sync and export without execution',
    () async {
      for (final invalid in [
        null,
        123,
        {'settings': []},
        {'formatVersion': 2, 'x': true},
      ]) {
        final restored = ChatSession.fromJson(
          chat().toJson()..['mode'] = invalid,
        );
        expect(restored.mode!.isOpaque, isTrue);
        expect(ModeRegistry().resolve(restored.mode), isNull);
        final out = SyncBundle.decode(bundle(restored.clone()).encode())
            .chats
            .single;
        expect(out, contains('mode'));
        expect(out['mode'], invalid);
      }
    },
  );
  test('import, branch, export and transcript privacy', () async {
    final state = AppState();
    addTearDown(state.dispose);
    expect(state.importHistoryJson(jsonEncode(chat().toJson())).ok, isTrue);
    final imported = state.data.chats.single;
    final branch = state.createBranch(imported, imported.messages.first);
    expect(branch.mode!.settings, imported.mode!.settings);
    branch.updateMode(scene('sea'));
    expect(imported.mode!.settings['place'], 'forest');
    final before = imported.toJson();
    state.activeChat = imported;
    await state.send('next');
    await state.regenerate();
    await state.continueGeneration();
    expect(imported.toJson(), before);
    expect(state.exportPayload(chat: imported)['mode'], before['mode']);
    expect(state.chatToMarkdown(imported), isNot(contains('private note')));
    final transcript = state.exportPayload(
      chat: imported,
      options: const ExportOptions(includeModes: false),
    );
    expect(transcript.containsKey('mode'), isFalse);
    expect(transcript['id'], isNot(imported.id));
    expect(transcript['syncEnabled'], isFalse);
    expect(
      jsonEncode(
        state.exportPayload(options: const ExportOptions(includeModes: false)),
      ),
      isNot(contains('private note')),
    );
  });
  test('empty scenes are not pruned or reused as plain drafts', () async {
    final state = AppState();
    addTearDown(state.dispose);
    final draft = chat()..messages.clear();
    state.data.chats.addAll([draft, chat().clone(id: 'other')]);
    await state.start();
    expect(state.data.chats, contains(draft));
    state.activeChat = draft;
    expect(state.openNewChat()!.mode, isNull);
  });
  test('old clients cannot receive mode data or remove an existing scene', () {
    final special = chat();
    final ordinary = ChatSession(
      id: 'normal',
      serverId: 'pc',
      messages: special.messages,
    );
    final now = DateTime.now().add(const Duration(days: 1));
    final mixed = SyncBundle.fromData(
      AppData(chats: [special, ordinary]),
      deviceId: 'peer',
      deviceName: 'peer',
      tombstones: [
        SyncTombstone(chatId: 'scene', deletedAt: now, mode: true, local: true),
        SyncTombstone(chatId: 'other', deletedAt: now),
      ],
    );
    expect(mixed.toJson()['formatVersion'], 3);
    final old = mixed.forPeer(acceptsSources: true);
    expect(old.chats.single['id'], 'normal');
    expect(old.tombstones.single.chatId, 'other');
    expect(old.toJson()['formatVersion'], 1);
    final legacy = SyncBundle.fromJson(
      old.toJson()
        ..remove('modeVersion')
        ..['chats'] = [
          special.toJson()
            ..remove('mode')
            ..['title'] = 'wrong',
        ]
        ..['tombstones'] = [
          SyncTombstone(chatId: 'scene', deletedAt: now).toJson(),
        ],
    );
    final data = AppData(chats: [special]);
    expect(merge(data, legacy).changed, isFalse);
    expect(data.chats.single.mode, isNotNull);
    // A mode-aware remote deletion must not erase the local scene either.
    final remoteOnly = mixed.toJson();
    (remoteOnly['tombstones'] as List).first.remove('local');
    expect(merge(data, SyncBundle.fromJson(remoteOnly)).chatsDeleted, 0);
    expect(merge(data, SyncBundle.decode(mixed.encode())).chatsDeleted, 1);
  });
  test(
    'linear edits merge, concurrent edits preserve a single private copy',
    () {
      final local = chat();
      final data = AppData(chats: [local]);
      final remote = local.clone()..updateMode(scene('town'));
      expect(merge(data, bundle(remote)).chatsUpdated, 1);
      expect(data.chats.single.mode!.settings['place'], 'town');
      local.updateMode(scene('cave'));
      remote.updateMode(scene('lake'));
      remote.updatedAt = local.updatedAt.add(const Duration(seconds: 1));
      expect(merge(data, bundle(remote)).chatsAdded, 1);
      expect(local.mode!.settings['place'], 'lake');
      expect(data.chats.last.mode!.settings['place'], 'cave');
      expect(data.chats.last.syncEnabled, isFalse);
      expect(merge(data, bundle(remote)).changed, isFalse);
      expect(data.chats, hasLength(2));
    },
  );
  test('legacy relay cannot parse a mode record as a normal chat', () {
    final encoded = RelayChatPayload.encode(chat().toJson());
    expect(encoded.containsKey('id'), isFalse);
    expect(encoded.containsKey('localChat'), isFalse);
    expect(RelayChatPayload.decode(encoded)['mode'], chat().mode!.toJson());
    expect(
      () => RelayChatPayload.decode(encoded..['modeVersion'] = 4),
      throwsFormatException,
    );
  });
}
