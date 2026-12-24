import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'api_exception.dart';
import 'chat_chunks.dart';
import 'inference/contracts.dart';
import 'l10n.dart';

/// Only the digest and display name travel with history. Paths stay on device.
class LocalModel {
  const LocalModel(this.key, this.name);
  final String key;
  final String name;
  static final validKey = RegExp(r'^[a-f0-9]{64}$');

  static Future<Directory> directory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/litert')
          .create(recursive: true);

  static Future<String> _digest(String path) => Isolate.run(
    () async => (await sha256.bind(File(path).openRead()).single).toString(),
  );

  static Future<LocalModel> import(
    String name,
    Stream<List<int>> bytes, {
    Directory? root,
    String? pickerPath,
  }) async {
    if (!name.toLowerCase().endsWith('.litertlm')) {
      throw const FormatException();
    }
    final folder = root ?? await directory();
    final temp = await folder.createTemp('import-');
    try {
      final file = File('${temp.path}/model');
      // Android's picker already stages a private copy. Move only that
      // cache entry so a multi-GB model doesn't require a second copy.
      var staged = false;
      if (pickerPath != null) {
        final cache = await getTemporaryDirectory();
        final source = File(pickerPath);
        if (source.parent.parent.path == '${cache.path}/file_picker' &&
            await source.exists()) {
          try {
            await source.rename(file.path);
            staged = true;
          } on FileSystemException {
            // Across filesystems use the picker's stream.
          }
        }
      }
      if (!staged) await bytes.pipe(file.openWrite());
      if (await file.length() == 0) throw const FormatException();
      final key = await _digest(file.path);
      final label = name.substring(0, name.length - '.litertlm'.length).trim();
      final model = LocalModel(key, label.isEmpty ? 'LiteRT-LM' : label);
      await file.rename('${folder.path}/$key.litertlm');
      await File('${folder.path}/$key.txt').writeAsString(model.name);
      return model;
    } finally {
      await temp.delete(recursive: true);
    }
  }

  static Future<List<LocalModel>> installed({Directory? root}) async {
    final folder = root ?? await directory();
    final models = <LocalModel>[];
    await for (final file in folder.list(followLinks: false)) {
      if (file is! File || !file.path.endsWith('.litertlm')) continue;
      final key = file.uri.pathSegments.last.split('.').first;
      if (!validKey.hasMatch(key)) continue;
      final label = File('${folder.path}/$key.txt');
      models.add(
        LocalModel(
          key,
          await label.exists()
              ? await label.readAsString()
              : key.substring(0, 8),
        ),
      );
    }
    return models;
  }

  Future<void> remove({Directory? root}) async {
    if (!validKey.hasMatch(key)) throw const FormatException();
    final folder = root ?? await directory();
    for (final ext in ['litertlm', 'txt']) {
      final file = File('${folder.path}/$key.$ext');
      if (await file.exists()) await file.delete();
    }
  }
}

/// A single resident Android inference at a time. The method reply marks the
/// end of native cleanup, including after cancellation.
class LiteRtLm {
  static const channel = MethodChannel('lm_chat/litert');
  static final instance = LiteRtLm();
  String? _active;
  Stream<ChatChunk> generate(GenerationRequest request) {
    final history = request.history;
    if (_active != null) {
      return Stream.error(ApiException(L10n.t('Локальная модель занята')));
    }
    final key = request.source.id;
    if (!LocalModel.validKey.hasMatch(key)) {
      return Stream.error(
        ApiException(L10n.t('Импортируйте модель на это устройство')),
      );
    }
    const capabilities = ProviderCapabilities.local;
    if ((!capabilities.images &&
            history.any((item) => item['content'] is! String)) ||
        (!capabilities.structuredOutput && !request.responseFormat.isText)) {
      return Stream.error(
        ApiException(L10n.t('LiteRT-LM поддерживает только текст')),
      );
    }
    final id = request.requestId;
    _active = id;

    final output = StreamController<ChatChunk>();
    channel.setMethodCallHandler((call) async {
      if (call.method == 'chunk' &&
          call.arguments['id'] == id &&
          !output.isClosed) {
        output.add(ChatChunk(call.arguments['text'] as String, ''));
      }
    });
    Future<void> run() async {
      try {
        await channel.invokeMethod<void>('generate', {
          'id': id,
          'key': key,
          'history': history,
          'temperature': request.temperature,
          'topK': request.topK,
          'topP': request.topP,
          'maxTokens': request.maxTokens,
          'penalty': request.repeatPenalty,
        });
      } catch (e) {
        final message = switch (e) {
          MissingPluginException() =>
            'LiteRT-LM доступен на Android ARM64 и x86_64',
          PlatformException(code: 'missing') =>
            'Импортируйте модель на это устройство',
          PlatformException(code: 'unsupported') =>
            'LiteRT-LM доступен на Android ARM64 и x86_64',
          PlatformException(code: 'busy') => 'Локальная модель занята',
          _ => 'Ошибка LiteRT-LM. Проверьте модель, длину диалога и доступную память.',
        };
        output.addError(ApiException(L10n.t(message)));
      } finally {
        channel.setMethodCallHandler(null);
        _active = null;

        await output.close();
      }
    }

    unawaited(run());
    return output.stream;
  }

  Future<void> stop(String requestId) async {
    if (_active != requestId) return;
    try {
      await channel.invokeMethod<void>('cancel', _active);
    } on PlatformException {
      // The engine may already have been detached.
    } on MissingPluginException {
      // No native runtime on this platform.
    }
  }
}
