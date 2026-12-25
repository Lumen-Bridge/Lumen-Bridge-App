import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/json_mode.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:provider/provider.dart';

void main() {
  final pack = Directory('docs/modes/pack')
      .listSync()
      .whereType<File>()
      .where((f) => f.path.endsWith('.lumen-mode.json'))
      .map((f) => JsonMode.parse(f.readAsBytesSync()))
      .toList();
  test('pack installs together and expands each custom field', () {
    expect(pack, hasLength(6));
    final state = AppState();
    addTearDown(state.dispose);
    for (final mode in pack) {
      expect(state.installPackage(mode, previous: null), isTrue);
      final values = {
        for (final f in mode.fields) f.id: 'custom_${f.id}_value',
      };
      final binding = mode.snapshot(values);
      final prompt = mode.instructions(binding.settings);
      for (final v in values.values) {
        expect(prompt, contains(v));
      }
      expect(prompt, isNot(contains('{{')));
      expect(state.modes.resolve(binding), same(mode));
    }
    final restored = AppData.fromJson(state.data.toJson());
    expect(restored.packages.map((m) => m.source), pack.map((m) => m.source));
  });
  for (final mode in pack) {
    testWidgets('phone applies ${mode.id} and inserts a draft', (tester) async {
      tester.view.physicalSize = const Size(340, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final state = AppState();
      addTearDown(state.dispose);
      final chat = ChatSession(id: '1', serverId: 'pc', model: 'test');
      state.data.chats.add(chat);
      state.activeChat = chat;
      for (final m in pack) {
        state.installPackage(m, previous: null);
      }
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const ValueKey('chat-mode')));
      await tap(find.textContaining('${mode.title} · JSON'));
      await tap(find.text('Применить'));
      expect(state.modeApproved(chat), isTrue);
      expect(chat.mode?.id, mode.id);
      for (final field in mode.fields) {
        expect(
          mode.instructions(chat.mode!.settings),
          contains(field.fallback),
        );
      }
      await tap(find.text(mode.replies.first, findRichText: true));
      expect(
        tester.widget<TextField>(find.byType(TextField).last).controller!.text,
        mode.replies.first,
      );
      expect(chat.messages, isEmpty);
      state.cancelPendingSaveForTest();
    });
  }
}
