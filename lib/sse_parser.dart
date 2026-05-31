/// A minimal, dependency-free, spec-compliant Server-Sent Events (SSE) parser.
///
/// Two layers:
/// - [SseParser] — a push-based core: `feed(chunk)` decoded text, get events
///   via callbacks. Reusable in any context, no `Stream` required.
/// - [SseTransformer] and the `parseSse()` extensions — a `Stream`-based API
///   for HTTP response bodies and other byte/text streams.
///
/// Modelled on the WHATWG HTML event-stream interpretation and the TypeScript
/// `eventsource-parser`. Pure Dart: works in Flutter apps and on the server.
library;

export 'src/sse_event.dart';
export 'src/sse_parser_base.dart';
export 'src/sse_transformer.dart';
