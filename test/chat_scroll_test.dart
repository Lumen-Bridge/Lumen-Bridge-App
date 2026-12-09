import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/chat_scroll_memory.dart';
import 'package:lm_chat/widgets/chat_viewport.dart';

Widget _viewport({
  required ChatScrollMemory memory,
  String chatId = 'a',
  int revision = 0,
  int itemCount = 30,
  ChatViewportController? controller,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ChatViewport(
        key: ValueKey(chatId),
        chatId: chatId,
        memory: memory,
        revision: revision,
        itemCount: itemCount,
        controller: controller,
        padding: EdgeInsets.zero,
        itemBuilder: (context, index) => SizedBox(
          height: index == itemCount - 1 ? 200 + revision * 10.0 : 120,
          child: Text('msg$index'),
        ),
      ),
    ),
  );
}

Future<void> _setSize(WidgetTester tester) async {
  tester.view.physicalSize = const Size(800, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('scrolled up position survives streaming tokens', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isFalse);
    final before = tester.getTopLeft(find.text('msg25')).dy;

    await tester.pumpWidget(_viewport(memory: memory, revision: 1));
    await tester.pumpAndSettle();

    final after = tester.getTopLeft(find.text('msg25')).dy;
    expect(after, closeTo(before, 1));
    expect(
      tester.state<ChatViewportState>(find.byType(ChatViewport)).following,
      isFalse,
    );
  });

  testWidgets('a small drag inside the 24 px zone detaches', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 20));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isFalse);
    expect(
      state.maxScrollExtent - state.scrollOffset,
      lessThan(24),
      reason: 'the test must detach inside the old threshold zone',
    );
    expect(find.byTooltip('Вниз'), findsOneWidget);

    final before = tester.getTopLeft(find.text('msg29')).dy;
    await tester.pumpWidget(_viewport(memory: memory, revision: 1));
    await tester.pumpAndSettle();

    expect(
      tester.state<ChatViewportState>(find.byType(ChatViewport)).following,
      isFalse,
    );
    expect(tester.getTopLeft(find.text('msg29')).dy, closeTo(before, 1));
  });

  testWidgets('at the bottom keeps following new content', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isTrue);
    final oldMax = state.maxScrollExtent;

    await tester.pumpWidget(_viewport(memory: memory, revision: 1));
    await tester.pumpAndSettle();

    expect(state.maxScrollExtent, greaterThan(oldMax));
    expect(state.scrollOffset, closeTo(state.maxScrollExtent, 1));
    expect(find.text('msg29'), findsOneWidget);
  });

  testWidgets('jump button returns to the bottom', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Вниз'), findsOneWidget);

    await tester.tap(find.byTooltip('Вниз'));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isTrue);
    expect(state.scrollOffset, closeTo(state.maxScrollExtent, 1));
    expect(find.byTooltip('Вниз'), findsNothing);
  });

  testWidgets('per-chat memory restores a reading position', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 350));
    final saved = memory.read('a');
    expect(saved, isNotNull);
    expect(saved!.atBottom, isFalse);

    await tester.pumpWidget(_viewport(memory: memory, chatId: 'b'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_viewport(memory: memory, chatId: 'a'));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isFalse);
    expect(state.scrollOffset, closeTo(saved.offset, 1));
  });

  testWidgets('a chat left at the bottom opens at the bottom', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 350));

    await tester.pumpWidget(_viewport(memory: memory, chatId: 'b'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(_viewport(memory: memory, chatId: 'a'));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isTrue);
    expect(state.scrollOffset, closeTo(state.maxScrollExtent, 1));
  });

  testWidgets('controller scrolls to the bottom after sending', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory();
    final controller = ChatViewportController();
    await tester.pumpWidget(_viewport(memory: memory, controller: controller));
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(controller.following, isFalse);

    controller.scrollToBottom();
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.following, isTrue);
    expect(state.scrollOffset, closeTo(state.maxScrollExtent, 1));
  });

  testWidgets('an out-of-range saved offset is clamped', (tester) async {
    await _setSize(tester);
    final memory = ChatScrollMemory()
      ..save('a', atBottom: false, offset: 999999);
    await tester.pumpWidget(_viewport(memory: memory));
    await tester.pumpAndSettle();

    final state = tester.state<ChatViewportState>(find.byType(ChatViewport));
    expect(state.scrollOffset, lessThanOrEqualTo(state.maxScrollExtent));
  });

  test('the memory map is capped and evicts the oldest chat', () {
    final memory = ChatScrollMemory(maxEntries: 2);
    memory.save('a', atBottom: false, offset: 10);
    memory.save('b', atBottom: false, offset: 20);
    // Saving "a" again makes it the most recent entry.
    memory.save('a', atBottom: false, offset: 15);
    memory.save('c', atBottom: false, offset: 30);

    expect(memory.read('b'), isNull);
    expect(memory.read('a')!.offset, 15);
    expect(memory.read('c')!.offset, 30);
  });
}
