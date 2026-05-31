/// A single Server-Sent Event dispatched by an [SseParser].
///
/// Per the WHATWG HTML "server-sent events" section, an event is dispatched when
/// a blank line is reached and at least one `data` field was present in the
/// block. A block with only comments, an `id`, an `event` type, or a `retry`
/// never produces an [SseEvent].
class SseEvent {
  const SseEvent({this.id, this.event, required this.data});

  /// The most recent `id` field value seen on the stream so far.
  ///
  /// This mirrors the spec's persistent "last event ID" buffer: it carries
  /// across events until a new `id` field changes it, so an event with no `id`
  /// field still reports the id set by an earlier event. `null` until the first
  /// valid `id` field is received. A field value containing a NULL character is
  /// ignored per spec and does not change this value.
  final String? id;

  /// The `event` field value, or `null` when the block used the default type
  /// (`message`). An empty `event:` value is normalised to `null`.
  final String? event;

  /// The event payload: every `data` field in the block joined with a single
  /// `\n`, with no trailing newline. For LLM streams this is typically a JSON
  /// string (or the `[DONE]` sentinel) the caller decodes.
  final String data;

  @override
  bool operator ==(Object other) =>
      other is SseEvent &&
      other.id == id &&
      other.event == event &&
      other.data == data;

  @override
  int get hashCode => Object.hash(id, event, data);

  @override
  String toString() =>
      'SseEvent(id: $id, event: $event, data: ${data.length} chars)';
}
