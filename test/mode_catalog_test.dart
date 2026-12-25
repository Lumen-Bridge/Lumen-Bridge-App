import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/json_mode.dart';
import 'package:lm_chat/modes/mode_catalog.dart';
import 'package:lm_chat/widgets/package_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = File('docs/modes/pack/adventure.lumen-mode.json')
      .readAsStringSync();
  final first = JsonMode.parse(utf8.encode(source));
  String version(String v) => source.replaceFirst('1.0.0', v);

  test(
    'bad responses keep local package, including wrong IDs and downgrades',
    () async {
      for (final body in [
        'bad',
        version('0.9.9'),
        version('1.0.1').replaceFirst('lumen.adventure', 'lumen.other'),
        'x' * (JsonMode.maxBytes + 1),
      ]) {
        final result = await ModeCatalog.refresh(
          [first],
          client: MockClient(
            (_) async => http.Response.bytes(utf8.encode(body), 200),
          ),
        );
        expect(result.packages.single, same(first));
        expect(result.failed, body == version('0.9.9') ? 0 : 1);
      }
    },
  );

  testWidgets('catalog accessible from package manager offline', (
    tester,
  ) async {
    final state = AppState();
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PackageManager(state: state)),
      ),
    );
    await tester.tap(find.text('Каталог плагинов'));
    await tester.pumpAndSettle();
    expect((await ModeCatalog.bundled()).length, 6);
    expect(find.text("Мастер приключений"), findsOneWidget);
    expect(state.data.packages, isEmpty);
  });

  testWidgets(
    'phone installs, reviews partial refresh, updates and removes without losing chat',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      addTearDown(state.dispose);
      final chat = ChatSession(id: '1', serverId: 'local', model: 'test');
      state.data.chats.add(chat);
      state.activeChat = chat;
      int requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.url.host, 'raw.githubusercontent.com');
        expect(request.url.query, isEmpty);
        if (request.url.path.endsWith('/adventure.lumen-mode.json')) {
          return http.Response.bytes(utf8.encode(version('1.1.0')), 200);
        }
        return http.Response('', 503);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: PackageCatalog(state: state, client: client),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tester.enterText(find.byType(TextField), 'ПРИКЛЮЧ');
      await tester.pumpAndSettle();
      expect(find.text('Детектив'), findsNothing);
      await tap('Установить');
      expect(state.data.packages, isEmpty);
      await tap('Установить');
      expect(requests, 0);
      final old = state.installedPackage(first.id)!;
      final pinned = old.snapshot({
        for (final f in old.fields) f.id: f.fallback,
      });
      state.applyMode(chat, pinned);
      chat.messages.add(ChatMessage(id: 'a', role: 'user', content: 'hello'));
      await tap('Проверить обновления');
      expect(requests, 6);
      expect(state.installedPackage(first.id), same(old));
      await tap('Обновления');
      await tap('Обновить режим');
      await tap('Отмена');
      expect(state.installedPackage(first.id), same(old));
      await tap('Обновить режим');
      await tap('Обновить режим');
      expect(state.installedPackage(first.id)!.version, '1.1.0');
      expect(state.modes.resolve(chat.mode), same(old));
      await tap('Установленные');
      await tap('Удалить');
      await tap('Удалить');
      expect(state.installedPackage(first.id), isNull);
      expect(chat.messages.single.content, 'hello');
      expect(chat.mode, pinned);
      state.cancelPendingSaveForTest();
    },
  );
}
