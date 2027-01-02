import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/litert_lm.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/rp/roleplay.dart';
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
    messenger.setMockMethodCallHandler(ModelStore.channel, null);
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

  test(
    'RP sends one opening, updated memory and raw actions on device',
    () async {
      final chat = state.newChat(local: model);
      const card = RpCard(name: 'El', greeting: '*smiles* Welcome');
      void configure(String fact) {
        final binding = state.modes.bind(
          Roleplay.key,
          settings: RpScene(
            roleCard: card,
            personaCard: const RpCard(name: 'Pilot', description: 'pilot'),
            scene: 'moon',
            facts: [fact],
          ).toJson(),
        );
        expect(state.applyMode(chat, binding), same(chat));
      }

      configure('initial fact');
      final requests = <List>[];
      messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
        final args = call.arguments as Map;
        requests.add(args['history'] as List);
        await emit(args['id'], '*waves*');
        return null;
      });
      await state.send('*enters*');
      configure('changed fact');
      await state.send('hello');
      await state.regenerate();
      expect(requests, hasLength(3));
      for (final rows in requests) {
        expect(rows.first['role'], 'system');
        expect(
          'Welcome'.allMatches(rows.first['content'] as String),
          hasLength(1),
        );
        expect(rows[1], {'role': 'user', 'content': '*enters*'});
      }
      expect(requests.first.first['content'], contains('initial fact'));
      expect(requests.last.first['content'], contains('changed fact'));
      expect(requests.last.first['content'], isNot(contains('initial fact')));
      expect(chat.messages, hasLength(4));
      expect(chat.messages.last.content, '*waves*');
      expect(chat.systemPrompt, isEmpty);
    },
  );

  // The actual filesystem and stream tests now run in ModelStoreTest.kt.
  test(
    'model channel tracks only the current import and exposes no paths',
    () async {
      final events = <int>[];
      final uri = Uri.parse('content://documents/model');
      var removed = false;
      messenger.setMockMethodCallHandler(ModelStore.channel, (call) async {
        switch (call.method) {
          case 'import':
            expect(call.arguments['uri'], uri.toString());
            expect(call.arguments['bytes'], 100);
            for (final id in ['stale', call.arguments['id']]) {
              await messenger.handlePlatformMessage(
                ModelStore.channel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('progress', {'id': id, 'bytes': 45}),
                ),
                (_) {},
              );
            }
            return model.key;
          case 'list':
            return [
              {'key': model.key, 'name': model.name, 'bytes': 100},
            ];
          case 'remove':
            expect(call.arguments, model.key);
            removed = true;
            return null;
          default:
            fail(call.method);
        }
      });
      final key = await ModelStore.import(
        name: 'Test.litertlm',
        uri: uri,
        size: 100,
        onProgress: events.add,
      );
      expect(events, [45, 100]);
      final item = (await ModelStore.installed()).single;
      expect(item.key, key);
      expect(item.bytes, 100);
      final chat = state.newChat(local: item);
      expect(jsonEncode(chat.toJson()), isNot(contains(uri.toString())));
      await ModelStore.remove(key);
      expect(removed, isTrue);
      expect(state.data.chats.single, chat);
      await expectLater(ModelStore.remove('../bad'), throwsFormatException);
    },
  );

  test('failed import can retry without changing history', () async {
    final chat = state.newChat(local: model);
    chat.messages.add(ChatMessage(id: 'a', role: 'user', content: 'text'));
    var calls = 0;
    messenger.setMockMethodCallHandler(ModelStore.channel, (call) async {
      if (++calls == 1) throw PlatformException(code: 'space');
      return model.key;
    });
    Future<String> load() => ModelStore.import(
      name: 'Test.litertlm',
      uri: Uri.parse('content://doc/test'),
      size: null,
      onProgress: (_) {},
    );
    await expectLater(load(), throwsA(isA<PlatformException>()));
    expect(await load(), model.key);
    expect(chat.messages.single.content, 'text');
  });

  test(
    'GPU fallback produces a single reply with a notice and no server call',
    () async {
      final chat = state.newChat(local: model);
      state.setLiteRtMode(LiteRtMode.gpu);
      var calls = 0;
      messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
        calls++;
        expect(call.arguments['backend'], 'gpu');
        final id = call.arguments['id'] as String;
        await messenger.handlePlatformMessage(
          LiteRtLm.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('fallback', {'id': id}),
          ),
          (_) {},
        );
        await emit(id, 'result');
        return null;
      });
      await state.send('hello');
      expect(calls, 1);
      expect(chat.messages, hasLength(2));
      expect(chat.messages.last.content, 'result');
      expect(chat.messages.last.notice, contains('CPU'));
      expect(AppData.fromJson(state.data.toJson()).liteRtMode, LiteRtMode.gpu);
      expect(chat.toJson().containsKey('liteRtMode'), isFalse);
    },
  );

  test(
    'disabled mode keeps local history unchanged and can be reversed',
    () async {
      final chat = state.newChat(local: model);
      chat.messages.addAll([
        ChatMessage(id: 'u', role: 'user', content: 'hi'),
        ChatMessage(id: 'a', role: 'assistant', content: 'hello'),
      ]);
      final before = jsonEncode(chat.toJson());
      var calls = 0;
      messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
        calls++;
        await emit(call.arguments['id'], 'next');
        return null;
      });
      state.setLiteRtMode(LiteRtMode.disabled);
      expect(
        AppData.fromJson(state.data.toJson()).liteRtMode,
        LiteRtMode.disabled,
      );
      expect(
        state.canRegenerateEdit(chat, chat.messages.first, 'edited'),
        isFalse,
      );
      await state.send('new');
      await state.regenerate();
      await state.continueGeneration();
      expect(calls, 0);
      expect(jsonEncode(chat.toJson()), before);
      expect(state.remoteForChat(chat), isNull);
      state.setLiteRtMode(LiteRtMode.cpu);
      await state.send('new');
      expect(calls, 1);
      expect(chat.messages.last.content, 'next');
    },
  );

  test(
    'mode context reaches LiteRT once and continuation ends in user',
    () async {
      final chat = state.newChat(local: model);
      chat.updateMode(
        state.modes.bind('builtin.interviewer', settings: {'topic': 'Dart'})!,
      );
      state.approveMode(chat);
      final calls = <List>[];
      messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
        final args = call.arguments as Map;
        calls.add(args['history'] as List);
        await emit(args['id'], 'Hello');
        return null;
      });
      await state.send('start');
      await state.regenerate();
      await state.continueGeneration();
      expect(calls, hasLength(3));
      for (final rows in calls) {
        expect(rows.where((row) => row['role'] == 'system'), hasLength(1));
        expect(rows.first['content'], contains('Dart'));
        expect(rows.last['role'], 'user');
      }
      expect(chat.messages, hasLength(2));
      expect(chat.systemPrompt, isEmpty);
    },
  );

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
    expect(requests.last['backend'], 'cpu');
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

  test('mode fallback and cancellation keep one partial answer and lock settings', () async {
    final chat = state.newChat(local: model);
    final mode = state.modes.bind(
      'builtin.interviewer',
      settings: {'topic': 'Dart'},
    )!;
    state.applyMode(chat, mode);
    state.setLiteRtMode(LiteRtMode.gpu);
    final ready = Completer<void>();
    final done = Completer<void>();
    var starts = 0;
    messenger.setMockMethodCallHandler(LiteRtLm.channel, (call) async {
      if (call.method == 'cancel') {
        done.complete();
      } else {
        starts++;
        final id = call.arguments['id'] as String;
        await messenger.handlePlatformMessage(
          LiteRtLm.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('fallback', {'id': id}),
          ),
          (_) {},
        );
        await emit(id, 'part');
        ready.complete();
        await done.future;
      }
      return null;
    });
    final sending = state.send('start');
    await ready.future.timeout(const Duration(seconds: 5));
    // The method channel acknowledges delivery before the stream listener runs.
    await Future<void>.delayed(Duration.zero);
    expect(chat.messages.last.content, 'part');
    expect(state.applyMode(chat, null, selection: {}), isNull);
    state.stop();
    await sending;
    expect(starts, 1);
    expect(chat.messages, hasLength(2));
    expect(chat.messages.last.content, 'part');
    expect(chat.mode, same(mode));
  });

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
    expect(ModelStore.activeKey.value, model.key);
    await expectLater(
      ModelStore.remove(model.key),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'busy')),
    );
    final second = state.newChat(local: model);
    await state.send('two');
    expect(second.messages.last.error, contains('занята'));
    state.selectChat(chat);
    state.stop();
    await sending;
    await Future<void>.delayed(Duration.zero);
    expect(ModelStore.activeKey.value, isNull);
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
