import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/secret_store.dart';

void main() {
  test('local setup recovers from 401 and sends once to the chosen model', () async {
    final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => http.close(force: true));
    final requests = <String>[];
    http.listen((request) async {
      final response = request.response;
      if (request.headers.value('Authorization') != 'Bearer example') {
        response.statusCode = 401;
      } else if (request.uri.path == '/api/v1/models') {
        response.headers.contentType = ContentType.json;
        response.write(
          jsonEncode({
            'models': [
              for (final id in ['alpha', 'beta'])
                {'key': id, 'type': 'llm', 'display_name': id},
            ],
          }),
        );
      } else if (request.uri.path == '/v1/chat/completions') {
        final data = jsonDecode(await utf8.decodeStream(request)) as Map;
        requests.add(data['model'] as String);
        response.headers.contentType = ContentType('text', 'event-stream');
        response.write(
          'data: {"choices":[{"delta":{"content":"OK"}}]}\n\ndata: [DONE]\n\n',
        );
      } else {
        response.statusCode = 404;
      }
      await response.close();
    });
    final dir = await Directory.systemTemp.createTemp('setup_test_');
    addTearDown(() => dir.delete(recursive: true));
    final state = AppState(secretStore: MemorySecretStore());
    state.dataFileOverride = () async => File('${dir.path}/test.json');
    state.data.defaultLaunch = const LaunchSettings(loadOnDemand: false);
    final server = ServerConfig(
      id: 'test',
      name: 'PC',
      baseUrl: 'http://127.0.0.1:${http.port}',
      protocol: ServerProtocol.auto,
    );
    final failure = await state.refreshModels(server);
    expect(failure.statusCode, 401);
    expect(state.servers, isEmpty);
    server.apiKey = 'example';
    final result = await state.refreshModels(server);
    expect(server.effectiveProtocol, ServerProtocol.lmStudio);
    expect(result.models, hasLength(2));
    expect(
      state.prepareFirstChat(
        server,
        result.models.last.key,
        addServerProfile: true,
      ),
      isTrue,
    );
    state.completeSetup();
    await state.send('Hello');
    expect(requests, ['beta']);
    expect(state.activeChat!.messages.last.content, 'OK');
  });
}
