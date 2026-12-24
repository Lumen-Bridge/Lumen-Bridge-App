import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/settings_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:provider/provider.dart';

void main() {
  late AppState state;
  late ChatSession chat;
  setUp(() {
    state = AppState();
    chat = ChatSession(id: '1', serverId: 'pc', model: 'test');
    state.data.chats.add(chat);
    state.activeChat = chat;
  });
  tearDown(() => state.dispose());
  test('changing mode preserves source and only copies selected messages', () {
    chat.serverId = 'litert-lm:weights';
    chat.messages.addAll([
      ChatMessage(id: 'a', role: 'user', content: 'hi'),
      ChatMessage(id: 'b', role: 'assistant', content: 'hello'),
    ]);
    final mode = state.modes.bind(
      'builtin.interviewer',
      settings: {'topic': 'Dart'},
    )!;
    expect(state.applyMode(chat, mode), isNull);
    chat.messages.last.streaming = true;
    expect(state.applyMode(chat, mode, selection: {'a'}), isNull);
    chat.messages.last.streaming = false;
    final copy = state.applyMode(chat, mode, selection: {'a'})!;
    expect(copy.messages.single.id, 'a');
    expect(copy.syncEnabled, isFalse);
    expect(copy.source, chat.source);
    expect(chat.mode, isNull);
    copy.messages.single.content = 'changed';
    expect(chat.messages.first.content, 'hi');
    state.setModesEnabled(false);
    expect(state.modeApproved(copy), isFalse);
    expect(copy.mode, isNotNull);
    state.setModesEnabled(true);
    expect(state.modeApproved(copy), isTrue);
  });
  for (final width in [340.0, 1100.0]) {
    for (final brightness in Brightness.values) {
      testWidgets('review, apply and copy on $width $brightness', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        state.data.servers.add(
          ServerConfig(
            id: 'pc',
            name: 'Server',
            baseUrl: 'https://example.org',
          ),
        );
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: state,
            child: MaterialApp(
              theme: buildTheme(brightness),
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pump();
        Future<void> open() async {
          await tester.tap(find.byKey(const ValueKey('chat-mode')));
          await tester.pumpAndSettle();
          expect(find.text('Режим чата'), findsOneWidget);
          expect(
            find.byType(Dialog),
            width > 760 ? findsOneWidget : findsNothing,
          );
        }

        await open();
        await tester.tap(find.text('Интервьюер'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Dart');
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(width > 760 ? Dialog : BottomSheet),
            matching: find.text('example.org'),
          ),
          findsOneWidget,
        );
        expect(
          find.textContaining('Проведи интервью', findRichText: true),
          findsWidgets,
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Применить'));
        await tester.pumpAndSettle();
        expect(chat.mode!.settings['topic'], 'Dart');
        expect(state.modeApproved(chat), isTrue);
        await open();
        await tester.tap(find.text('Обычный чат'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Создать обычную копию'));
        await tester.pumpAndSettle();
        expect(state.activeChat!.mode, isNull);
        expect(state.activeChat!.syncEnabled, isFalse);
        expect(state.data.chats, hasLength(2));
        expect(chat.mode, isNotNull);
        await open();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.text('Режим чата'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets('settings disable only the chosen mode and persist locally', (
    tester,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.tap(find.text('Режимы'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Интервьюер'));
    await tester.pumpAndSettle();
    expect(state.modeEnabled('builtin.interviewer'), isFalse);
    expect(
      AppData.fromJson(state.data.toJson()).disabledModes,
      contains('builtin.interviewer'),
    );
  });
}
