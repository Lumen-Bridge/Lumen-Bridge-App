/// Trusted, stateless implementation shared by chats. All per-chat values
/// come from a snapshot. The host owns history, transport and tool access.
abstract class ChatMode {
  const ChatMode();

  static const supportedApi = 1;

  String get id;
  int get apiVersion;
  String get version;
  int get schemaVersion;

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
  }) : settings = _snapshot(settings, 0);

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
