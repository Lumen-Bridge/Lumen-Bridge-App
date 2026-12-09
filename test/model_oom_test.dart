import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';

class _FakeModelServer {
  _FakeModelServer(
    this.server, {
    this.initialContext = 8192,
    this.failAbove = 8192,
  }) : loadedContext = initialContext {
    server.listen(_handle);
  }

  final HttpServer server;
  final int initialContext;
  final int failAbove;
  int loadedContext;
  int loadCount = 0;
  int lastLoadContext = 0;
  String lastGpu = '';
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
              'loaded_instances': loadedContext > 0
                  ? [
                      {
                        'id': 'instance',
                        'config': {'context_length': loadedContext},
                      },
                    ]
                  : const [],
            },
          ],
        }),
      );
    } else if (path == '/api/v1/models/unload') {
      await utf8.decoder.bind(request).join();
      loadedContext = 0;
      response.headers.contentType = ContentType.json;
      response.write('{"status":"unloaded"}');
    } else if (path == '/bridge/load') {
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      loadCount++;
      lastLoadContext = (body['context_length'] as num?)?.toInt() ?? 0;
      lastGpu = body['gpu']?.toString() ?? '';
      response.headers.contentType = ContentType.json;
      if (lastLoadContext > failAbove) {
        response.statusCode = HttpStatus.insufficientStorage;
        response.write(
          '{"ok":false,"error":"CUDA error: cudaMalloc failed: out of memory"}',
        );
      } else {
        loadedContext = lastLoadContext;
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

  test('sending falls back to CPU with a smaller context on OOM', () async {
    final server = _FakeModelServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      initialContext: 0,
      failAbove: 8192,
    );
    final dir = await Directory.systemTemp.createTemp('lm_chat_oom_send_');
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

    expect(chat.messages.last.content, 'ok');
    expect(chat.messages.last.notice, contains('CPU'));
    expect(server.loadCount, 3);
    expect(server.lastLoadContext, 8192);
    expect(server.lastGpu, 'off');
  });

  test('an OOM reload without a previous instance falls back to CPU', () async {
    final server = _FakeModelServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      initialContext: 0,
      failAbove: 8192,
    );
    final dir = await Directory.systemTemp.createTemp('lm_chat_oom_fresh_');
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
    expect(result.warning, contains('CPU'));
    expect(server.loadCount, 3);
    expect(server.lastLoadContext, 8192);
    expect(server.lastGpu, 'off');
  });
}
