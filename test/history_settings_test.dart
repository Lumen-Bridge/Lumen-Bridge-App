import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/l10n.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/settings_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/chat_drawer.dart';
import 'package:lm_chat/widgets/params_sheet.dart';
import 'package:provider/provider.dart';

ChatSession chat(String title, int days) {
  final now = DateTime.now();
  return ChatSession(
    id: title,
    title: title,
    serverId: 's',
    model: 'M',
    updatedAt: DateTime(now.year, now.month, now.day - days, 12),
  );
}

Future<void> mount(
  WidgetTester tester,
  AppState state,
  Widget home, {
  double width = 390,
}) async {
  addTearDown(state.dispose);
  addTearDown(tester.view.reset);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(theme: buildTheme(Brightness.dark), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

Widget history() => ChatList(
  onDeleteChat: (_) async {},
  onRenameChat: (_) async {},
  closeOnSelect: false,
);

void main() {
  testWidgets('changing language updates the open settings menu', (
    tester,
  ) async {
    addTearDown(() => L10n.setLanguage('ru'));
    final state = AppState();
    await mount(tester, state, const SettingsScreen(), width: 1080);
    await tester.tap(find.text('Интерфейс'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('English'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Connections'), findsOneWidget);
    expect(find.text('Interface'), findsOneWidget);
    expect(find.text('Интерфейс'), findsNothing);
  });
  testWidgets(
    'automatic history groups local dates and filters before grouping',
    (tester) async {
      final state = AppState();
      state.data.chats.addAll([
        chat('Saved', 20)..pinned = true,
        chat('First', 0),
        chat('Second', 0),
        chat('Older', 1),
        chat('Week', 6),
        chat('Past', 7),
        chat('Hidden', 8)..archived = true,
      ]);
      await mount(tester, state, Scaffold(body: history()));
      for (final title in [
        'ЗАКРЕПЛЁННЫЕ',
        'СЕГОДНЯ',
        'ВЧЕРА',
        'ПОСЛЕДНИЕ 7 ДНЕЙ',
        'РАНЕЕ',
      ]) {
        expect(find.text(title), findsOneWidget);
      }
      expect(find.text('Hidden'), findsNothing);
      await tester.enterText(find.byType(TextField), 'older');
      await tester.pumpAndSettle();
      expect(find.text('ВЧЕРА'), findsOneWidget);
      expect(find.text('СЕГОДНЯ'), findsNothing);
      await tester.tap(find.text('Архив (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden'), findsOneWidget);
      expect(find.text('Older'), findsNothing);
      await tester.tap(find.text('К активным'));
      await tester.pumpAndSettle();
      expect(find.text('First'), findsOneWidget);
    },
  );
  testWidgets('manual history keeps explicit order during selection', (
    tester,
  ) async {
    final state = AppState();
    state.data.manualChatOrder = true;
    state.data.chats.addAll([
      chat('New', 0)..sortOrder = 2,
      chat('Old', 8)..sortOrder = 1,
    ]);
    await mount(tester, state, Scaffold(body: history()));
    await tester.tap(find.byTooltip('Выбрать несколько'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Old'));
    await tester.pumpAndSettle();
    expect(find.text('СЕГОДНЯ'), findsNothing);
    expect(find.text('РАНЕЕ'), findsNothing);
    expect(
      tester.getTopLeft(find.text('Old')).dy,
      lessThan(tester.getTopLeft(find.text('New')).dy),
    );
    expect(
      tester
          .widgetList<ChatTile>(find.byType(ChatTile))
          .singleWhere((tile) => tile.checked)
          .chat
          .id,
      'Old',
    );
  });
  testWidgets('history switches at 960 without changing the open chat', (
    tester,
  ) async {
    final state = AppState();
    final active = chat('Active', 0);
    state.data.chats.add(active);
    state.activeChat = active;
    await mount(tester, state, const HomeScreen(), width: 959);
    expect(find.byIcon(Icons.menu), findsOneWidget);
    tester.view.physicalSize = const Size(960, 844);
    await tester.pumpAndSettle();
    expect(find.byType(ChatList), findsOneWidget);
    tester.view.physicalSize = const Size(959, 844);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.menu), findsOneWidget);
    expect(state.activeChat, same(active));
  });
  testWidgets('all phone settings sections open and return to the list', (
    tester,
  ) async {
    await mount(tester, AppState(), const SettingsScreen(), width: 360);
    for (final entry in {
      'Подключения': 'СЕРВЕРЫ',
      'Модели и генерация': 'Параметры генерации',
      'Промпты': 'Библиотека промптов',
      'Интерфейс': 'Тема приложения',
      'Синхронизация и данные': 'Экспорт профиля',
      'Обновления': 'ОБНОВЛЕНИЯ',
    }.entries) {
      await tester.ensureVisible(find.text(entry.key));
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Серверы и настройки'), findsOneWidget);
    }
  });
  testWidgets('selected settings section survives resizing', (tester) async {
    await mount(tester, AppState(), const SettingsScreen(), width: 1024);
    await tester.tap(find.text('Интерфейс'));
    await tester.pumpAndSettle();
    expect(find.text('Тема приложения'), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Подключения'), findsNothing);
    expect(find.text('Тема приложения'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Подключения'), findsOneWidget);
  });
  testWidgets('phone appearance updates the selected theme and density', (
    tester,
  ) async {
    final state = AppState();
    await mount(tester, state, const SettingsScreen(), width: 360);
    for (final label in ['Интерфейс', 'Светлая', 'Компактная']) {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }
    await tester.pump(const Duration(seconds: 1));
    expect(state.data.themeMode, AppThemeMode.light);
    expect(state.data.uiDensity, UiDensity.compact);
  });

  testWidgets('default parameters are clearly scoped to future chats', (
    tester,
  ) async {
    await mount(tester, AppState(), const SettingsScreen());
    await tester.tap(find.text('Модели и генерация'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Параметры генерации'));
    await tester.pumpAndSettle();
    expect(find.text('Для новых чатов'), findsOneWidget);
    expect(find.text('Только этот чат'), findsNothing);
  });
  testWidgets(
    'reset previews saved defaults, cancel keeps edits and save commits',
    (tester) async {
      final state = AppState();
      final active = chat('Active', 0)..maxTokens = 100;
      state.data.chats.add(active);
      state.activeChat = active;
      state.data.defaultMaxTokens = 512;
      state.data.defaultSystemPrompt = 'saved prompt';
      await mount(
        tester,
        state,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showChatParams(context),
              child: const Text('open'),
            ),
          ),
        ),
      );
      Future<void> tap(String title) async {
        final button = find.text(title).last;
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tap('open');
      expect(find.text('Только этот чат'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '222');
      await tap('Сбросить');
      expect(find.text('Max tokens · 512'), findsOneWidget);
      expect(find.text('saved prompt'), findsOneWidget);
      await tap('Отмена');
      expect(find.text('222'), findsOneWidget);
      await tap('Сбросить');
      await tap('Сбросить');
      expect(active.maxTokens, 100);
      expect(find.text('512'), findsOneWidget);
      await tap('Сохранить');
      await tester.pump(const Duration(seconds: 1));
      expect(active.maxTokens, 512);
      expect(active.systemPrompt, 'saved prompt');
    },
  );
}
