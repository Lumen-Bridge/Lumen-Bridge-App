import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lm_chat/api.dart';
import 'package:lm_chat/generation_controller.dart';
import 'package:lm_chat/inference/context_builder.dart';
import 'package:lm_chat/inference/contracts.dart';
import 'package:lm_chat/models.dart';
import 'package:lm_chat/modes/chat_mode.dart';

class _Provider implements InferenceProvider {
  final input = StreamController<ChatChunk>();
  GenerationRequest? request;
  late void Function(GenerationEvent) report;
  int stops = 0;
  int closes = 0;

  @override
  Stream<ChatChunk> generate(
    GenerationRequest request,
    void Function(GenerationEvent) report,
  ) {
    this.request = request;
    this.report = report;
    return input.stream;
  }

  @override
  Future<void> cancel() async {
    stops++;
  }

  @override
  void close() {
    closes++;
  }
}

void main() {
  final server = ServerConfig(
    id: 'pc',
    name: 'PC',
    baseUrl: 'http://localhost',
  );
  late ChatSession chat;
  late ChatMessage answer;
  late GenerationController controller;
  final providers = <_Provider>[];
  setUp(() {
    providers.clear();
    controller = GenerationController(
      providerFactory: (_) {
        final provider = _Provider();
        providers.add(provider);
        return provider;
      },
    );
    answer = ChatMessage(id: 'a', role: 'assistant', content: 'partial');
    chat = ChatSession(
      id: 'chat',
      serverId: 'pc',
      model: 'original',
      messages: [
        ChatMessage(id: 'u', role: 'user', content: 'question'),
        answer,
      ],
    );
  });
  tearDown(() => controller.dispose());

  Stream<ChatChunk> begin(
    ChatSession session, {
    List<Map<String, dynamic>> history = const [],
  }) => controller.begin(
    server: server,
    chat: session,
    placeholder: answer,
    history: history,
    onBridgeUnsupported: (_) => fail('unexpected fallback'),
  );

  test('stop during preparation does not start the transport', () async {
    final stream = begin(chat);
    controller.stop(chat.id);
    expect(await stream.toList(), isEmpty);
    controller.finish(chat.id);
    expect(providers.single.request, isNull);
    expect(providers.single.closes, 1);
  });

  test('model and nested content are frozen before listening', () async {
    final part = {'type': 'text', 'text': 'before'};
    final stream = begin(
      chat,
      history: [
        {
          'role': 'user',
          'content': [part],
        },
      ],
    );
    chat.model = 'changed';
    part['text'] = 'after';
    final result = stream.toList();
    final provider = providers.single;
    final request = provider.request!;
    expect(request.model, 'original');
    final content = request.history.single['content'] as List;
    expect(content.single['text'], 'before');
    expect(() => content.single['text'] = 'changed', throwsUnsupportedError);
    await provider.input.close();
    await result;
    expect(provider.closes, 1);
  });

  test(
    'stopped chat ignores queued text and late metadata across restarts',
    () async {
      final first = begin(chat).toList();
      expect(() => begin(chat), throwsStateError);
      final old = providers.single;
      old.input.add(const ChatChunk('late', ''));
      controller.stop(chat.id);
      controller.stop(chat.id);
      expect(await first, isEmpty);
      controller.finish(chat.id);
      final next = begin(chat).toList();
      old.report(const JobStarted('stale'));
      expect(answer.jobId, isNull);
      expect(old.stops, 1);
      expect(old.closes, 1);
      final fresh = providers.last;
      expect(fresh.request!.requestId, isNot(old.request!.requestId));
      fresh.input.add(const ChatChunk('new', ''));
      await fresh.input.close();
      expect((await next).single.content, 'new');
    },
  );

  test(
    'parallel remote and local streams have independent lifetimes',
    () async {
      final local = ChatSession(
        id: 'local',
        serverId: 'litert-lm:weights',
        model: 'test',
      );
      final first = begin(chat).toList();
      final second = begin(local).toList();
      expect(providers.first.request!.source, (
        kind: SourceKind.remote,
        id: 'pc',
      ));
      expect(providers.last.request!.source, (
        kind: SourceKind.liteRt,
        id: 'weights',
      ));
      controller.stop(local.id);
      expect(await second, isEmpty);
      providers.first.input.add(const ChatChunk('ok', ''));
      await providers.first.input.close();
      expect((await first).single.content, 'ok');
      expect(providers.first.stops, 0);
    },
  );

  test('provider error reaches listener and closes once', () async {
    final failure = ApiException('failed');
    final result = expectLater(
      begin(chat),
      emitsInOrder([emitsError(same(failure)), emitsDone]),
    );
    providers.single.input.addError(failure);
    await result;
    controller.finish(chat.id);
    expect(providers.single.closes, 1);
  });

  test('mode bridge resume sends no instructions or tool request', () async {
    chat.mode = ModeBinding(
      id: 'example',
      version: '1',
      schemaVersion: 1,
      settings: {'topic': 'private'},
    );
    answer.jobId = 'job';
    final stream = controller.attachBridgeJob(
      server: server,
      chat: chat,
      message: answer,
      since: 8,
      onSeq: (_) {},
    );
    final result = stream.toList();
    final provider = providers.single;
    expect(provider.request!.operation, GenerationOperation.resume);
    expect(provider.request!.history, isEmpty);
    expect(provider.request!.allowTools, isFalse);
    expect(provider.request!.since, 8);
    await provider.input.close();
    await result;
    expect(chat.messages, hasLength(2));
  });

  test('resume preserves job and cursor, ignores progress after end', () async {
    answer.jobId = 'job';
    var cursor = 7;
    final result = controller
        .attachBridgeJob(
          server: server,
          chat: chat,
          message: answer,
          since: cursor,
          onSeq: (seq) => cursor = seq,
        )
        .toList();
    final provider = providers.single;
    expect(provider.request!.operation, GenerationOperation.resume);
    expect(provider.request!.jobId, 'job');
    expect(provider.request!.since, 7);
    provider.report(const JobProgress(8));
    await provider.input.close();
    await result;
    provider.report(const JobProgress(9));
    expect(cursor, 8);
  });

  test('only continuation includes the target answer', () {
    chat.systemPrompt = ' prompt ';
    expect(ContextBuilder.history(chat, answer), [
      {'role': 'system', 'content': 'prompt'},
      {'role': 'user', 'content': 'question'},
    ]);
    expect(ContextBuilder.continuation(chat, answer).last, {
      'role': 'assistant',
      'content': 'partial',
    });
    expect(
      ContextBuilder.continuation(
        chat,
        answer,
        asInstruction: true,
      ).last['role'],
      'user',
    );
  });
}
