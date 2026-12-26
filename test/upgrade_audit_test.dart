import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/sync/merge.dart';
import 'package:lm_chat/sync/models.dart';
import 'package:lm_chat/sync/store.dart';

void main() {
  final fixture = File('test/fixtures/history_v2_5_0_sr2.json')
      .readAsStringSync();
  late File file;
  late File backup;
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('upgrade');
    addTearDown(() => dir.delete(recursive: true));
    file = File('${dir.path}/data.json');
    backup = File('${file.path}.bak');
  });
  Future<HistoryStore> open() async {
    final store = HistoryStore(secretStore: MemorySecretStore())
      ..dataFileOverride = () async => file;
    addTearDown(store.dispose);
    await store.load();
    return store;
  }

  test('v2.5.0-SR2 serializer fixture retains history, attachments, settings and rollback schema', () async {
    await file.writeAsString(fixture);
    final store = await open();
    await store.saveNow();
    final archive = File('${file.path}.before-sources.bak');
    expect(jsonDecode(await archive.readAsString()), jsonDecode(fixture));
    final data = (await open()).data;
    expect(data.schemaVersion, greaterThan(19));
    final chat = data.chats.single;
    expect(chat.source, (kind: SourceKind.remote, id: 'desktop'));
    expect(chat.mode, isNull);
    expect(chat.messages.first.attachments.single.bytes, [1, 2, 3]);
    expect(chat.messages.last.versions, hasLength(2));
    expect(chat.messages.last.content, 'Второй');
    // Release v2.5.0-SR2 numbers archived answers from one.
    expect(chat.messages.last.displayContent, 'Первый');
    expect(chat.pinned, isTrue);
    expect(data.defaultTopK, 42);
    expect(data.fontScale, 1.1);
    expect(data.sidebarCollapsed, isTrue);
    expect(data.activeServerId, data.servers.single.id);
  });
  test('unreadable nested data recovers without rotating a bad file over a valid backup', () async {
    await file.writeAsString('{"chats":[{"messages":"broken"}]}');
    await backup.writeAsString(fixture);
    await backup.setLastModified(DateTime.utc(2000));
    final store = await open();
    expect(store.data.chats.single.id, 'legacy');
    await store.saveNow();
    expect(await backup.readAsString(), fixture);
  });
  test('no readable history prevents destructive autosave', () async {
    await file.writeAsString('{broken');
    await backup.writeAsString('{"chats":[1]}');
    await (await open()).saveNow();
    expect(await file.readAsString(), '{broken');
    expect(await backup.readAsString(), '{"chats":[1]}');
  });
  test('local deletions stay scoped across restart and negotiation', () async {
    SyncStore store() => SyncStore(
      directory: () async => file.parent,
      secretStore: MemorySecretStore(),
    );
    final one = store();
    await one.load();
    one.rememberDeletion(
      SyncTombstone(
        chatId: 'legacy',
        deletedAt: DateTime.utc(2099),
        local: true,
      ),
    );
    await one.saveTombstones();
    final two = store();
    await two.load();
    final batch = SyncBundle.fromData(
      AppData(),
      deviceId: 'peer',
      deviceName: 'peer',
      tombstones: [two.deletion('legacy')],
    );
    final decoded = SyncBundle.decode(batch.encode());
    expect(decoded.forPeer(acceptsSources: false).tombstones, isEmpty);
    final data = AppData.fromJson(jsonDecode(fixture));
    void merge(SyncBundle b) =>
        mergeSyncBundle(data: data, remote: b, localDeviceId: 'here');
    merge(decoded);
    expect(data.chats, hasLength(1));
    data.chats.single.serverId = 'litert-lm:${'a' * 64}';
    merge(
      SyncBundle.fromData(
        AppData(),
        deviceId: 'peer',
        deviceName: 'peer',
        tombstones: [
          SyncTombstone(chatId: 'legacy', deletedAt: DateTime.utc(2099)),
        ],
      ),
    );
    expect(data.chats, hasLength(1));
    merge(decoded);
    expect(data.chats, isEmpty);
  });

  test(
    'legacy sync cannot redirect existing chats or merge into local history',
    () {
      final data = AppData.fromJson(jsonDecode(fixture));
      final chat = data.chats.single;
      data.servers.add(
        ServerConfig(
          id: 'other',
          name: 'Other',
          baseUrl: 'https://example.net',
        ),
      );
      data.activeServerId = 'other';
      final raw = chat.toJson()
        ..remove('source')
        ..['serverId'] = 'missing'
        ..['updatedAt'] = DateTime.utc(2099).toIso8601String()
        ..['title'] = 'updated';
      void merge() => mergeSyncBundle(
        data: data,
        remote: SyncBundle(
          deviceId: 'peer',
          deviceName: 'peer',
          exportedAt: DateTime.now(),
          servers: [],
          chats: [raw],
          supportsSources: false,
          supportsModes: false,
        ),
        localDeviceId: 'here',
      );
      merge();
      expect(chat.serverId, 'desktop');
      expect(chat.title, 'updated');
      chat.serverId = 'litert-lm:${'b' * 64}';
      raw['updatedAt'] = DateTime.utc(2100).toIso8601String();
      raw['title'] = 'remote';
      merge();
      expect(chat.title, 'updated');
    },
  );
}
