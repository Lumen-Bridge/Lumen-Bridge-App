import '../api_exception.dart';
import '../chat_chunks.dart';
import '../models.dart';

enum SourceKind { remote, liteRt }

typedef SourceRef = ({SourceKind kind, String id});

abstract final class SourceResolver {
  static SourceRef resolve(ChatSession chat, ServerConfig? server) {
    if (chat.isLiteRt) {
      return (
        kind: SourceKind.liteRt,
        id: chat.serverId.substring(ChatSession.localPrefix.length),
      );
    }
    if (server == null) throw ApiException('Missing remote provider');
    return (kind: SourceKind.remote, id: server.id);
  }
}

class ProviderCapabilities {
  const ProviderCapabilities({
    required this.images,
    required this.structuredOutput,
    required this.tools,
    required this.bridgeJobs,
  });
  final bool images;
  final bool structuredOutput;
  final bool tools;
  final bool bridgeJobs;

  static const local = ProviderCapabilities(
    images: false,
    structuredOutput: false,
    tools: false,
    bridgeJobs: false,
  );

  factory ProviderCapabilities.remote(ServerConfig server, {bool? vision}) =>
      ProviderCapabilities(
        images: vision ?? true,
        structuredOutput: server.supportsStructuredOutput,
        tools: server.supportsMcp && server.hasMcp,
        bridgeJobs:
            server.supportsBridge && server.hasBridge && server.chatViaBridge,
      );
}

enum GenerationOperation { send, regenerate, continuation, resume }

/// Values crossing the provider boundary must not retain mutable chat state.
class GenerationRequest {
  GenerationRequest({
    required ChatSession chat,
    required this.source,
    required List<Map<String, dynamic>> history,
    this.operation = GenerationOperation.send,
    this.jobId,
    this.since = 0,
  }) : requestId = newId(),
       chatId = chat.id,
       model = chat.model,
       temperature = chat.temperature,
       topP = chat.topP,
       topK = chat.topK,
       repeatPenalty = chat.repeatPenalty,
       maxTokens = chat.maxTokens,
       responseFormat = chat.responseFormat,
       launch = chat.launch,
       history = List.unmodifiable(history.map(_freezeMap));

  final String requestId, chatId, model;
  final SourceRef source;
  final GenerationOperation operation;
  final String? jobId;
  final int since;
  final List<Map<String, dynamic>> history;
  final double temperature, topP, repeatPenalty;
  final int topK, maxTokens;
  final ResponseFormat responseFormat;
  final LaunchSettings launch;

  static Map<String, dynamic> _freezeMap(Map<String, dynamic> map) =>
      Map.unmodifiable(map.map((key, value) => MapEntry(key, _freeze(value))));
  static Object? _freeze(Object? value) => switch (value) {
    Map<String, dynamic> map => _freezeMap(map),
    List items => List<Object?>.unmodifiable(items.map(_freeze)),
    _ => value,
  };
}

/// Out-of-band updates must reach persistence even before the first token.
sealed class GenerationEvent {
  const GenerationEvent();
}

final class BridgeUnavailable extends GenerationEvent {
  const BridgeUnavailable(this.message);
  final String message;
}

final class JobStarted extends GenerationEvent {
  const JobStarted(this.id);
  final String id;
}

final class JobProgress extends GenerationEvent {
  const JobProgress(this.next);
  final int next;
}

final class RetryChanged extends GenerationEvent {
  const RetryChanged(this.retrying);
  final bool retrying;
}

/// One instance per request. ChatChunk carries text, reasoning, tool calls
/// and usage. Stream errors and done represent failure and completion.
abstract interface class InferenceProvider {
  Stream<ChatChunk> generate(
    GenerationRequest request,
    void Function(GenerationEvent) report,
  );
  Future<void> cancel();
  void close();
}
