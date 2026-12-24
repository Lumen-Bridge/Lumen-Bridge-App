import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';

/// Paths and Android document grants never travel with chat history.
class LocalModel {
  const LocalModel(this.key, this.name, {this.bytes});
  final String key;
  final String name;
  final int? bytes;
  static final validKey = RegExp(r'^[a-f0-9]{64}$');
}

/// Storage and generation have separate channels so progress cannot replace
/// a running chat's token handler.
abstract final class ModelStore {
  static const channel = MethodChannel('lm_chat/litert/models');
  static final activeKey = ValueNotifier<String?>(null);
  static String? _importId;

  static Future<void> evict() async {
    try {
      await channel.invokeMethod<void>('evict');
    } on MissingPluginException {
      // No resident Android engine on this platform.
    } on PlatformException {
      // An already detached engine is cleaned up by its own lifecycle.
    }
  }

  static Future<bool> cacheEnabled() async =>
      await channel.invokeMethod<bool>('cacheEnabled') ?? false;

  static Future<void> setCacheEnabled(bool enabled) =>
      channel.invokeMethod<void>('setCacheEnabled', enabled);

  static Future<void> select(String key) =>
      channel.invokeMethod<void>('select', key);

  static Future<List<LocalModel>> installed() async {
    final entries = await channel.invokeListMethod<Object?>('list');
    return [
      for (final entry in entries ?? const [])
        if (entry case {
          'key': String key,
          'name': String name,
          'bytes': int bytes,
        })
          if (LocalModel.validKey.hasMatch(key))
            LocalModel(key, name, bytes: bytes),
    ];
  }

  static Future<String> import({
    required String name,
    required Uri uri,
    required int? size,
    required ValueChanged<int> onProgress,
  }) async {
    if (_importId != null) throw PlatformException(code: 'importBusy');
    if (!name.toLowerCase().endsWith('.litertlm')) {
      throw PlatformException(code: 'invalid');
    }
    final id = newId();
    _importId = id;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'progress' &&
          call.arguments['id'] == id &&
          _importId == id) {
        onProgress(call.arguments['bytes'] as int);
      }
    });
    try {
      final key = await channel.invokeMethod<String>('import', {
        'id': id,
        'name': name,
        'uri': uri.toString(),
        'bytes': size,
      });
      if (key == null || !LocalModel.validKey.hasMatch(key)) {
        throw PlatformException(code: 'invalid');
      }
      if (size != null && size > 0) onProgress(size);
      return key;
    } finally {
      _importId = null;
      channel.setMethodCallHandler(null);
    }
  }

  static Future<void> remove(String key) async {
    if (!LocalModel.validKey.hasMatch(key)) throw const FormatException();
    if (activeKey.value == key) throw PlatformException(code: 'busy');
    await channel.invokeMethod<void>('remove', key);
  }
}
