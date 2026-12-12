import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/secret_store.dart';

void main() {
  late HttpServer server;
  late Directory dir;
  var access = 'access-1';
  var refresh = 'refresh-1';

  setUp(() async {
    access = 'access-1';
    refresh = 'refresh-1';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    dir = await Directory.systemTemp.createTemp('lm_chat_relay_account_');
    server.listen((request) async {
      final path = request.uri.path;
      var body = <String, dynamic>{};
      if (request.method == 'POST' && request.headers.contentLength > 0) {
        body = jsonDecode(
          await utf8.decodeStream(request),
        ) as Map<String, dynamic>;
      }
      request.response.headers.contentType = ContentType.json;
      if (path == '/api/auth/login') {
        request.response.write(
          jsonEncode({
            'ok': true,
            'access_token': access,
            'refresh_token': refresh,
            'expires_in': 900,
            'user': {'id': 'u1', 'username': 'alice', 'role': 'user'},
          }),
        );
      } else if (path == '/api/auth/refresh') {
        if (body['refresh_token'] != refresh) {
          request.response.statusCode = 401;
          request.response.write(
            '{"ok":false,"error":"invalid refresh token"}',
          );
        } else {
          access = 'access-2';
          refresh = 'refresh-2';
          request.response.write(
            jsonEncode({
              'ok': true,
              'access_token': access,
              'refresh_token': refresh,
              'expires_in': 900,
              'user': {'id': 'u1', 'username': 'alice', 'role': 'user'},
            }),
          );
        }
      } else if (path == '/api/auth/devices') {
        if (request.headers.value('Authorization') != 'Bearer $access') {
          request.response.statusCode = 401;
          request.response.write('{"ok":false,"error":"unauthorized"}');
        } else {
          request.response.write(
            jsonEncode({
              'ok': true,
              'devices': [
                {
                  'id': 'pc-1',
                  'name': 'Home PC',
                  'online': true,
                  'local': {
                    'lmstudio': 'http://192.168.1.10:1234',
                    'bridge': 'http://192.168.1.10:1235',
                    'plugin': 'http://192.168.1.10:1236',
                  },
                  'e2e_public_key': 'key',
                  'agent_version': '0.3.0',
                },
              ],
            }),
          );
        }
      } else if (path == '/api/auth/logout') {
        request.response.write('{"ok":true}');
      } else {
        request.response.statusCode = 404;
        request.response.write('{"ok":false}');
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  test('adding an account creates mixed profiles from devices', () async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.dataFileOverride = () async =>
        File('${dir.path}${Platform.pathSeparator}lm_chat_data.json');

    final result = await state.addRelayAccount(
      url: 'http://127.0.0.1:${server.port}',
      username: 'alice',
      password: 'correct',
    );

    expect(result.ok, isTrue, reason: result.error);
    expect(result.devices, 1);
    expect(state.data.relayAccounts, hasLength(1));
    expect(state.servers, hasLength(1));
    final profile = state.servers.single;
    expect(profile.relayAccountId, result.account!.id);
    expect(profile.relayDevice, 'pc-1');
    expect(profile.relayToken, 'access-1');
    expect(profile.connectionMode, ServerConnectionMode.mixed);
    expect(profile.baseUrl, 'http://192.168.1.10:1234');
    expect(profile.bridgeUrl, 'http://192.168.1.10:1235');
    expect(profile.pluginUrl, 'http://192.168.1.10:1236');
    expect(profile.relayE2e, isTrue);
    expect(profile.relayPublicKey, 'key');

    final synced = await state.syncRelayAccount(result.account!);
    expect(synced.ok, isTrue, reason: synced.error);
    expect(profile.relayToken, 'access-2');
    expect(profile.name, 'Home PC');

    await state.removeRelayAccount(result.account!);
    expect(state.data.relayAccounts, isEmpty);
    expect(state.servers, isEmpty);
  });

  test('startup drops credentials of a link whose relay moved', () {
    final state = AppState();
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'acc-1',
        url: 'https://relay.example',
        username: 'alice',
      ),
    );
    state.data.servers.addAll([
      ServerConfig(
        id: 'good',
        name: 'Good',
        baseUrl: '192.168.1.5:1234',
        relayUrl: 'https://relay.example/',
        relayDevice: 'pc-1',
        relayToken: 'good-token',
        relayAccountId: 'acc-1',
        relayPublicKey: 'good-key',
        connectionMode: ServerConnectionMode.relay,
      ),
      ServerConfig(
        id: 'moved',
        name: 'Moved',
        baseUrl: '192.168.1.6:1234',
        relayUrl: 'https://evil.example',
        relayDevice: 'pc-2',
        relayToken: 'stolen-token',
        relayAccountId: 'acc-1',
        relayPublicKey: 'old-key',
        connectionMode: ServerConnectionMode.relay,
      ),
    ]);

    state.sanitizeRelayLinks();

    final good = state.data.servers.first;
    expect(good.relayToken, 'good-token');
    expect(good.relayAccountId, 'acc-1');
    final moved = state.data.servers.last;
    expect(moved.relayToken, isEmpty);
    expect(moved.relayAccountId, isEmpty);
    expect(moved.relayPublicKey, isEmpty);
    expect(moved.relayE2e, isFalse);
  });

  test('ensureRelayToken clears a link whose relay moved', () async {
    final state = AppState();
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'acc-1',
        url: 'https://relay.example',
        username: 'alice',
      ),
    );
    final server = ServerConfig(
      id: 'moved',
      name: 'Moved',
      baseUrl: '192.168.1.5:1234',
      relayUrl: 'https://evil.example',
      relayDevice: 'pc-1',
      relayToken: 'old-token',
      relayAccountId: 'acc-1',
      relayPublicKey: 'old-key',
      relayE2e: true,
      connectionMode: ServerConnectionMode.relay,
    );
    state.data.servers.add(server);

    final ok = await state.ensureRelayToken(server);

    expect(ok, isTrue);
    expect(server.relayToken, isEmpty);
    expect(server.relayAccountId, isEmpty);
    expect(server.relayPublicKey, isEmpty);
    expect(server.relayE2e, isFalse);
  });

  test('a refreshed token is never issued to another relay origin', () async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.dataFileOverride = () async =>
        File('${dir.path}${Platform.pathSeparator}lm_chat_data.json');

    final result = await state.addRelayAccount(
      url: 'http://127.0.0.1:${server.port}',
      username: 'alice',
      password: 'correct',
    );
    expect(result.ok, isTrue, reason: result.error);
    final profile = state.servers.single;
    expect(profile.relayToken, 'access-1');

    // Simulate a profile that kept the account id but moved the address and
    // device. The next account refresh must not deliver a fresh token there.
    profile.relayUrl = 'https://evil.example';
    profile.relayDevice = 'pc-evil';

    final synced = await state.syncRelayAccount(result.account!);
    expect(synced.ok, isTrue, reason: synced.error);
    expect(profile.relayToken, 'access-1');
    expect(state.data.servers, hasLength(2));
  });
}
