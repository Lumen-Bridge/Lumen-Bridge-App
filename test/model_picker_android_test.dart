import 'dart:async';

import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/model_store.dart';
import 'package:lm_chat/widgets/local_models.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets(
    'Android picker streams content without caching and disables deletion while in use',
    (tester) async {
      final original = FilePickerPlatform.instance;
      final picker = FilePickerAndroid();
      FilePickerPlatform.instance = picker;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final state = AppState();
      final key = 'a' * 64;
      final gate = Completer<String>();
      String? id;
      var cache = false;
      String? selected;
      addTearDown(() {
        messenger.setMockMethodCallHandler(picker.methodChannel, null);
        messenger.setMockMethodCallHandler(ModelStore.channel, null);
        FilePickerPlatform.instance = original;
        ModelStore.activeKey.value = null;
        state.dispose();
      });
      messenger.setMockMethodCallHandler(picker.methodChannel, (call) async {
        expect(call.arguments['androidSafOptions']['copyToCache'], isFalse);
        return [
          {
            'path': 'content://documents/model',
            'name': 'Test.litertlm',
            'size': 4000,
          },
        ];
      });
      messenger.setMockMethodCallHandler(ModelStore.channel, (call) async {
        if (call.method == 'evict') return null;
        if (call.method == 'cacheEnabled') return cache;
        if (call.method == 'setCacheEnabled') {
          cache = call.arguments as bool;
          return null;
        }
        if (call.method == 'select') {
          selected = call.arguments as String;
          return null;
        }
        if (call.method == 'list') {
          return [
            if (gate.isCompleted) {'name': 'Test', 'key': key, 'bytes': 4000},
          ];
        }
        expect(call.method, 'import');
        expect(call.arguments['uri'], 'content://documents/model');
        id = call.arguments['id'] as String;
        return gate.future;
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => chooseLocalModel(context),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('GPU'));
      await tester.pumpAndSettle();
      expect(state.data.liteRtMode.name, 'gpu');
      await tester.tap(find.text('Выкл.'));
      await tester.pumpAndSettle();
      expect(state.data.liteRtMode.name, 'disabled');
      expect(find.byType(SwitchListTile), findsNothing);
      await tester.tap(find.text('CPU'));
      await tester.pumpAndSettle();
      final toggle = find.byType(SwitchListTile);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(cache, isTrue);
      await tester.ensureVisible(find.text('Импортировать .litertlm'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Импортировать .litertlm'));
      await tester.pump();
      expect(id, isNotNull);
      await messenger.handlePlatformMessage(
        ModelStore.channel.name,
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('progress', {'id': id, 'bytes': 1000}),
        ),
        (_) {},
      );
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .25,
      );
      gate.complete(key);
      await tester.pumpAndSettle();
      expect(find.text('Test'), findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(cache, isFalse);
      ModelStore.activeKey.value = key;
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.delete_outline),
            )
            .onPressed,
        isNull,
      );
      ModelStore.activeKey.value = null;
      await tester.pump();
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.delete_outline),
            )
            .onPressed,
        isNotNull,
      );
      await tester.ensureVisible(find.text('Test'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Test'));
      await tester.pumpAndSettle();
      expect(selected, key);
      expect(state.activeChat?.source.id, key);
      await tester.pump(const Duration(seconds: 1));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
