import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../limited_gzip.dart';
import '../models.dart';
import 'crypto.dart';
import 'models.dart';

/// Portable snapshot exchanged between devices.
///
/// Chats (including image attachments) and servers are included. Prompt
/// templates, appearance and all credentials stay on the device.
class SyncBundle {
  SyncBundle({
    required this.deviceId,
    required this.deviceName,
    required this.exportedAt,
    required this.servers,
    required this.chats,
    this.tombstones = const [],
    this.supportsSources = true,
    this.supportsModes = true,
  });

  static const String kind = 'lm-chat-sync';
  static const int formatVersion = 3;
  static const int modeVersion = 1;
  final bool supportsModes;
  bool get includesModes =>
      chats.any((c) => c.containsKey('mode')) || tombstones.any((t) => t.mode);
  final bool supportsSources;

  bool get includesLocal => chats.any(_local) || tombstones.any((t) => t.local);
  static bool _local(Map<String, dynamic> chat) =>
      ChatSession.readServerId(chat).startsWith(ChatSession.localPrefix);

  /// Older clients remap unknown sources to their default server.
  SyncBundle forPeer({
    required bool acceptsSources,
    bool acceptsModes = false,
  }) {
    if ((acceptsSources || !includesLocal) &&
        (acceptsModes || !includesModes)) {
      return this;
    }
    return SyncBundle(
      deviceId: deviceId,
      deviceName: deviceName,
      exportedAt: exportedAt,
      servers: servers,
      supportsSources: supportsSources,
      supportsModes: supportsModes,
      tombstones: tombstones
          .where(
            (item) =>
                (acceptsModes || !item.mode) && (acceptsSources || !item.local),
          )
          .toList(),
      chats: chats
          .where(
            (chat) =>
                (acceptsSources || !_local(chat)) &&
                (acceptsModes || !chat.containsKey('mode')),
          )
          .toList(),
    );
  }

  final String deviceId;
  final String deviceName;
  final DateTime exportedAt;
  final List<Map<String, dynamic>> servers;
  final List<Map<String, dynamic>> chats;
  final List<SyncTombstone> tombstones;

  int get chatCount => chats.length;
  int get serverCount => servers.length;
  int get messageCount => chats.fold<int>(
    0,
    (sum, chat) => sum + ((chat['messages'] as List?)?.length ?? 0),
  );

  factory SyncBundle.fromData(
    AppData data, {
    required String deviceId,
    required String deviceName,
    Set<String> excludeChatIds = const {},
    List<SyncTombstone> tombstones = const [],
  }) {
    final servers = <Map<String, dynamic>>[];
    for (final server in data.servers) {
      final json = server.toJson(includeSecrets: false);
      servers.add(json);
    }
    final chats = <Map<String, dynamic>>[];
    for (final chat in data.chats) {
      if (!chat.syncEnabled || excludeChatIds.contains(chat.id)) continue;
      // An empty draft is device-local UI state, not history. Syncing it only
      // creates phantom "New chat" entries on other devices.
      if (chat.messages.isEmpty) continue;
      // A chat with a bridge job still generating is device-specific. Leave it
      // out until the answer is complete.
      if (chat.messages.any((message) => message.hasPendingJob)) continue;
      chats.add(chatToJson(chat));
    }
    return SyncBundle(
      deviceId: deviceId,
      deviceName: deviceName,
      exportedAt: DateTime.now(),
      servers: servers,
      chats: chats,
      tombstones: tombstones,
    );
  }

