import 'chat_mode.dart';
import 'json_mode.dart';

/// Rebuild the registry when the installed set changes. No global selection.
final class ModeRegistry {
  ModeRegistry([Iterable<ChatMode> plugins = const []]) {
    for (final mode in [plain, ...plugins]) {
      final id = mode.id;
      if (!_validId.hasMatch(id) ||
          mode.version.trim().isEmpty ||
          mode.schemaVersion < 1) {
        throw ArgumentError('Invalid mode metadata: $id');
      }
      if (mode.apiVersion != ChatMode.supportedApi) {
        throw ArgumentError('Unsupported mode API: $id');
      }
      if (_modes.containsKey(id)) {
        throw ArgumentError('Duplicate mode: $id');
      }
      _modes[id] = mode;
    }
  }

  static const plain = PlainChatMode();
  static final _validId = RegExp(r'^[a-z][a-z0-9_-]*(\.[a-z][a-z0-9_-]*)*$');
  final _modes = <String, ChatMode>{};

  final _installed = <String, JsonMode>{};
  ModeRegistry withPackages(List<JsonMode> packages) {
    if (packages.isEmpty) return this;
    final result = ModeRegistry(_modes.values.skip(1));
    for (final p in packages) {
      if (_modes.containsKey(p.id)) continue;
      result._installed[p.source] = p;
      result._modes[p.id] = p;
    }
    return result;
  }

  Iterable<ChatMode> get modes => _modes.values;

  ModeBinding? bind(String id, {Map<String, Object?> settings = const {}}) {
    final mode = _modes[id];
    if (mode == null) throw ArgumentError('Unknown mode: $id');
    if (identical(mode, plain)) {
      if (settings.isNotEmpty) {
        throw ArgumentError('Plain chat has no settings');
      }
      return null;
    }
    if (mode is JsonMode) {
      return mode.snapshot({
        for (final f in mode.fields)
          f.id: settings[f.id] as String? ?? f.fallback,
      });
    }
    return ModeBinding(
      id: id,
      version: mode.version,
      schemaVersion: mode.schemaVersion,
      settings: settings,
    );
  }

  /// Produces a separate candidate for review. The caller must explicitly
  /// commit it using ChatSession.updateMode after successful validation.
  ModeBinding? migrate(ModeBinding previous) {
    if (previous.isOpaque) return null;
    final target = _modes[previous.id];
    if (target == null || identical(target, plain)) return null;
    if (resolve(previous) != null) return previous;
    if (previous.schemaVersion > target.schemaVersion) return null;
    final settings = target.migrateSettings(previous);
    return settings == null ? null : bind(previous.id, settings: settings);
  }

  /// A missing or incompatible implementation must remain unavailable until
  /// explicitly installed or migrated. Only absent bindings select plain chat.
  ChatMode? resolve(ModeBinding? binding) {
    if (binding == null) return plain;
    if (binding.isOpaque) return null;
    final latest = _modes[binding.id];
    final mode = latest is JsonMode
        ? _installed[binding.settings['package']]
        : latest;
    if (mode == null ||
        identical(mode, plain) ||
        mode.id != binding.id ||
        mode.version != binding.version ||
        mode.schemaVersion != binding.schemaVersion) {
      return null;
    }
    return mode;
  }
}
