import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Trusted, stateless implementation shared by chats. All per-chat values
/// come from a snapshot. The host owns history, transport and tool access.
abstract class ChatMode {
  const ChatMode();

  static const supportedApi = 1;

  String get id;
  String get title => id;
  String? get fieldLabel => null;
  String get fieldKey => 'value';
  int get fieldLimit => 120;
  String examples(Map<String, Object?> settings) => '';
  int get apiVersion;
  String get version;
  int get schemaVersion;

  /// Opt in to specific older versions. Called only by explicit migration,
  /// never as a side effect of opening, importing or syncing history.
  Map<String, Object?>? migrateSettings(ModeBinding previous) => null;

  /// Additional system instructions only. Never persist them as messages.
  String instructions(Map<String, Object?> settings);
}

final class PlainChatMode extends ChatMode {
  const PlainChatMode();

  @override
  String get id => 'builtin.plain';
  @override
  int get apiVersion => 1;
  @override
  String get version => '1.0.0';
  @override
  int get schemaVersion => 1;
  @override
  String instructions(Map<String, Object?> settings) => '';
}

/// A missing binding represents ordinary chat. Keep package and schema
/// versions independent so an upgrade cannot silently reinterpret a scene.
final class ModeBinding {
  ModeBinding({
    required this.id,
    required this.version,
    required this.schemaVersion,
    required Map<String, Object?> settings,
  }) : settings = _snapshot(settings, 0),
       _original = null;

  static const formatVersion = 1;

  // Unknown envelopes (including malformed settings) remain exportable.
  // Never reinterpret them as a missing binding.
  ModeBinding._opaque(this._original)
    : id = '',
      version = '',
      schemaVersion = 0,
      settings = const {};

  final String? _original;
  bool get isOpaque => _original != null;
  late final String fingerprint = sha256
      .convert(utf8.encode(jsonEncode(_ordered(toJson()))))
      .toString();

  // JSON object member order has no meaning when comparing offline edits.
  static Object? _ordered(Object? value) => switch (value) {
    Map<String, dynamic> map => {
      for (final k in map.keys.toList()..sort()) k: _ordered(map[k]),
    },
    List items => items.map(_ordered).toList(),
    _ => value,
  };

  Object? toJson() => isOpaque
      ? jsonDecode(_original!)
      : {
          'formatVersion': formatVersion,
          'id': id,
          'version': version,
          'schemaVersion': schemaVersion,
          'settings': settings,
        };

  factory ModeBinding.fromJson(Object? raw) {
    if (raw is Map<String, dynamic> &&
        raw.length == 5 &&
        raw['formatVersion'] == formatVersion &&
        raw['id'] is String &&
        (raw['id'] as String).isNotEmpty &&
        raw['version'] is String &&
        (raw['version'] as String).isNotEmpty &&
        raw['schemaVersion'] is int &&
        (raw['schemaVersion'] as int) > 0 &&
        raw['settings'] is Map<String, dynamic>) {
      try {
        return ModeBinding(
          id: raw['id'] as String,
          version: raw['version'] as String,
          schemaVersion: raw['schemaVersion'] as int,
          settings: raw['settings'] as Map<String, dynamic>,
        );
      } on FormatException {
        // Preserve the original document if a setting exceeds our depth limit.
      }
    }
    return ModeBinding._opaque(jsonEncode(raw));
  }

  final String id;
  final String version;
  final int schemaVersion;
  final Map<String, Object?> settings;

  static Map<String, Object?> _snapshot(Map<String, Object?> map, int depth) =>
      Map.unmodifiable(
        map.map((key, value) => MapEntry(key, _freeze(value, depth + 1))),
      );

  static Object? _freeze(Object? value, int depth) {
    // Bound recursion even if a caller supplies a cyclic collection.
    if (depth > 32) throw const FormatException('Mode settings too deep');
    return switch (value) {
      null || String() || bool() => value,
      num n when n.isFinite => n,
      Map<String, Object?> map => _snapshot(map, depth),
      List items => List<Object?>.unmodifiable(
        items.map((item) => _freeze(item, depth + 1)),
      ),
      _ => throw const FormatException('Expected JSON mode settings'),
    };
  }
}
