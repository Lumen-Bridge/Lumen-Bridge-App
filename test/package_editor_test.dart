import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/json_mode.dart';
import 'package:lm_chat/widgets/package_manager.dart';

void main() {
  testWidgets(
    'author a mode, use in chat, revise and copy without overwriting',
    (tester) async {
      tester.view.physicalSize = const Size(340, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      addTearDown(state.dispose);
      final chat = ChatSession(id: '1', serverId: 'local', model: 'test');
      state.data.chats.add(chat);
      state.activeChat = chat;
      await tester.pumpWidget(MaterialApp(home: PackageCatalog(state: state)));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.pumpAndSettle();
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> press(String s) => tap(find.text(s).last);
      final inputs = find.byType(TextFormField);
      await press('Создать плагин');
      await press('Проверить и сохранить');
      expect(state.data.packages, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.enterText(inputs.first, 'Учитель');
      await tester.enterText(inputs.at(1), 'Объясни тему');
      await press('Добавить поле');
      await tester.enterText(inputs.at(2), 'Тема');
      await tester.enterText(inputs.at(3), 'Свет');
      await press('Добавить реплику');
      await tester.enterText(inputs.last, 'Приведи пример');
      await press('Проверить и сохранить');
      expect(state.data.packages, isEmpty);
      await press('Установить');
      final first = state.data.packages.single;
      expect(first.replies.single, 'Приведи пример');
      expect(first.fields.single.fallback, 'Свет');
      expect(JsonMode.parse(utf8.encode(first.source)).source, first.source);
      final binding = first.snapshot({'field1': 'Звук'});
      state.applyMode(chat, binding);
      expect(first.instructions(chat.mode!.settings), 'Объясни тему Звук');
      await press('Редактировать');
      await tester.enterText(inputs.first, 'Преподаватель');
      await press('Проверить и сохранить');
      await press('Обновить режим');
      expect(state.installedPackage(first.id)!.version, '1.0.1');
      expect(state.modes.resolve(chat.mode), same(first));
      await tap(find.byTooltip('Создать копию').first);
      await tap(find.byTooltip('Удалить реплику'));
      await tap(find.byTooltip('Удалить поле'));
      await press('Проверить и сохранить');
      await press('Установить');
      final copy = state.data.packages.last;
      expect(copy.id, isNot(first.id));
      expect(copy.fields, isEmpty);
      expect(copy.replies, isEmpty);
      expect(copy.template.trim(), 'Объясни тему');
      state.cancelPendingSaveForTest();
    },
  );
}
