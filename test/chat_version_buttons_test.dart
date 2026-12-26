import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:provider/provider.dart';

class _FakeClient extends LmClient {
  int calls = 0;
  final gate = Completer<void>();

  @override
  Stream<ChatChunk> streamChat({
    required ServerConfig server,
    required String model,
    required List<Map<String, dynamic>> messages,
    required double temperature,
    required double topP,
    int topK = 0,
    double repeatPenalty = 1.0,
    required int maxTokens,
    ResponseFormat? format,
    int? ttlSeconds,
  }) async* {
    calls++;
    // Same length, no intermediate frame between starting and finishing.
    yield ChatChunk('ответ $calls', '');
    if (calls == 3) await gate.future;
  }
}

void main() {
  for (final width in [360.0, 1280.0]) {
    testWidgets(
      'instant retry and switching an earlier answer at width $width',
      (t) async {
        addTearDown(t.view.reset);
        await (FontLoader(
          'Inter',
        )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 800);
        final client = _FakeClient();
        final state = AppState(generationClientFactory: () => client);
        addTearDown(state.dispose);
        final config = ServerConfig(
          id: 'server',
          name: 'PC',
          baseUrl: 'https://server.example',
        );
        final chat = ChatSession(
          id: 'chat',
          serverId: config.id,
          model: 'model',
          launch: const LaunchSettings(loadOnDemand: false),
        );
        state.data.servers.add(config);
        state.data.activeServerId = config.id;
        state.data.chats.add(chat);
        state.activeChat = chat;
        await t.pumpWidget(
          ChangeNotifierProvider<AppState>.value(
            value: state,
            child: MaterialApp(
              theme: buildTheme(Brightness.dark, fontFamily: 'Inter'),
              home: const HomeScreen(),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> tip(String label) async {
          await t.tap(find.byTooltip(label).hitTestable().last);
          for (var i = 0; i < 8; i++) {
            await t.pump(const Duration(milliseconds: 100));
          }
        }

        await tip('Отправить');
        expect(client.calls, 0);
        await t.enterText(find.byType(TextField).last, 'Вопрос');
        await tip('Отправить');
        expect(chat.messages.first.content, 'Вопрос');
        expect(chat.messages.last.content, 'ответ 1');
        await tip('Сгенерировать заново');
        expect(chat.messages.last.content, 'ответ 2');
        await t.pumpAndSettle();
        expect(find.text('Вариант 2 из 2'), findsOneWidget);
        await tip('Предыдущий вариант');
        expect(chat.messages.last.displayContent, 'ответ 1');
        expect(find.text('Вариант 1 из 2 — старый'), findsOneWidget);
        await tip('Следующий вариант');
        expect(chat.messages.last.displayContent, 'ответ 2');

        await t.enterText(find.byType(TextField).last, 'Следующий');
        await tip('Отправить');
        expect(state.isGenerating(chat), isTrue);
        await tip('Остановить');
        client.gate.complete();
        await t.pumpAndSettle();
        expect(state.isGenerating(chat), isFalse);

        await tip('Предыдущий вариант');
        expect(chat.messages[1].displayContent, 'ответ 1');
        expect(find.text('Вариант 1 из 2 — старый'), findsOneWidget);
        await tip('Следующий вариант');
        expect(find.text('Вариант 2 из 2'), findsOneWidget);
        await tip('Создать ветку');
        expect(state.activeChat!.parentChatId, chat.id);
        await t.pump(const Duration(seconds: 5));
      },
    );
  }
}
