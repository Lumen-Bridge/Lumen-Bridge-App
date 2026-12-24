import 'dart:async';

import '../chat_chunks.dart';
import 'contracts.dart';

/// Registers immediately, but starts the transport only after model loading.
/// A cancelled handle cannot deliver buffered chunks or late job metadata.
class GenerationHandle {
  GenerationHandle(this.request, this._provider, this._report) {
    _output.onListen = _start;
    _output.onPause = () => _input?.pause();
    _output.onResume = () => _input?.resume();
    _output.onCancel = () {
      if (!_ended) cancel();
    };
  }
  final GenerationRequest request;
  final InferenceProvider _provider;
  final void Function(GenerationEvent) _report;
  final _output = StreamController<ChatChunk>();
  StreamSubscription<ChatChunk>? _input;
  bool _ended = false;
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  Stream<ChatChunk> get stream => _output.stream.where((_) => !_cancelled);

  void _start() {
    if (_ended) return;
    try {
      final source = _provider.generate(request, (event) {
        if (!_ended) _report(event);
      });
      _input = source.listen(
        (chunk) {
          if (!_ended) _output.add(chunk);
        },
        onError: (Object error, StackTrace stack) {
          if (_ended) return;
          _output.addError(error, stack);
          close();
        },
        onDone: close,
        cancelOnError: true,
      );
    } catch (error, stack) {
      _output.addError(error, stack);
      close();
    }
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    if (!_ended && _input != null) unawaited(_provider.cancel());
    close();
  }

  void close() {
    if (_ended) return;
    _ended = true;
    unawaited(_input?.cancel());
    _provider.close();
    unawaited(_output.close());
  }
}
