import 'api.dart';
import 'inference/contracts.dart';
import 'inference/generation_handle.dart';
import 'inference/litert_provider.dart';
import 'inference/remote_provider.dart';
import 'models.dart';

class GenerationController {
  GenerationController({
    LmClient Function()? clientFactory,
    this.providerFactory,
  }) : _clientFactory = clientFactory ?? LmClient.new;

  final LmClient Function() _clientFactory;
  final InferenceProvider Function(SourceRef)? providerFactory;
  final _running = <String, GenerationHandle>{};
  final _bridge = BridgeCache();

  bool isGenerating(String chatId) => _running.containsKey(chatId);
  bool isAborted(String chatId) => _running[chatId]?.cancelled ?? false;
  void resetBridgeForServer(String serverId) => _bridge.reset(serverId);

  Stream<ChatChunk> begin({
    required ServerConfig? server,
    required ChatSession chat,
    required ChatMessage placeholder,
    required List<Map<String, dynamic>> history,
    required void Function(String message) onBridgeUnsupported,
    void Function()? onJobChanged,
    void Function(bool)? onRetryChanged,
    GenerationOperation operation = GenerationOperation.send,
    LiteRtMode liteRtMode = LiteRtMode.cpu,
  }) {
    final request = GenerationRequest(
      chat: chat,
      source: SourceResolver.resolve(chat, server),
      history: history,
      operation: operation,
      liteRtMode: liteRtMode,
    );
    return _register(request, server, (event) {
      switch (event) {
        case BridgeUnavailable():
          onBridgeUnsupported(event.message);
        case JobStarted():
          placeholder.jobId = event.id;
          placeholder.jobServerId = request.source.id;
          placeholder.jobSeq = 0;
          onJobChanged?.call();
        case JobProgress():
          placeholder.jobSeq = event.next;
        case RetryChanged():
          onRetryChanged?.call(event.retrying);
      }
    });
  }

  Stream<ChatChunk> attachBridgeJob({
    required ServerConfig server,
    required ChatSession chat,
    required ChatMessage message,
    required int since,
    required void Function(int next) onSeq,
    void Function(bool)? onRetryChanged,
  }) {
    if (chat.isLiteRt || message.jobId == null) {
      throw StateError('Invalid bridge job');
    }
    final request = GenerationRequest(
      chat: chat,
      source: SourceResolver.resolve(chat, server),
      history: const [],
      operation: GenerationOperation.resume,
      jobId: message.jobId,
      since: since,
    );
    return _register(request, server, (event) {
      if (event is JobProgress) onSeq(event.next);
      if (event is RetryChanged) onRetryChanged?.call(event.retrying);
    });
  }

  Stream<ChatChunk> _register(
    GenerationRequest request,
    ServerConfig? server,
    void Function(GenerationEvent) report,
  ) {
    if (isGenerating(request.chatId)) {
      throw StateError('Chat already generating');
    }
    final provider =
        providerFactory?.call(request.source) ??
        switch (request.source.kind) {
          SourceKind.liteRt => LiteRtProvider(),
          SourceKind.remote => RemoteProvider(
            server!,
            _clientFactory(),
            _bridge,
          ),
        };
    final handle = GenerationHandle(request, provider, report);
    _running[request.chatId] = handle;
    return handle.stream;
  }

  void finish(String chatId) => _running.remove(chatId)?.close();
  void stop(String chatId) => _running[chatId]?.cancel();

  void dispose() {
    for (final handle in _running.values) {
      handle.close();
    }
    _running.clear();
  }
}
