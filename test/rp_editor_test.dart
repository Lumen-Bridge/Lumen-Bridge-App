import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/rp/library.dart';
import 'package:lm_chat/secret_store.dart';
import 'package:provider/provider.dart';

class _AssistantClient extends LmClient {
  int calls = 0;
  String response = jsonEncode({
    'name': 'Лиора',
    'description': 'эльфийка-картограф',
    'voice': 'кратко',
    'greeting': '*кивает*',
    'example': 'Привет',
  });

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
    yield ChatChunk(response, '');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('AI assistant fills the editor and saves only on confirmation', (
    tester,
  ) async {
    final client = _AssistantClient();
    final state = AppState(
      client: client,
      generationClientFactory: () => client,
      secretStore: MemorySecretStore(),
    );
    addTearDown(state.dispose);
    state.data.backgroundGeneration = false;
    state.data.servers.add(
      ServerConfig(
        id: 'pc',
        name: 'PC',
        protocol: ServerProtocol.openAiChat,
        baseUrl: 'http://127.0.0.1:1234',
        chatViaBridge: false,
      ),
    );
    state.data.activeServerId = 'pc';
    final chat = state.newChat()
      ..model = 'demo'
      ..launch = const LaunchSettings(loadOnDemand: false);
    expect(state.rpAssistantTarget?.label, 'PC · demo');

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showRpLibrary(
                    context,
                    cards: state.data.rpCards,
                    save: state.saveRpCard,
                    delete: state.deleteRpCard,
                  ),
                  child: const Text('Открыть библиотеку'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть библиотеку'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Новый персонаж'));
    await tester.pumpAndSettle();

    final prompt = find.byKey(const ValueKey('rp-ai-prompt'));
    await tester.ensureVisible(prompt);
    await tester.enterText(prompt, 'эльфийка-картограф, говорит кратко');
    await tester.pumpAndSettle();
    final run = find.byKey(const ValueKey('rp-ai-run'));
    await tester.ensureVisible(run);
    await tester.tap(run);
    await tester.pumpAndSettle();

    expect(client.calls, 1);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('rp-name')))
          .controller!
          .text,
      'Лиора',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('rp-description')))
          .controller!
          .text,
      'эльфийка-картограф',
    );
    // Filling the form must not save the card on its own.
    expect(state.data.rpCards, isEmpty);

    final save = find.text('Сохранить');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(state.data.rpCards.values.single.name, 'Лиора');
    expect(state.data.rpCards.values.single.voice, 'кратко');
    expect(chat.messages, isEmpty);
    state.cancelPendingSaveForTest();
  });
}
