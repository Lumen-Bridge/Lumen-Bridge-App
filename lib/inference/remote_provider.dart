import '../api.dart';
import '../models.dart';
import 'contracts.dart';

/// Capability probes are shared across requests, transport clients are not.
class BridgeCache {
  final disabled = <String>{};
  final checked = <String>{};
  void reset(String id) {
    disabled.remove(id);
    checked.remove(id);
  }
}

class RemoteProvider implements InferenceProvider {
  RemoteProvider(this._profile, this.client, this.cache);

  final ServerConfig _profile;
  final LmClient client;
  final BridgeCache cache;
  bool _closed = false;

  @override
  Future<void> cancel() => client.abort();

  @override
  void close() {
    _closed = true;
    client.close();
  }

  @override
  Stream<ChatChunk> generate(
    GenerationRequest request,
    void Function(GenerationEvent) report,
  ) async* {
    if (_closed) return;
    // Loading the model can update the detected protocol and relay route.
    final server = _profile.clone()..relayActive = _profile.relayActive;
    if (request.operation == GenerationOperation.resume) {
      yield* client.streamBridgeJob(
        server,
        request.jobId!,
        since: request.since,
        onSeq: (n) => report(JobProgress(n)),
        onRetryChanged: (v) => report(RetryChanged(v)),
      );
      return;
    }
    final history = request.history;
    final capabilities = ProviderCapabilities.remote(server);
    void onBridgeUnsupported(String message) =>
        report(BridgeUnavailable(message));
    // External providers have no LM Studio bridge, model loader or MCP
    // integrations: stream through the protocol-specific adapter directly.
    if (server.isExternal) {
      yield* client.streamChat(
        server: server,
        model: request.model,
        messages: history,
        temperature: request.temperature,
        topP: request.topP,
        maxTokens: request.maxTokens,
        format: request.responseFormat,
      );
      return;
    }

    // Tools are only executed by the native endpoint; bridge jobs and
    // structured output stay on the OpenAI-compatible one.
    final useMcp =
        request.allowTools &&
        capabilities.tools &&
        !request.responseFormat.isStructured;
    if (useMcp) {
      yield* client.streamChatWithMcp(
        server: server,
        model: request.model,
        messages: history,
        integrationId: server.mcpIntegrationId.trim(),
        temperature: request.temperature,
        topP: request.topP,
        topK: request.topK,
        repeatPenalty: request.repeatPenalty,
        maxTokens: request.maxTokens,
        contextLength: request.launch.contextLength,
      );
      return;
    }

    var useBridge =
        capabilities.bridgeJobs && !cache.disabled.contains(server.id);
    if (useBridge && !cache.checked.contains(server.id)) {
      cache.checked.add(server.id);
      try {
        final health = await client.bridgeHealth(server);
        if (!health.supportsChat) {
          cache.disabled.add(server.id);
          useBridge = false;
          onBridgeUnsupported(
            'Мостик не поддерживает чат — обновите lms_gpu_bridge.py, '
            'чтобы ответ готовился в фоне.',
          );
        }
      } catch (_) {
        // Old/unreachable /health: try /chat and keep the 404 fallback.
      }
    }
    if (_closed) return;
    if (useBridge) {
      var started = false;
      try {
        await for (final chunk in client.streamChatViaBridge(
          server: server,
          model: request.model,
          messages: history,
          temperature: request.temperature,
          topP: request.topP,
          topK: request.topK,
          repeatPenalty: request.repeatPenalty,
          maxTokens: request.maxTokens,
          format: request.responseFormat,
          ttlSeconds: request.launch.ttlSeconds,
          onJob: (job) => report(JobStarted(job)),
          onSeq: (next) => report(JobProgress(next)),
          onRetryChanged: (retrying) => report(RetryChanged(retrying)),
        )) {
          started = true;
          yield chunk;
        }
        return;
      } on BridgeChatUnsupported {
        if (started) rethrow;
        cache.disabled.add(server.id);
        onBridgeUnsupported(
          'Мостик не поддерживает чат — обновите lms_gpu_bridge.py, '
          'чтобы ответ готовился в фоне.',
        );
      } on ApiException catch (error) {
        // LM Studio now requires a token, but the bridge was started without
        // one. Nothing was generated yet, so answer through the direct API.
        if (started || !error.message.contains('LMS_API_KEY')) rethrow;
        cache.disabled.add(server.id);
        onBridgeUnsupported(
          'Мостик не передаёт токен LM Studio — чат идёт напрямую.',
        );
      }
    }
    if (_closed) return;
    yield* client.streamChat(
      server: server,
      model: request.model,
      messages: history,
      temperature: request.temperature,
      topP: request.topP,
      topK: request.topK,
      repeatPenalty: request.repeatPenalty,
      maxTokens: request.maxTokens,
      format: request.responseFormat,
      ttlSeconds: request.launch.ttlSeconds,
    );
  }
}
