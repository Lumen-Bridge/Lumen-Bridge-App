import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/plugin_client.dart';
import 'package:lm_chat/widgets/tool_approval_host.dart';

ToolApprovalRequest _request({
  String id = 'a-1',
  String tool = 'fs_delete',
  String risk = 'high',
  DateTime? expiresAt,
}) => ToolApprovalRequest(
  serverId: 'server',
  serverName: 'Мой ПК',
  approval: ToolApproval(
    id: id,
    tool: tool,
    risk: risk,
    summary: 'Move to trash: mcp-test.txt',
    details: const {'path': 'mcp-test.txt'},
    origin: 'mcp',
    expiresAt: expiresAt ?? DateTime.now().add(const Duration(seconds: 60)),
  ),
);

void main() {
  testWidgets('shows the approval dialog and sends allow', (tester) async {
    final controller = StreamController<ToolApprovalRequest>();
    addTearDown(controller.close);
    final decisions = <bool>[];
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('home')),
        builder: (context, child) => ToolApprovalHost(
          requests: controller.stream,
          navigatorKey: navigatorKey,
          onRespond: (request, {required bool allow}) async {
            decisions.add(allow);
            return true;
          },
          child: child!,
        ),
      ),
    );

    controller.add(_request());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Подтверждение инструмента'), findsOneWidget);
    expect(find.textContaining('Удаление'), findsOneWidget);
    expect(find.textContaining('fs_delete'), findsOneWidget);
    expect(find.text('Высокий риск'), findsOneWidget);
    expect(find.textContaining('mcp-test.txt'), findsWidgets);

    await tester.tap(find.text('Разрешить'));
    await tester.pumpAndSettle();

    expect(decisions, [true]);
    expect(find.text('Подтверждение инструмента'), findsNothing);
  });

  testWidgets('deny sends allow: false', (tester) async {
    final controller = StreamController<ToolApprovalRequest>();
    addTearDown(controller.close);
    final decisions = <bool>[];
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('home')),
        builder: (context, child) => ToolApprovalHost(
          requests: controller.stream,
          navigatorKey: navigatorKey,
          onRespond: (request, {required bool allow}) async {
            decisions.add(allow);
            return true;
          },
          child: child!,
        ),
      ),
    );

    controller.add(_request(risk: 'medium'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Высокий риск'), findsNothing);
    await tester.tap(find.text('Запретить'));
    await tester.pumpAndSettle();

    expect(decisions, [false]);
  });

  testWidgets('an expired approval is not shown', (tester) async {
    final controller = StreamController<ToolApprovalRequest>();
    addTearDown(controller.close);
    final navigatorKey = GlobalKey<NavigatorState>();

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('home')),
        builder: (context, child) => ToolApprovalHost(
          requests: controller.stream,
          navigatorKey: navigatorKey,
          onRespond: (request, {required bool allow}) async => true,
          child: child!,
        ),
      ),
    );

    controller.add(
      _request(expiresAt: DateTime.now().subtract(const Duration(seconds: 1))),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(find.text('Подтверждение инструмента'), findsNothing);
  });
}
