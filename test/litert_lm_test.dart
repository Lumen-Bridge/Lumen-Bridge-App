import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/litert_lm.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/welcome_screen.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/sync/merge.dart';
import 'package:lm_chat/theme.dart';
import 'package:provider/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final model = LocalModel('a' * 64, 'Example');
  late AppState state;
  setUp(() {
    state = AppState(
      generationClientFactory: () =>
          throw StateError('Unexpected network generation'),
    );
    state.data.backgroundGeneration = false;
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(LiteRtLm.channel, null);
    state.dispose();
  });

  Future<void> emit(String id, String text) async {
    await messenger.handlePlatformMessage(
      LiteRtLm.channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('chunk', {'id': id, 'text': text}),
      ),
      (_) {},
    );
  }

  test('model import streams, deduplicates by bytes and safely removes only the model', () async {
    final root = await Directory.systemTemp.createTemp('litert-test');
    addTearDown(() => root.delete(recursive: true));
    Future<LocalModel> load() => LocalModel.import(
      'Test.litertlm',
      Stream.fromIterable([
        [1, 2],
        [3],
      ]),
      root: root,
    );
    final item = await load();
    expect(item.name, 'Test');
    expect((await load()).key, item.key);
    expect((await LocalModel.installed(root: root)).single.name, 'Test');
    expect(await File('${root.path}/${item.key}.litertlm').readAsBytes(), [
      1,
      2,
      3,
    ]);
    await expectLater(
      LocalModel.import('empty.litertlm', const Stream.empty(), root: root),
      throwsFormatException,
    );
    await expectLater(
      LocalModel.import('bad.txt', const Stream.empty(), root: root),
      throwsFormatException,
    );
    await item.remove(root: root);
    expect(await root.list().toList(), isEmpty);
  });

  test('local generation works while disconnected and retains roles and visible history', () async {
    state.data.activeServerId = '';
    final chat = state.newChat(local: model)..systemPrompt = 'system';
    final requests = <Map>[];
    messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
      final args = call.arguments as Map;
      requests.add(args);
      await emit('wrong', 'ignored');
      await emit(args['id'], 'Hel');
      await emit(args['id'], 'lo');
      return null;
    });
    await state.send('first');
    expect(chat.messages.last.content, 'Hello');
    await state.send('second');
    expect(requests.last['key'], model.key);
    expect(requests.last['history'], [
      {'role': 'system', 'content': 'system'},
      {'role': 'user', 'content': 'first'},
      {'role': 'assistant', 'content': 'Hello'},
      {'role': 'user', 'content': 'second'},
    ]);
    expect(state.sending, isFalse);
    await state.regenerate();
    expect(requests.length, 3);
    expect(chat.messages.last.content, 'Hello');
  });

  test(
    'missing model fails locally without retry or remote fallback',
    () async {
      state.data.servers.add(
        ServerConfig(id: 'r', name: 'remote', baseUrl: 'https://example.org'),
      );
      final chat = state.newChat(local: model);
      var attempts = 0;
      messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
        attempts++;
        throw PlatformException(code: 'missing');
      });
      await state.send('private');
      expect(attempts, 1);
      expect(chat.messages.last.error, contains('Импортируйте'));
      expect(state.sending, isFalse);
      expect(state.activeServer?.id, 'r');
    },
  );

  test('cancel keeps partial response and releases the local slot', () async {
    final chat = state.newChat(local: model);
    final ready = Completer<void>();
    final done = Completer<void>();
    String? id;
    messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
      if (call.method == 'cancel') {
        expect(call.arguments, id);
        done.complete();
      } else {
        id = call.arguments['id'];
        await emit(id!, 'part');
        ready.complete();
        await done.future;
      }
      return null;
    });
    final sending = state.send('one');
    await ready.future;
    await Future<void>.delayed(Duration.zero);
    expect(chat.messages.last.content, 'part');
    final second = state.newChat(local: model);
    await state.send('two');
    expect(second.messages.last.error, contains('занята'));
    state.selectChat(chat);
    state.stop();
    await sending;
    expect(chat.messages.last.content, 'part');
    expect(state.sending, isFalse);
  });

  test('local chats keep their source through branching, JSON and sync with a remote default', () {
    final chat = state.newChat(local: model);
    chat.messages.add(ChatMessage(id: 'u', role: 'user', content: 'hello'));
    expect(
      state.createBranch(chat, chat.messages.first).serverId,
      chat.serverId,
    );
    expect(ChatSession.fromJson(chat.toJson()).isLiteRt, isTrue);
    final target = AppData(
      servers: [
        ServerConfig(id: 'r', name: 'remote', baseUrl: 'https://example.org'),
      ],
      activeServerId: 'r',
    );
    mergeSyncBundle(
      data: target,
      remote: SyncBundle.fromData(
        state.data,
        deviceId: 'one',
        deviceName: 'one',
      ),
      localDeviceId: 'two',
    );
    expect(target.chats.every((c) => c.serverId == chat.serverId), isTrue);
    expect(target.chats, isNotEmpty);
    expect(target.activeServerId, 'r');
  });

  test('import cannot rebind a local chat to the current server', () {
    state.data.servers.add(
      ServerConfig(id: 'r', name: 'remote', baseUrl: 'https://example.org'),
    );
    state.data.activeServerId = 'r';
    final source = ChatSession(
      id: 'import',
      title: 'Local',
      serverId: '${ChatSession.localPrefix}${model.key}',
      model: model.name,
      messages: [ChatMessage(id: 'msg', role: 'user', content: 'hello')],
    );
    state.importHistoryJson(jsonEncode(source.toJson()));
    final chat = state.data.chats.single;
    expect(chat.serverId, source.serverId);
    expect(state.remoteForChat(chat), isNull);
    expect(state.activeServer?.id, 'r');
    state.changeLocalModel(chat, LocalModel('b' * 64, 'Other'));
    expect(chat.model, 'Other');
    expect(chat.messages.single.content, 'hello');
    expect(state.openNewChat()?.serverId, 'r');
  });

  test('unsupported images leave local history unchanged', () async {
    final chat = state.newChat(local: model);
    await state.send(
      'photo',
      attachments: const [
        ChatAttachment(id: 'a', mimeType: 'image/png', data: 'AA=='),
      ],
    );
    expect(chat.messages, isEmpty);
    expect(state.statusMessage, contains('только текст'));
  });

  testWidgets('Android setup and local chat identify the offline source', (
    tester,
  ) async {
    Future<void> mount(Widget home) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(theme: buildTheme(Brightness.dark), home: home),
        ),
      );
      await tester.pumpAndSettle();
    }

    await mount(const WelcomeScreen());
    expect(find.text('LiteRT-LM'), findsOneWidget);
    state.newChat(local: model);
    await mount(const HomeScreen());
    expect(find.textContaining('LiteRT-LM · CPU'), findsWidgets);
    expect(find.text('Подключить источник'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
    'desktop setup keeps existing providers without the Android picker',
    (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            home: const WelcomeScreen(),
          ),
        ),
      );
      expect(find.text('LiteRT-LM'), findsNothing);
      expect(find.text('LM Studio или colibri'), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );
}
