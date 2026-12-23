import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/screens/settings_screen.dart';
import 'package:lm_chat/screens/welcome_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:lm_chat/widgets/bridge_mark.dart';
import 'package:lm_chat/widgets/connection_status.dart';
import 'package:provider/provider.dart';

class _PreviewState extends AppState {
  @override
  Future<ModelFetchResult> refreshModels(ServerConfig server) async =>
      ModelFetchResult(
        models: const [
          LmModelInfo(
            key: 'qwen3',
            displayName: 'Qwen 3',
            parameters: '8B',
            quantization: 'Q4_K_M',
            maxContextLength: 32768,
          ),
          LmModelInfo(
            key: 'gemma3',
            displayName: 'Gemma 3',
            parameters: '12B',
            quantization: 'Q4_K_M',
            vision: true,
            maxContextLength: 8192,
          ),
          LmModelInfo(
            key: 'llama3',
            displayName: 'Llama 3.1',
            parameters: '8B',
            quantization: 'Q5_K_M',
            maxContextLength: 16384,
          ),
        ],
      );
}

void main() {
  testWidgets('preview', (tester) async {
    for (final font in ['Inter', 'Manrope', 'MaterialIcons']) {
      final loader = FontLoader(font)
        ..addFont(
          rootBundle.load(
            font != 'MaterialIcons'
                ? 'assets/fonts/$font.ttf'
                : 'fonts/MaterialIcons-Regular.otf',
          ),
        );
      await loader.load();
    }
    final state = _PreviewState();
    addTearDown(state.dispose);
    addTearDown(tester.view.reset);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final server = ServerConfig(
      id: 's',
      name: 'Мой ПК',
      baseUrl: 'localhost:1234',
    );
    state.data.servers.add(server);
    state.data.activeServerId = 's';
    final chat = ChatSession(
      id: 'a',
      title: 'Северное сияние',
      updatedAt: DateTime.now().add(const Duration(minutes: 1)),
      model: 'Qwen 3',
      serverId: 's',
      messages: [
        ChatMessage(
          id: 'u',
          role: 'user',
          content: 'Где увидеть северное сияние в России?',
        ),
        ChatMessage(
          id: 'r',
          role: 'assistant',
          model: 'Qwen 3',
          content: 'Вот три места, где стоит искать сияние.\n\n1. **Териберка** — побережье Баренцева моря.\n2. **Хибины** — горы и тёмное небо.\n3. **Воркута** — долгая полярная ночь.\n\nЛучше всего выехать за город в ясную ночь с сентября по март.',
        ),
      ],
    );
    state.data.chats.add(chat);
    for (final (days, title) in [
      'План поездки',
      'Идеи для проекта',
      'Основы Flutter',
      'Книги на лето',
    ].indexed) {
      state.data.chats.add(
        ChatSession(
          id: title,
          pinned: days == 0,
          updatedAt: DateTime.now().subtract(Duration(days: days)),
          title: title,
          model: 'Qwen 3',
          serverId: 's',
          messages: [],
        ),
      );
    }
    state.activeChat = chat;
    tester.view.devicePixelRatio = 1;
    for (final brightness in Brightness.values) {
      for (final wide in [false, true]) {
        for (final screen in [
          'chat',
          'history',
          'settings',
          'interface',
          'welcome',
          'connect',
          'models',
          'components',
        ]) {
          debugDefaultTargetPlatformOverride = wide
              ? TargetPlatform.linux
              : TargetPlatform.android;
          tester.view.physicalSize = wide
              ? const Size(1280, 800)
              : const Size(390, 844);
          await tester.pumpWidget(
            ChangeNotifierProvider<AppState>.value(
              value: state,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: buildTheme(brightness, fontFamily: 'Inter'),
                home: switch (screen) {
                  'chat' || 'history' => HomeScreen(key: ValueKey(screen)),
                  'settings' ||
                  'interface' => SettingsScreen(key: ValueKey(screen)),
                  'components' => const _Components(),
                  _ => WelcomeScreen(key: ValueKey(screen)),
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          if (screen == 'history' && !wide) {
            tester
                .state<ScaffoldState>(find.byType(Scaffold).first)
                .openDrawer();
            await tester.pumpAndSettle();
          }
          if (screen == 'interface') {
            await tester.tap(find.text('Интерфейс'));
            await tester.pumpAndSettle();
          }
          if (screen == 'connect' || screen == 'models') {
            await tester.tap(find.text('LM Studio или colibri'));
            await tester.pumpAndSettle();
          }
          if (screen == 'models') {
            await tester.enterText(
              find.byType(TextField).first,
              'localhost:1234',
            );
            await tester.tap(find.text('Подключиться'));
            await tester.pumpAndSettle();
            expect(find.text('Gemma 3'), findsOneWidget);
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile(
              'gallery/${brightness.name}-${wide ? 'desktop' : 'phone'}-$screen.png',
            ),
          );
          if (screen == 'models') {
            await tester.tap(find.byType(BackButton));
            await tester.pumpAndSettle();
          }
          debugDefaultTargetPlatformOverride = null;
        }
      }
    }
  });
}

class _Components extends StatelessWidget {
  const _Components();
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const BridgeMark(width: 40),
                    const SizedBox(width: 12),
                    Text('Lumen Bridge', style: theme.textTheme.headlineMedium),
                  ],
                ),
                const SizedBox(height: 24),
                Text('Модель', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                const ConnectionStatus(source: 'Мой ПК · LM Studio'),
                const SizedBox(height: 12),
                const TextField(
                  decoration: InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Поиск модели',
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: ListTile(
                    leading: Icon(
                      Icons.check_circle,
                      color: theme.colorScheme.primary,
                    ),
                    title: const Text('Qwen 3'),
                    subtitle: const Text('8B · Q4_K_M'),
                    trailing: const Icon(Icons.more_horiz),
                  ),
                ),
                const SizedBox(height: 16),
                const ConnectionNotice(
                  message: 'Восстанавливаем соединение…',
                  error: false,
                ),
                const SizedBox(height: 8),
                ConnectionNotice(
                  message: 'Нет связи с сервером',
                  trailing: TextButton(
                    onPressed: () {},
                    child: const Text('Повторить'),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () {},
                        child: const Text('Отмена'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {},
                        child: const Text('Выбрать'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
