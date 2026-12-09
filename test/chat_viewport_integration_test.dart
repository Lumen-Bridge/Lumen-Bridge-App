import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/app_state.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/screens/home_screen.dart';
import 'package:lm_chat/theme.dart';
import 'package:provider/provider.dart';

AppState _stateWithChat() {
  final state = AppState();
  final chat = ChatSession(
    id: 'chat',
    serverId: '',
    model: 'model',
    title: 'Long chat',
    messages: [
      for (var i = 0; i < 40; i++)
        ChatMessage(
          id: 'm$i',
          role: i.isEven ? 'user' : 'assistant',
          content: 'message $i ' * 3,
        ),
    ],
  );
  state.data.chats.add(chat);
  state.activeChat = chat;
  return state;
}

Widget _app(AppState state) => ChangeNotifierProvider<AppState>.value(
  value: state,
  child: MaterialApp(
    theme: buildTheme(Brightness.dark),
    home: const HomeScreen(),
  ),
);

void main() {
  testWidgets('another chat streaming does not mark new messages here', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final state = _stateWithChat();
    addTearDown(state.dispose);
    await tester.pumpWidget(_app(state));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 900));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-below-dot')), findsNothing);

    // A background chat receives tokens: AppState notifies, but the active
    // chat content did not change.
    final other = ChatSession(
      id: 'other',
      serverId: '',
      model: 'model',
      messages: [ChatMessage(id: 'o1', role: 'assistant', content: 'фоновый')],
    );
    state.data.chats.add(other);
    state.notifyListeners();
    await tester.pump();
    expect(find.byKey(const ValueKey('new-below-dot')), findsNothing);

    // A real new message in the visible chat brings the dot back.
    state.activeChat!.messages.add(
      ChatMessage(id: 'new', role: 'assistant', content: 'новый ответ'),
    );
    state.notifyListeners();
    await tester.pump();
    expect(find.byKey(const ValueKey('new-below-dot')), findsOneWidget);
  });
}
