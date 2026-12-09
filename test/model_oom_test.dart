import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';

class _FakeModelServer {
  _FakeModelServer(this.server) {
    server.listen(_handle);
  }

  final HttpServer server;
  int loadCount = 0;
  int lastLoadContext = 0;
  String jobId = '';

  String get url => 'http://127.0.0.1:${server.port}';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    if (path == '/api/v1/models') {
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'models': [
            {
              'key': 'model',
              'display_name': 'Model',
              'type': 'llm',
              'max_context_length': 131072,
              'loaded_instances': [
                {
                  'id': 'instance',
                  'config': {'context_length': 8192},
                },
              ],
            },
          ],
        }),
      );
    } else if (path == '/api/v1/models/unload') {
      await utf8.decoder.bind(request).join();
      response.headers.contentType = ContentType.json;
      response.write('{"status":"unloaded"}');
    } else if (path == '/bridge/load') {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      loadCount++;
      lastLoadContext = (body['context_length'] as num?)?.toInt() ?? 0;
      response.headers.contentType = ContentType.json;
      if (lastLoadContext > 8192) {
        response.statusCode = HttpStatus.insufficientStorage;
        response.write(
          '{"ok":false,"error":"CUDA error: cudaMalloc failed: out of memory"}',
        );
      } else {
        response.write('{"ok":true,"output":"loaded"}');
      }
    } else if (path == '/bridge/health') {
      response.headers.contentType = ContentType.json;
      response.write('{"ok":true,"api":2,"features":["chat"]}');
    } else if (path == '/bridge/chat') {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      jobId = body['job']?.toString() ?? 'job-1';
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'ok': true, 'job': jobId}));
    } else if (path.startsWith('/bridge/chat/')) {
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({
          'ok': true,
          'events': [
            {'seq': 1, 'content': 'ok', 'reasoning': ''},
          ],
          'next': 1,
          'done': true,
        }),
      );
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }

  Future<void> close() => server.close(force: true);
}

AppState _stateFor(_FakeModelServer server, Directory dir) {
  final state = AppState();
  state.dataFileOverride = () async =>
      File('${dir.path}${Platform.pathSeparator}lm_chat_data.json');
  state.data.servers.add(
    ServerConfig(
      id: 'server',
      name: 'PC',
      baseUrl: server.url,
      bridgeUrl: '${server.url}/bridge',
      bridgeToken: 'token',
    ),
  );
  return state;
}

void main() {
  test('sending does not reload a model with a different context', () async {
    final server = _FakeModelServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    final dir = await Directory.systemTemp.createTemp('lm_chat_no_reload_');
    addTearDown(() async {
      await server.close();
      await dir.delete(recursive: true);
    });
    final state = _stateFor(server, dir);
    addTearDown(() {
      state.cancelPendingSaveForTest();
      state.dispose();
    });

    final chat = ChatSession(
      id: 'chat',
      serverId: 'server',
      model: 'model',
      launch: const LaunchSettings(contextLength: 16384, gpuRatio: 1.0),
    );
    state.data.chats.add(chat);
    state.activeChat = chat;

    await state.send('hello');

    expect(server.loadCount, 0);
    expect(chat.messages.last.content, 'ok');
    expect(chat.messages.last.notice, contains('Автоперезагрузка'));
  });

  test('an OOM reload restores the previous context and warns', () async {
    final server = _FakeModelServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    final dir = await Directory.systemTemp.createTemp('lm_chat_oom_');
    addTearDown(() async {
      await server.close();
      await dir.delete(recursive: true);
    });
    final state = _stateFor(server, dir);
    addTearDown(() {
      state.cancelPendingSaveForTest();
      state.dispose();
    });

    final chat = ChatSession(
      id: 'chat',
      serverId: 'server',
      model: 'model',
      launch: const LaunchSettings(contextLength: 16384, gpuRatio: 1.0),
    );
    state.data.chats.add(chat);
    state.activeChat = chat;

    final result = await state.applyLaunchSettings(chat);

    expect(result.error, isNull);
    expect(result.warning, contains('Не хватило памяти'));
    expect(server.loadCount, 2);
    expect(server.lastLoadContext, 8192);
  });
}
