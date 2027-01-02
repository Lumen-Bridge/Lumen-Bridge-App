import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/export_options.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/chat_mode.dart';
import 'package:lm_chat/modes/mode_composer.dart';
import 'package:lm_chat/modes/rp/roleplay.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/markdown_view.dart';
import 'package:provider/provider.dart';

const nova = RpCard(
  name: 'Nova',
  description: 'cartographer',
  voice: 'brief',
  greeting: '*waves* Welcome!',
  example: 'Hello there',
);
const aria = RpCard(name: 'Aria', description: 'sailor', voice: 'calm');
const game = RpScene(
  roleCard: nova,
  personaCard: aria,
  scene: 'island',
  facts: ['blue key', 'storm'],
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppState state;
  setUp(() => state = AppState(secretStore: MemorySecretStore()));
  tearDown(() => state.dispose());
  ChatSession start(RpScene scene) {
    final chat = state.newChat();
    final mode = state.modes.bind(Roleplay.key, settings: scene.toJson());
    return state.applyMode(chat, mode)!;
  }

  test('library changes, deletion, branches and separate games never share scene state', () {
    final id = state.saveRpCard(nova);
    final first = start(game);
    final second = start(game);
    first.messages.add(ChatMessage(id: 'a', role: 'user', content: 'hi'));
    second.updateMode(
      state.modes.bind(
        Roleplay.key,
        settings: const RpScene(roleCard: nova, scene: 'home').toJson(),
      )!,
    );
    state.saveRpCard(const RpCard(name: 'other'), id: id);
    expect(Roleplay.read(first.mode)!.facts, game.facts);
    expect(Roleplay.read(second.mode)!.scene, 'home');
    state.deleteRpCard(id);
    expect(state.data.rpCards, isEmpty);
    expect(Roleplay.read(second.mode)!.roleCard.name, 'Nova');
    expect(Roleplay.read(second.mode)!.personaCard, isNull);
    final branch = state.createBranch(first, first.messages.first);
    expect(Roleplay.read(branch.mode)!.scene, 'island');
    final different = state.modes.bind(
      Roleplay.key,
      settings: const RpScene(roleCard: RpCard(name: 'New')).toJson(),
    );
    expect(state.applyMode(branch, different), isNull);
    expect(state.applyMode(branch, different, selection: {}), isNotNull);
    expect(Roleplay.read(branch.mode)!.roleCard.name, 'Nova');
    final personaChange = state.modes.bind(
      Roleplay.key,
      settings: const RpScene(
        roleCard: nova,
        personaCard: RpCard(name: 'Other'),
        scene: 'island',
      ).toJson(),
    );
    expect(state.requiresModeCopy(first, personaChange), isTrue);
    final sceneChange = state.modes.bind(
      Roleplay.key,
      settings: const RpScene(
        roleCard: nova,
        personaCard: aria,
        scene: 'harbour',
      ).toJson(),
    );
    expect(state.requiresModeCopy(first, sceneChange), isFalse);
  });
  test(
    'history persists library locally and transfers only a snapshot',
    () async {
      final dir = await Directory.systemTemp.createTemp('rp-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/data.json');
      state.saveRpCard(nova);
      state.saveRpCard(aria);
      state.saveRpCard(const RpCard(name: 'never shared'));
      final chat = start(game);
      chat.messages.add(ChatMessage(id: 'u', role: 'user', content: 'go'));
      final store = HistoryStore(secretStore: MemorySecretStore())
        ..dataFileOverride = () async => file;
      store.data = state.data;
      await store.saveNow();
      final loaded = HistoryStore(secretStore: MemorySecretStore())
        ..dataFileOverride = () async => file;
      await loaded.load();
      expect(loaded.data.rpCards, hasLength(3));
      expect(
        Roleplay.read(loaded.data.chats.single.mode)!.toJson(),
        game.toJson(),
      );
      final bundle = SyncBundle.fromData(
        state.data,
        deviceId: 'id',
        deviceName: 'peer',
      );
      expect(jsonEncode(bundle.toJson()), isNot(contains('never shared')));
      expect(
        jsonEncode(state.exportPayload()),
        isNot(contains('never shared')),
      );
      expect(
        jsonEncode(
          state.exportPayload(
            options: const ExportOptions(includeModes: false),
          ),
        ),
        isNot(contains('blue key')),
      );
      final restored = ChatSession.fromJson(
        SyncBundle.decode(bundle.encode()).chats.single,
      );
      expect(Roleplay.read(restored.mode)!.toJson(), game.toJson());
      expect(state.modeApproved(restored), isTrue);
      final fresh = AppState();
      addTearDown(fresh.dispose);
      expect(fresh.modeApproved(restored), isFalse);
    },
  );
  test('opening stays in system block and only examples are expendable', () {
    final chat = start(game)..maxTokens = 64;
    final pending = ChatMessage(id: 'u', role: 'user', content: '*runs*');
    ModeRequest build(int limit) => ModeComposer.prepare(
      chat: chat,
      mode: const Roleplay(),
      target: ChatMessage(id: 'a', role: 'assistant'),
      pending: pending,
      limit: limit,
    );
    final rows = build(4096).history;
    expect(rows.map((m) => m['role']), ['system', 'user']);
    final prompt = rows.first['content'] as String;
    for (final item in [
      'Nova',
      'cartographer',
      'brief',
      'Aria',
      'sailor',
      'calm',
      'island',
      'blue key',
      'storm',
      'Welcome!',
      'Hello there',
    ]) {
      expect(item.allMatches(prompt), hasLength(1), reason: item);
    }
    expect(prompt, contains('Персонаж игрока — «Aria».'));
    expect(rows.last['content'], '*runs*');
    final short = build(
      64 +
          8 +
          4 +
          estimateTokens(pending.content) +
          estimateTokens(const Roleplay().instructions(game.toJson())),
    );
    expect(short.history.first['content'], isNot(contains('Hello there')));
    expect(short.history.first['content'], contains('blue key'));
    expect(chat.messages, isEmpty);
  });
  test('prompt without a persona does not invent one', () {
    const solo = RpScene(roleCard: nova, scene: 'island');
    final prompt = const Roleplay().instructions(solo.toJson());
    expect(prompt, contains('«Nova»'));
    expect(prompt, contains('Персонаж игрока не описан'));
    expect(prompt, isNot(contains('Персонаж игрока —')));
    expect(prompt, isNot(contains('Aria')));
  });
  test('invalid snapshots cannot replace a scene or add arbitrary fields', () {
    final chat = start(game);
    for (final raw in [
      {'roleCard': <String, Object?>{}},
      {
        'personaCard': <String, Object?>{'name': ''},
      },
      {
        'facts': [42],
      },
      {'extra': true},
      {'scene': 'x' * 4001},
    ]) {
      final mode = state.modes.bind(
        Roleplay.key,
        settings: {...game.toJson(), ...raw},
      );
      expect(state.applyMode(chat, mode, selection: {}), isNull);
    }
    expect(Roleplay.read(chat.mode)!.toJson(), game.toJson());
  });
  test(
    'legacy schema v1 migrates explicitly in place and keeps persona text',
    () {
      final chat = state.newChat()..syncEnabled = false;
      final legacy = ModeBinding(
        id: Roleplay.key,
        version: '1.0.0',
        schemaVersion: 1,
        settings: {
          'card': nova.toJson(),
          'role': 'sailor',
          'scene': 'island',
          'facts': ['blue key'],
        },
      );
      chat.updateMode(legacy);
      chat.messages.add(ChatMessage(id: 'm', role: 'user', content: 'hi'));
      final view = Roleplay.read(chat.mode)!;
      expect(view.roleCard.name, 'Nova');
      expect(view.personaCard?.name, 'Персона');
      expect(view.personaCard?.description, 'sailor');
      expect(state.modes.resolve(chat.mode), isNull);
      expect(state.modeApproved(chat), isFalse);
      final migrated = state.modes.migrate(chat.mode!)!;
      expect(migrated.version, '2.0.0');
      expect(migrated.schemaVersion, 2);
      expect(
        Roleplay.read(migrated)!.toJson(),
        const RpScene(
          roleCard: nova,
          personaCard: RpCard(name: 'Персона', description: 'sailor'),
          scene: 'island',
          facts: ['blue key'],
        ).toJson(),
      );
      expect(chat.mode, same(legacy));
      state.activeChat = chat;
      expect(state.migrateMode(chat, migrated), same(chat));
      expect(chat.mode!.version, '2.0.0');
      expect(chat.messages, hasLength(1));
      expect(state.modeApproved(chat), isTrue);
    },
  );
  test('legacy scene without role text migrates without a persona', () {
    final legacy = ModeBinding(
      id: Roleplay.key,
      version: '1.0.0',
      schemaVersion: 1,
      settings: {
        'card': nova.toJson(),
        'role': '',
        'scene': 'island',
        'facts': <String>[],
      },
    );
    final migrated = state.modes.migrate(legacy)!;
    final scene = Roleplay.read(migrated)!;
    expect(scene.personaCard, isNull);
    expect(scene.roleCard.name, 'Nova');
  });
  for (final width in [340.0, 1100.0]) {
    testWidgets(
      'create role and persona, pin memory and open an RP game at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final chat = state.newChat()..model = 'demo';
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: state,
            child: MaterialApp(
              theme: buildTheme(
                width < 760 ? Brightness.dark : Brightness.light,
              ),
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pump();
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        Future<void> enter(String key, String text) async {
          final field = find.byKey(ValueKey('rp-$key'));
          await tester.ensureVisible(field);
          await tester.pumpAndSettle();
          await tester.enterText(field, text);
          await tester.pumpAndSettle();
        }

        await tap(find.byKey(const ValueKey('chat-mode')));
        await tap(find.text('Ролевая игра'));
        await tap(find.byKey(const ValueKey('rp-library')));
        await tap(find.text('Новый персонаж'));
        await enter('name', 'Nova');
        await enter('greeting', '*waves* Welcome!');
        await tap(find.text('Сохранить'));
        await tap(find.byKey(const ValueKey('rp-persona-pick')));
        await tap(find.text('Новая персона'));
        await enter('name', 'Aria');
        await enter('description', 'sailor');
        await tap(find.text('Сохранить'));
        await enter('scene', 'island');
        await enter('facts', 'blue key\nstorm');
        await tap(find.text('Применить'));
        expect(state.data.rpCards.values.map((card) => card.name).toSet(), {
          'Nova',
          'Aria',
        });
        expect(Roleplay.read(chat.mode)!.facts, game.facts);
        expect(Roleplay.read(chat.mode)!.roleCard.name, 'Nova');
        expect(Roleplay.read(chat.mode)!.personaCard?.name, 'Aria');
        expect(Roleplay.read(chat.mode)!.personaCard?.description, 'sailor');
        expect(find.byType(MarkdownView), findsOneWidget);
        expect(chat.messages, isEmpty);
        expect(state.modeTitle(chat), 'RP · Nova / Aria');
        await tap(find.byKey(const ValueKey('chat-mode')));
        await tap(find.text('Контекст сцены'));
        expect(find.text('system'), findsOneWidget);
        expect(
          find.textContaining('blue key', findRichText: true),
          findsWidgets,
        );
        await tap(find.text('Закрыть'));
        await enter('scene', 'port');
        await tap(find.text('Применить'));
        expect(state.data.chats, hasLength(1));
        expect(Roleplay.read(chat.mode)!.scene, 'port');
        state.cancelPendingSaveForTest();
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('roleplay can be started without a persona', (tester) async {
    tester.view.physicalSize = const Size(400, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final chat = state.newChat()..model = 'demo';
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.byKey(const ValueKey('chat-mode')));
    await tap(find.text('Ролевая игра'));
    await tap(find.byKey(const ValueKey('rp-library')));
    await tap(find.text('Новый персонаж'));
    final name = find.byKey(const ValueKey('rp-name'));
    await tester.ensureVisible(name);
    await tester.pumpAndSettle();
    await tester.enterText(name, 'Nova');
    await tester.pumpAndSettle();
    await tap(find.text('Сохранить'));
    final scene = find.byKey(const ValueKey('rp-scene'));
    await tester.scrollUntilVisible(
      scene,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(scene, 'island');
    await tester.pumpAndSettle();
    await tap(find.text('Применить'));
    expect(Roleplay.read(chat.mode)!.roleCard.name, 'Nova');
    expect(Roleplay.read(chat.mode)!.personaCard, isNull);
    expect(state.modeTitle(chat), 'RP · Nova');
    state.cancelPendingSaveForTest();
  });
}
