import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/history_store.dart';
import 'package:lm_chat/inference/contracts.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/json_mode.dart';
import 'package:lm_chat/modes/mode_composer.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/sync/bundle.dart';
import 'package:lm_chat/widgets/package_manager.dart';
import 'package:provider/provider.dart';

void main() {
  final raw = File('docs/modes/interviewer.lumen-mode.json').readAsStringSync();
  JsonMode parse(String text) => JsonMode.parse(utf8.encode(text));
  final first = parse(raw);
  final second = parse(
    File('docs/modes/interviewer-update.lumen-mode.json').readAsStringSync(),
  );
  late AppState state;
  late ChatSession chat;
  setUp(() {
    state = AppState();
    chat = ChatSession(id: '1', serverId: 'pc', model: 'test');
    state.data.chats.add(chat);
    state.activeChat = chat;
  });
  tearDown(() => state.dispose());

  test('examples, defaults, export, one-pass expansion and size limits', () {
    final editor = parse(
      File('docs/modes/editor.lumen-mode.json').readAsStringSync(),
    );
    expect(parse(editor.source).source, editor.source);
    expect(editor.fields.first.fallback, 'широкая аудитория');
    expect(
      first.instructions(first.snapshot({'topic': '{{topic}}'}).settings),
      first.template,
    );
    for (final value in ['  ', 'a' * 121]) {
      expect(
        () => first.instructions(first.snapshot({'topic': value}).settings),
        throwsFormatException,
      );
    }
    final many = parse(raw.replaceFirst('{{topic}}', '{{topic}}' * 800));
    expect(
      () => many.instructions(many.snapshot({'topic': 'a' * 120}).settings),
      throwsFormatException,
    );
  });

  test('damaged or active packages cannot replace installation', () {
    state.installPackage(first, previous: null);
    final obj = jsonDecode(raw) as Map;
    for (final bad in [
      '',
      '[]',
      '[' * 10000,
      ' ' * JsonMode.maxBytes + raw,
      raw.replaceFirst('"topic",', r'"topic", "\u0069d":"topic",'),
      raw.replaceFirst('1,', '2,'),
      raw.replaceFirst('example.', 'builtin.'),
      raw.replaceFirst('{{topic}}', '{{missing}}'),
      raw.replaceFirst('Проведи', '<script>'),
      raw.replaceFirst('"text"', '"html"'),
      for (final key in ['tools', 'script', 'url', 'provider'])
        jsonEncode({...obj, key: true}),
      jsonEncode({...obj, 'fields': List.filled(2, obj['fields'][0])}),
      jsonEncode({
        ...obj,
        'fields': [
          for (int i = 0; i < 33; i++)
            {...obj['fields'][0] as Map, 'id': 'topic$i'},
        ],
        'instructions': 'fixed',
      }),
      jsonEncode({...obj, 'quickReplies': List.filled(17, 'hi')}),
    ]) {
      expect(() => parse(bad), throwsFormatException);
    }
    expect(state.installedPackage(first.id), same(first));
  });

  test('pinned template survives upgrade, restart and removal without inheriting consent', () {
    expect(state.installPackage(first, previous: null), isTrue);
    final old = first.snapshot({'topic': 'Dart'});
    expect(state.applyMode(chat, old), chat);
    expect(state.installPackage(second, previous: null), isFalse);
    expect(state.installPackage(second, previous: first), isTrue);
    expect(state.installPackage(first, previous: second), isFalse);
    final upgraded = state.modes.bind(first.id, settings: {'topic': 'Dart'})!;
    expect(second.instructions(upgraded.settings), contains('начальный'));
    expect(state.modes.resolve(upgraded), same(second));
    expect(state.modes.resolve(old), isNot(same(second)));
    expect(state.modes.resolve(old), same(first));
    expect(state.modeApproved(chat), isTrue);
    expect(
      state.requiresModeCopy(
        chat,
        second.snapshot({'topic': 'Dart', 'level': 'advanced'}),
      ),
      isTrue,
    );
    final restored = AppData.fromJson(
      jsonDecode(jsonEncode(state.data.toJson())),
    );
    expect(restored.packages.map((m) => m.source), [
      first.source,
      second.source,
    ]);
    final other = AppState();
    addTearDown(other.dispose);
    other.data.packages = restored.packages;
    expect(other.modes.resolve(restored.chats.single.mode)?.version, '1.0.0');
    expect(other.modeApproved(restored.chats.single), isFalse);
    final forged = parse(raw.replaceFirst('Проведи', 'Начни'));
    expect(state.modes.resolve(forged.snapshot({'topic': 'Dart'})), isNull);
    final request = ModeComposer.prepare(
      chat: chat,
      mode: state.modes.resolve(old)!,
      target: ChatMessage(id: 'a', role: 'assistant'),
      pending: ChatMessage(id: 'u', role: 'user', content: 'hi'),
    );
    expect(
      request.history.first['content'],
      contains('Проведи интервью по теме Dart'),
    );
    expect(
      GenerationRequest(
        chat: chat,
        source: chat.source,
        history: request.history,
      ).allowTools,
      isFalse,
    );
    expect(state.removePackage(second), isTrue);
    expect(chat.mode!.fingerprint, old.fingerprint);
    expect(state.modes.resolve(old), isNull);
    expect(state.installPackage(first, previous: null), isTrue);
    expect(state.modeApproved(chat), isFalse);
    expect(state.modes.resolve(old), first);
  });

  test('disk keeps installed versions while sync transfers only the active snapshot', () async {
    final directory = await Directory.systemTemp.createTemp('json_mode_test');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/history.json');
    HistoryStore store() =>
        HistoryStore(secretStore: MemorySecretStore())
          ..dataFileOverride = () async => file;
    final storage = store();
    await storage.load();
    final binding = first.snapshot({'topic': 'mobile'});
    storage.data.packages = [first, second];
    storage.data.chats.add(
      ChatSession(
        id: 'example',
        serverId: 'litert-lm:weights',
        mode: binding,
        messages: [ChatMessage(id: 'a', role: 'user', content: 'hi')],
      ),
    );
    await storage.saveNow();
    final restored = store();
    await restored.load();
    expect(restored.data.packages.map((m) => m.version), ['1.0.0', '1.1.0']);
    final bundle = SyncBundle.fromData(
      restored.data,
      deviceId: 'here',
      deviceName: 'here',
    );
    final incoming = SyncBundle.decode(bundle.encode());
    final copy = ChatSession.fromJson(incoming.chats.single);
    expect(copy.mode!.fingerprint, binding.fingerprint);
    expect(jsonEncode(incoming.chats), isNot(contains('1.1.0')));
    expect(state.modes.resolve(copy.mode), isNull);
    state.installPackage(first, previous: null);
    expect(state.modes.resolve(copy.mode), first);
    expect(state.modeApproved(copy), isFalse);
  });

  testWidgets('remove on a narrow phone preserves history', (tester) async {
    tester.view.physicalSize = const Size(340, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    state.installPackage(first, previous: null);
    final binding = state.modes.bind(first.id, settings: {'topic': 'Dart'})!;
    state.applyMode(chat, binding);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PackageManager(state: state)),
      ),
    );
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(state.modes.resolve(binding), isNull);
    expect(chat.mode, binding);
    state.cancelPendingSaveForTest();
  });

  testWidgets('review, form, draft only, cancel update', (tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(HomeScreen));
    final install = reviewPackage(context, state, first);
    await tester.pumpAndSettle();
    expect(state.data.packages, isEmpty);
    await tester.tap(find.text('Установить'));
    await install;
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('chat-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('JSON v1.0.0'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Dart');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Применить'));
    await tester.pumpAndSettle();
    expect(state.modeApproved(chat), isTrue);
    await tester.enterText(find.byType(TextField).last, 'draft');
    await tester.tap(find.text('Дай подсказку', findRichText: true));
    await tester.pumpAndSettle();
    expect(find.text('draft\nДай подсказку'), findsOneWidget);
    expect(chat.messages, isEmpty);
    final update = reviewPackage(context, state, second);
    await tester.pumpAndSettle();
    expect(find.textContaining('− Проведи', findRichText: true), findsWidgets);
    await tester.tap(find.text('Отмена'));
    await update;
    await tester.pumpAndSettle();
    expect(state.installedPackage(first.id), first);
    state.cancelPendingSaveForTest();
  });
}