  static Map<String, dynamic> chatToJson(ChatSession chat) {
    final json = chat.toJson();
    final messages = json['messages'];
    if (messages is List) {
      for (final message in messages) {
        if (message is! Map) continue;
        message.remove('jobId');
        message.remove('jobServerId');
        message.remove('jobSeq');
      }
    }
    return json;
  }

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'formatVersion': includesModes
        ? formatVersion
        : includesLocal
        ? 2
        : 1,
    if (supportsModes) 'modeVersion': modeVersion,
    if (supportsSources) 'sourceVersion': ChatSession.sourceVersion,
    'protocol': syncProtocolVersion,
    'deviceId': deviceId,
    'deviceName': deviceName,
    'exportedAt': exportedAt.toIso8601String(),
    'servers': servers,
    'chats': chats,
    if (tombstones.isNotEmpty)
      'tombstones': [for (final tombstone in tombstones) tombstone.toJson()],
  };

  factory SyncBundle.fromJson(Map<String, dynamic> json) {
    if (json['kind'] != kind) {
      throw SyncException('Это не файл синхронизации Lumen Bridge');
    }
    final version = (json['formatVersion'] as num?)?.toInt() ?? 0;
    if (version > formatVersion) {
      throw SyncException('Обновите Lumen Bridge на обоих устройствах');
    }
    final protocol = (json['protocol'] as num?)?.toInt() ?? 0;
    if (protocol != syncProtocolVersion) {
      throw SyncException('Несовместимая версия синхронизации');
    }

    final servers = <Map<String, dynamic>>[];
    final rawServers = json['servers'];
    if (rawServers is List) {
      for (final item in rawServers) {
        if (item is! Map) continue;
        final server = ServerConfig.fromJson(Map<String, dynamic>.from(item));
        server.apiKey = '';
        server.bridgeToken = '';
        server.pluginToken = '';
        server.relayToken = '';
        if (server.generationSecurityError != null) continue;
        servers.add(server.toJson(includeSecrets: false));
      }
    }

    final chats = <Map<String, dynamic>>[];
    final rawChats = json['chats'];
    if (rawChats is List) {
      for (final item in rawChats) {
        if (item is! Map) continue;
        final chat = Map<String, dynamic>.from(item);
        final messages = chat['messages'];
        if (messages is List) {
          for (final message in messages) {
            if (message is! Map) continue;
            message.remove('jobId');
            message.remove('jobServerId');
            message.remove('jobSeq');
          }
        }
        // Parse once to validate and normalise timestamps/defaults.
        chat['messages'] = messages;
        ChatSession.fromJson(chat);
        chats.add(chat);
      }
    }

    final tombstones = <SyncTombstone>[];
    final rawTombstones = json['tombstones'];
    if (rawTombstones is List) {
      for (final item in rawTombstones) {
        if (item is! Map) continue;
        final tombstone = SyncTombstone.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (tombstone.chatId.isNotEmpty &&
            tombstone.deletedAt.millisecondsSinceEpoch > 0) {
          tombstones.add(tombstone);
        }
      }
    }

    final deviceId = json['deviceId'] as String? ?? '';
    if (deviceId.trim().isEmpty) {
      throw SyncException(
        'В файле синхронизации нет идентификатора устройства',
      );
    }
    return SyncBundle(
      deviceId: deviceId,
      supportsModes: json['modeVersion'] == modeVersion,
      supportsSources: json['sourceVersion'] == ChatSession.sourceVersion,
      deviceName: json['deviceName'] as String? ?? 'Устройство',
      exportedAt:
          DateTime.tryParse(json['exportedAt'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      servers: servers,
      chats: chats,
      tombstones: tombstones,
    );
  }

  Uint8List encode() {
    final raw = utf8.encode(jsonEncode(toJson()));
    if (raw.length > syncMaxBundleBytes) {
      throw SyncException('История слишком большая для синхронизации');
    }
    final packed = Uint8List.fromList(gzip.encode(raw));
    if (packed.length > syncMaxBundleBytes) {
      throw SyncException('История слишком большая для синхронизации');
    }
    return packed;
  }

  factory SyncBundle.decode(Uint8List bytes) {
    if (bytes.length > syncMaxBundleBytes) {
      throw SyncException('Пакет синхронизации слишком большой');
    }
    late final List<int> raw;
    try {
      raw = decodeGzipLimited(bytes, syncMaxBundleBytes);
    } on GzipLimitException {
      throw SyncException('История слишком большая для синхронизации');
    } on FormatException {
      throw SyncException('Повреждённый пакет синхронизации');
    } catch (_) {
      throw SyncException('Повреждённый пакет синхронизации');
    }
    if (raw.length > syncMaxBundleBytes) {
      throw SyncException('История слишком большая для синхронизации');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(raw));
    } catch (_) {
      throw SyncException('Повреждённый пакет синхронизации');
    }
    if (decoded is! Map<String, dynamic>) {
      throw SyncException('Повреждённый пакет синхронизации');
    }
    return SyncBundle.fromJson(decoded);
  }

  /// Parses a bundle from a previously decoded JSON file.
  factory SyncBundle.fromDecoded(Object? value) {
    if (value is! Map) {
      throw SyncException('Повреждённый пакет синхронизации');
    }
    return SyncBundle.fromJson(Map<String, dynamic>.from(value));
  }
}
