import 'dart:async';

import 'package:flutter/services.dart';

import 'api_exception.dart';
import 'chat_chunks.dart';
import 'inference/contracts.dart';
import 'l10n.dart';
import 'model_store.dart';
import 'models.dart';

export 'model_store.dart';

/// A single resident Android inference at a time. The method reply marks the
/// end of native cleanup, including after cancellation.
class LiteRtLm {
  static const channel = MethodChannel('lm_chat/litert');
  static final instance = LiteRtLm();
  String? _active;
  Stream<ChatChunk> generate(GenerationRequest request) {
    if (request.liteRtMode == LiteRtMode.disabled) {
      return Stream.error(
        ApiException(L10n.t('Локальная генерация отключена')),
      );
    }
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
    ModelStore.activeKey.value = key;

    final output = StreamController<ChatChunk>();
    channel.setMethodCallHandler((call) async {
      if (output.isClosed || call.arguments['id'] != id) return;
      if (call.method == 'fallback') {
        output.add(
          ChatChunk(
            '',
            '',
            notice: L10n.t(
              'Не удалось запустить GPU. Ответ генерируется на CPU.',
            ),
          ),
        );
      } else if (call.method == 'chunk') {
        output.add(ChatChunk(call.arguments['text'] as String, ''));
      }
    });
    Future<void> run() async {
      try {
        await channel.invokeMethod<void>('generate', {
          'id': id,
          'key': key,
          'backend': request.liteRtMode.name,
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
          PlatformException(code: 'invalid') =>
            'Файл модели повреждён. Повторите импорт.',
          PlatformException(code: 'version') =>
            'Эта версия файла LiteRT-LM не поддерживается',
          PlatformException(code: 'memory') =>
            'Недостаточно оперативной памяти для модели',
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
        ModelStore.activeKey.value = null;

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
