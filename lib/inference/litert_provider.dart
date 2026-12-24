import 'dart:async';

import '../chat_chunks.dart';
import '../litert_lm.dart';
import 'contracts.dart';

class LiteRtProvider implements InferenceProvider {
  String? _id;
  @override
  Stream<ChatChunk> generate(
    GenerationRequest request,
    void Function(GenerationEvent) report,
  ) {
    _id = request.requestId;
    return LiteRtLm.instance.generate(request);
  }

  @override
  Future<void> cancel() async {
    final id = _id;
    _id = null;
    if (id != null) await LiteRtLm.instance.stop(id);
  }

  @override
  void close() => unawaited(cancel());
}
