import 'dart:async';
import 'dart:convert';

import 'sse_event.dart';
import 'sse_parser_base.dart';

/// A [StreamTransformer] that turns a stream of decoded text chunks into a
/// stream of [SseEvent]s, wrapping [SseParser].
///
/// Pause/resume/cancel propagate to the source subscription, and the parser's
/// internal line buffer survives arbitrary chunk boundaries — so this is safe
/// on raw network streams where a single SSE event may span many chunks.
class SseTransformer extends StreamTransformerBase<String, SseEvent> {
  const SseTransformer({
    this.onComment,
    this.onRetry,
    this.dispatchPendingOnDone = false,
  });

  /// Invoked for each comment line (a line beginning with `:`). The reported
  /// string is everything after the colon, unmodified.
  final void Function(String comment)? onComment;

  /// Invoked when a `retry:` field with an ASCII-digit value is received.
  final void Function(Duration retry)? onRetry;

  /// When true, a final event that arrived without its terminating blank line
  /// is still emitted when the source stream closes (lenient mode). Defaults to
  /// false, which discards an incomplete trailing block as the spec requires.
  final bool dispatchPendingOnDone;

  @override
  Stream<SseEvent> bind(Stream<String> stream) {
    late final StreamController<SseEvent> controller;
    StreamSubscription<String>? subscription;
    late final SseParser parser;

    controller = StreamController<SseEvent>(
      onListen: () {
        parser = SseParser(
          onEvent: controller.add,
          onComment: onComment,
          onRetry: onRetry,
        );
        subscription = stream.listen(
          (chunk) {
            // SseParser never throws, but guard so a pathological input still
            // surfaces as a stream error rather than an uncaught exception.
            try {
              parser.feed(chunk);
            } catch (error, stackTrace) {
              controller.addError(error, stackTrace);
            }
          },
          onError: controller.addError,
          onDone: () {
            parser.close(dispatchPending: dispatchPendingOnDone);
            controller.close();
          },
          cancelOnError: false,
        );
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () => subscription?.cancel(),
    );

    return controller.stream;
  }
}

/// Parses a stream of decoded SSE text into [SseEvent]s.
extension SseStringStreamParsing on Stream<String> {
  /// Transforms this stream of text chunks into [SseEvent]s.
  ///
  /// See [SseTransformer] for [onComment], [onRetry], and [dispatchPendingOnDone].
  Stream<SseEvent> parseSse({
    void Function(String comment)? onComment,
    void Function(Duration retry)? onRetry,
    bool dispatchPendingOnDone = false,
  }) =>
      transform(SseTransformer(
        onComment: onComment,
        onRetry: onRetry,
        dispatchPendingOnDone: dispatchPendingOnDone,
      ));
}

/// Decodes UTF-8 bytes and parses them into [SseEvent]s.
extension SseByteStreamParsing on Stream<List<int>> {
  /// Decodes this byte stream as UTF-8 (tolerating multi-byte sequences split
  /// across chunks) and parses the result into [SseEvent]s.
  ///
  /// This is the typical entry point for an HTTP response body
  /// (`response.stream.parseSse()`).
  Stream<SseEvent> parseSse({
    void Function(String comment)? onComment,
    void Function(Duration retry)? onRetry,
    bool dispatchPendingOnDone = false,
    bool allowMalformed = true,
  }) =>
      // `cast` normalises the element type (e.g. a `Stream<Uint8List>` from
      // `utf8.encode` or dart:io) so the UTF-8 decoder binds cleanly.
      cast<List<int>>()
          .transform(Utf8Decoder(allowMalformed: allowMalformed))
          .parseSse(
            onComment: onComment,
            onRetry: onRetry,
            dispatchPendingOnDone: dispatchPendingOnDone,
          );
}
