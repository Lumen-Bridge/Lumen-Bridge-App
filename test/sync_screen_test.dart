import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/sync_screen.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/theme.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('sync screen shows relay-first empty state and LAN controls', (
    tester,
  ) async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: SyncScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Синхронизация'), findsOneWidget);
    expect(find.text('Синхронизация чатов'), findsOneWidget);
    expect(find.text('Добавить relay-аккаунт'), findsOneWidget);
    expect(find.text('Безопасность и ключи'), findsOneWidget);
    expect(find.text('Локальная сеть'), findsOneWidget);

    await tester.ensureVisible(find.text('Локальная сеть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Локальная сеть'));
    await tester.pumpAndSettle();

    expect(find.text('Синхронизация по локальной сети'), findsOneWidget);
    expect(find.text('Имя устройства'), findsOneWidget);
    expect(find.text('Автосинхронизация при старте'), findsOneWidget);
  });

  testWidgets('sync screen shows the configured relay account', (tester) async {
    final state = AppState(secretStore: MemorySecretStore());
    addTearDown(state.dispose);
    state.data.relayAccounts.add(
      const RelayAccount(
        id: 'acc',
        url: 'https://lm.example.com',
        username: 'alice',
        displayName: 'Alice',
      ),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppState>.value(
        value: state,
        child: const MaterialApp(home: SyncScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('https://lm.example.com'), findsOneWidget);
    expect(find.text('Выключена'), findsOneWidget);
    expect(find.text('Добавить relay-аккаунт'), findsNothing);
  });

  for (final scale in [1.0, 1.3, 1.5, 2.0]) {
    testWidgets('LAN header Inter x$scale', (t) async {
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      addTearDown(t.view.reset);
      await (FontLoader(
        'Inter',
      )..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load();
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 800);
      await t.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(Brightness.dark, fontFamily: 'Inter'),
            home: const SyncScreen(),
          ),
        ),
      );
      await t.pumpAndSettle();
      final lan = find.text('Локальная сеть');
      await t.scrollUntilVisible(
        lan,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await t.tap(lan);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('Сопряжённые устройства'));
      await t.pumpAndSettle();
    });
  }

  for (final name in ['Имя устройства', 'Ввести ключ', 'По адресу']) {
    testWidgets('cancel after typing in $name', (tester) async {
      final state = AppState(secretStore: MemorySecretStore());
      addTearDown(state.dispose);
      state.sync.store.settings.enabled = true;
      state.data.relayAccounts.add(
        const RelayAccount(
          id: 'acc',
          url: 'https://relay.example',
          username: 'alice',
          displayName: 'Alice',
        ),
      );
      await tester.pumpWidget(
        ChangeNotifierProvider<AppState>.value(
          value: state,
          child: const MaterialApp(home: SyncScreen()),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(
        name == 'Ввести ключ' ? 'Безопасность и ключи' : 'Локальная сеть',
      );
      await tap(name);
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        'test',
      );
      await tap('Отмена');
      expect(find.byType(AlertDialog), findsNothing);
      expect(state.sync.deviceName, isNot('test'));
    });
  }
}
