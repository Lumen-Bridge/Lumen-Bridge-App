import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/welcome_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/connection_status.dart';
import 'package:lm_chat/widgets/message_bubble.dart';
import 'package:lm_chat/widgets/model_picker.dart';
import 'package:provider/provider.dart';

class _DelayedCatalog extends AppState {
  final first = Completer<ModelFetchResult>();

  @override
  Future<ModelFetchResult> refreshModels(ServerConfig server) async {
    if (server.id == 'a') return first.future;
    return ModelFetchResult(
      models: const [LmModelInfo(key: 'b1', displayName: 'Beta')],
    );
  }
}

void main() {
  test('connection labels respect the active route on a mixed profile', () {
    final server = ServerConfig(
      id: 'a',
      name: 'PC',
      baseUrl: 'localhost',
      relayUrl: 'https://relay.example',
      relayDevice: 'pc',
    );
    expect(sourceLabel(server), 'PC · Relay');
    server.relayActive = false;
    expect(sourceLabel(server), 'PC · LM Studio');
    server.protocol = ServerProtocol.anthropic;
    expect(sourceLabel(server), 'PC · Anthropic');
  });

  testWidgets('a slow previous source cannot replace the selected catalog', (
    tester,
  ) async {
    final state = _DelayedCatalog();
    addTearDown(state.dispose);
    for (final id in ['a', 'b']) {
      state.data.servers.add(
        ServerConfig(id: id, name: id, baseUrl: 'localhost'),
      );
    }
    final chat = ChatSession(id: 'chat', serverId: 'a', model: 'a1');
    state.data.chats.add(chat);
    state.activeChat = chat;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showModelPicker(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('b'));
    await tester.pumpAndSettle();
    state.first.complete(
      ModelFetchResult(
        models: const [LmModelInfo(key: 'a1', displayName: 'Alpha')],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsNothing);
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(chat.serverId, 'b');
    expect(chat.model, 'b1');
  });
  testWidgets(
    'local setup keeps the address when going back and allows skipping',
    (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const WelcomeScreen(),
          ),
        ),
      );
      await tester.tap(find.text('LM Studio или colibri'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'localhost:1234');
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('LM Studio или colibri'));
      await tester.pumpAndSettle();
      expect(find.text('localhost:1234'), findsOneWidget);
      await tester.ensureVisible(find.text('Настроить позже'));
      await tester.tap(find.text('Настроить позже'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      expect(state.data.setupDone, isTrue);
      expect(state.servers, isEmpty);
    },
  );
  for (final brightness in Brightness.values) {
    testWidgets(
      'partial output remains visible during reconnect in $brightness',
      (tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final message =
            ChatMessage(
                id: 'a',
                role: 'assistant',
                content: 'Ответ ' * 100,
                model: 'Qwen',
              )
              ..streaming = true
              ..status = 'Восстанавливаем соединение…';
        await tester.pumpWidget(
          MaterialApp(
            theme: buildTheme(brightness),
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 780),
                  textScaler: TextScaler.linear(1.3),
                ),
                child: SingleChildScrollView(
                  child: MessageBubble(message: message),
                ),
              ),
            ),
          ),
        );
        expect(find.textContaining('Ответ'), findsOneWidget);
        expect(find.text('Восстанавливаем соединение…'), findsOneWidget);
        expect(find.text('Продолжить'), findsNothing);
      },
    );
  }

  testWidgets('empty chat with long source and model fits at 130 percent', (
    tester,
  ) async {
    final state = AppState();
    addTearDown(state.dispose);
    final server = ServerConfig(
      id: 's',
      name: 'A' * 80,
      baseUrl: 'https://${'a' * 48}.example',
    );
    state.data.servers.add(server);
    state.data.activeServerId = 's';
    final chat = ChatSession(
      id: 'chat',
      serverId: 's',
      model: 'long-model-' * 12,
    );
    state.data.chats.add(chat);
    state.activeChat = chat;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final width in [360.0, 412.0, 959.0, 960.0, 1440.0]) {
      tester.view.physicalSize = Size(width, 820);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Отправить'), findsOneWidget);
    }
  });
}
