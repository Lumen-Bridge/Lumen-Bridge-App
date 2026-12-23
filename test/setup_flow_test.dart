import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/welcome_screen.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:lm_chat/server_share.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/model_picker.dart';
import 'package:provider/provider.dart';

class _SetupState extends AppState {
  _SetupState() : super(secretStore: MemorySecretStore());
  int attempts = 0;
  ModelFetchResult result = ModelFetchResult(
    models: const [
      LmModelInfo(key: 'one', displayName: 'Alpha'),
      LmModelInfo(key: 'two', displayName: 'Beta'),
    ],
  );

  @override
  Future<ModelFetchResult> refreshModels(ServerConfig server) async {
    attempts++;
    return result;
  }
}

Future<_SetupState> _start(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  final state = _SetupState();
  addTearDown(state.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppState>.value(
      value: state,
      child: Builder(
        builder: (context) {
          final ready = context.select<AppState, bool>((s) => s.data.setupDone);
          return MaterialApp(
            theme: buildTheme(Brightness.dark),
            home: ready
                ? HomeScreen(
                    focusOnOpen: state.activeChat?.model.isNotEmpty == true,
                  )
                : const WelcomeScreen(),
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _local(WidgetTester tester) async {
  await _tap(tester, 'LM Studio или colibri');
  await tester.enterText(find.byType(TextField).first, 'localhost:1234');
}

void main() {
  testWidgets('choose a model after a failed check without losing the token', (
    tester,
  ) async {
    final state = await _start(tester);
    final models = state.result;
    state.result = ModelFetchResult(error: 'unauthorized', statusCode: 401);
    await _local(tester);
    await tester.enterText(find.byType(TextField).last, 'example-key');
    await _tap(tester, 'Подключиться');
    expect(find.textContaining('Проверьте API-ключ'), findsOneWidget);
    expect(state.servers, isEmpty);
    expect(state.data.setupDone, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField).last).controller!.text,
      'example-key',
    );
    await _tap(tester, 'Подключиться');
    state.result = models;
    await tester.tap(find.byTooltip('Повторить'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Beta');
    await tester.pump(const Duration(seconds: 1));
    expect(state.attempts, 3);
    expect(state.servers.single.apiKey, 'example-key');
    expect(state.activeChat!.serverId, state.servers.single.id);
    expect(state.activeChat!.model, 'two');
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField).last).focusNode!.hasFocus,
      isTrue,
    );
  });

  testWidgets('no models allows finishing with a saved source', (tester) async {
    final state = await _start(tester);
    state.result = ModelFetchResult();
    await _local(tester);
    await _tap(tester, 'Подключиться');
    expect(find.textContaining('Сервер доступен'), findsOneWidget);
    await _tap(tester, 'Выбрать модель позже');
    await tester.pump(const Duration(seconds: 1));
    expect(state.activeChat!.model, isEmpty);
    expect(state.servers, hasLength(1));
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets(
    'a skipped setup can be resumed from an empty chat with a draft',
    (tester) async {
      final state = await _start(tester);
      await _tap(tester, 'Настроить позже');
      final chat = state.activeChat!;
      await tester.enterText(find.byType(TextField).last, 'draft');
      await _tap(tester, 'Подключить источник');
      await _local(tester);
      await _tap(tester, 'Подключиться');
      await _tap(tester, 'Alpha');
      await tester.pump(const Duration(seconds: 1));
      expect(state.activeChat, same(chat));
      expect(chat.model, 'one');
      expect(find.text('draft'), findsOneWidget);
      expect(find.byType(WelcomeScreen), findsNothing);
    },
  );

  testWidgets('invalid source cannot be saved even without a check', (
    tester,
  ) async {
    final state = await _start(tester);
    await _local(tester);
    await tester.enterText(
      find.byType(TextField).first,
      'http://public.example',
    );
    await _tap(tester, 'Сохранить без проверки');
    expect(find.textContaining('HTTP разрешён'), findsOneWidget);
    expect(state.servers, isEmpty);
    await tester.enterText(find.byType(TextField).first, 'localhost:1234');
    await _tap(tester, 'Сохранить без проверки');
    await tester.pump(const Duration(seconds: 1));
    expect(state.attempts, 0);
    expect(state.servers.single.baseUrl, 'localhost:1234');
  });

  testWidgets('import confirms a profile once and uses its selected model', (
    tester,
  ) async {
    final state = await _start(tester);
    final code = ServerShareCodec.encodeServer(
      ServerConfig(
        id: 'demo',
        name: 'Desktop',
        baseUrl: 'http://127.0.0.1:1234',
      ),
      ServerShareMode.withoutRelay,
    );
    await _tap(tester, 'Импортировать по коду');
    await tester.enterText(find.byType(TextField).last, code);
    await _tap(tester, 'Продолжить');
    expect(state.servers, isEmpty);
    await _tap(tester, 'Импортировать');
    await _tap(tester, 'Beta');
    await tester.pump(const Duration(seconds: 1));
    expect(state.activeChat!.serverId, state.servers.single.id);
    expect(state.activeChat!.model, 'two');
  });

  testWidgets(
    'a provider without a catalog accepts a manual ID before a chat exists',
    (tester) async {
      final state = await _start(tester);
      state.result = ModelFetchResult(error: 'No catalog', statusCode: 404);
      final server = ServerConfig(
        id: 'api',
        name: 'API',
        baseUrl: 'https://api.example',
        protocol: ServerProtocol.openAiChat,
      );
      final result = pickModel(
        tester.element(find.byType(WelcomeScreen)),
        setupServer: server,
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'Ввести ID модели вручную');
      await tester.enterText(find.byType(TextField).last, ' model-42 ');
      await _tap(tester, 'Выбрать');
      expect((await result)!.model, 'model-42');
      expect(state.activeChat, isNull);
      expect(state.servers, isEmpty);
    },
  );
}
