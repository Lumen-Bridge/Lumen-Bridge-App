import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/profile.dart';
import 'package:lm_chat/screens/settings_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/bridge_mark.dart';
import 'package:lm_chat/widgets/message_bubble.dart';
import 'package:provider/provider.dart';

const custom = ChatAppearance(
  accent: ChatAccent.rose,
  bubble: BubbleStyle.outline,
  radius: 8,
  textOffset: 4,
  width: 1000,
  lineHeight: 1.8,
  logo: false,
  time: false,
);

void main() {
  testWidgets(
    'large text on a narrow phone keeps font names intact and editor controls reachable',
    (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.tap(find.text('Интерфейс'));
      await tester.pumpAndSettle();
      expect(tester.getSize(find.text('Системный').first).height, lessThan(28));
      await tester.tap(find.text('Стиль чата'));
      await tester.pumpAndSettle();
      for (final label in [
        'Логотип рядом с именем',
        'Время у ответов',
        'Максимальная ширина чата',
      ]) {
        final target = find.text(label);
        await tester.dragUntilVisible(
          target,
          find.byType(ListView).last,
          const Offset(0, -120),
        );
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        expect(
          tester.getBottomLeft(target).dy,
          lessThan(tester.getTopLeft(find.text('Применить')).dy),
        );
      }
      expect(tester.takeException(), isNull);
    },
  );

  test('appearance survives storage and optional profile transfer', () {
    final data = AppData(chatAppearance: custom);
    expect(
      AppData.fromJson(jsonDecode(jsonEncode(data.toJson()))).chatAppearance
          .toJson(),
      custom.toJson(),
    );
    final state = AppState();
    addTearDown(state.dispose);
    final profile = AppProfile.fromData(data).toJson();
    final preview = state.parseProfileJson(jsonEncode(profile));
    state.importProfile(
      preview,
      options: const ProfileImportOptions(appearance: false),
    );
    expect(state.data.chatAppearance.accent, ChatAccent.mint);
    state.importProfile(preview);
    expect(state.data.chatAppearance.toJson(), custom.toJson());
    (profile['settings'] as Map).remove('chatAppearance');
    state.importProfile(state.parseProfileJson(jsonEncode(profile)));
    expect(state.data.chatAppearance.toJson(), custom.toJson());
  });
  test('old and invalid preferences use readable defaults and limits', () {
    expect(
      AppData.fromJson({}).chatAppearance.toJson(),
      const ChatAppearance().toJson(),
    );
    final result = ChatAppearance.fromJson({
      'accent': 'bad',
      'bubble': false,
      'width': -2,
      'radius': 100,
      'lineHeight': 'broken',
      'textOffset': double.nan,
    });
    expect(
      result.toJson(),
      const ChatAppearance(width: 600, radius: 28).toJson(),
    );
  });
  test('all accent pairs preserve text contrast', () {
    for (final accent in ChatAccent.values) {
      for (final brightness in Brightness.values) {
        final colors = buildTheme(
          brightness,
          appearance: custom.copyWith(accent: accent),
        ).colorScheme;
        for (final pair in [
          (colors.primary, colors.onPrimary),
          (colors.primaryContainer, colors.onPrimaryContainer),
          (colors.primary, colors.surface),
        ]) {
          final luminance = [
            pair.$1.computeLuminance(),
            pair.$2.computeLuminance(),
          ]..sort();
          expect(
            (luminance.last + .05) / (luminance.first + .05),
            greaterThanOrEqualTo(4.5),
            reason: '$accent $brightness',
          );
        }
      }
    }
  });
  testWidgets('message settings reach both sides of the conversation', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark, appearance: custom),
        home: Scaffold(
          body: Column(
            children: [
              MessageBubble(
                message: ChatMessage(
                  id: 'a',
                  role: 'user',
                  content: 'question',
                ),
              ),
              MessageBubble(
                message: ChatMessage(
                  id: 'b',
                  role: 'assistant',
                  content: 'reply',
                  model: 'demo',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.byType(BridgeMark), findsNothing);
    expect(find.text('demo'), findsOneWidget);
    final question = tester.widget<SelectableText>(
      find.byType(SelectableText).first,
    );
    expect(question.style?.fontSize, 20);
    expect(question.style?.height, 1.8);
    expect(
      tester
          .widgetList<Container>(find.byType(Container))
          .any(
            (c) =>
                c.decoration is BoxDecoration &&
                (c.decoration as BoxDecoration).borderRadius ==
                    BorderRadius.circular(8),
          ),
      isTrue,
    );
  });
  for (final size in [const Size(340, 740), const Size(1120, 760)]) {
    testWidgets('preview, cancel, apply and reset on $size', (tester) async {
      final state = AppState();
      addTearDown(state.dispose);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            theme: buildTheme(
              size.width < 500 ? Brightness.dark : Brightness.light,
            ),
            home: const SettingsScreen(),
          ),
        ),
      );
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Интерфейс'));
      await tap(find.text('Стиль чата'));
      await tap(find.byTooltip('Фиалка'));
      await tap(find.text('Цветные'));
      expect(
        LumenStyle.appearance(tester.element(find.text('Куда пойдём?'))).accent,
        ChatAccent.violet,
      );
      expect(state.data.chatAppearance.accent, ChatAccent.mint);
      await tap(find.byType(CloseButton));
      expect(state.data.chatAppearance.accent, ChatAccent.mint);
      await tap(find.text('Стиль чата'));
      await tap(find.byTooltip('Фиалка'));
      await tap(find.text('Применить'));
      expect(state.data.chatAppearance.accent, ChatAccent.violet);
      await tap(find.text('Стиль чата'));
      await tap(find.byTooltip('Сбросить'));
      await tap(find.text('Применить'));
      expect(
        state.data.chatAppearance.toJson(),
        const ChatAppearance().toJson(),
      );
      state.cancelPendingSaveForTest();
    });
  }
}
