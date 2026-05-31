import 'sse_event.dart';

const int _lf = 0x0A; // \n
const int _cr = 0x0D; // \r
const int _colon = 0x3A; // :
const int _space = 0x20; // (one optional space after the colon)
const int _bom = 0xFEFF; // byte-order mark
const int _nul = 0x00;
const int _zero = 0x30;
const int _nine = 0x39;

/// A streaming, push-based Server-Sent Events parser.
///
/// Feed it decoded text chunks of arbitrary size with [feed]; it buffers
/// incomplete lines internally and invokes [onEvent] each time a full event is
/// dispatched (a blank line after one or more `data` fields). It never throws
/// on malformed input — unparseable fields are ignored per the spec.
///
/// This is the low-level primitive. For a `Stream`-based API use the
/// `parseSse()` extensions or [SseTransformer]; both wrap this class.
///
/// ### Spec conformance (WHATWG HTML §9.2.6 "Interpreting an event stream")
/// - Line terminators: `\n`, `\r`, and `\r\n` — including a `\r\n` split across
///   two [feed] calls.
/// - A single leading U+FEFF byte-order mark is stripped from the stream start.
/// - Lines beginning with `:` are comments (reported via [onComment]).
/// - A field is `name:value`; one optional space after the colon is removed. A
///   line with no colon is a field whose name is the whole line and value `""`.
/// - `data` fields accumulate and join with `\n`. `event` sets the type.
/// - `id` sets the persistent last-event-id buffer unless it contains NUL.
/// - `retry` must be ASCII digits only; reported via [onRetry].
/// - Unknown fields are ignored.
class SseParser {
  SseParser({
    void Function(SseEvent event)? onEvent,
    void Function(String comment)? onComment,
    void Function(Duration retry)? onRetry,
  })  : _onEvent = onEvent,
        _onComment = onComment,
        _onRetry = onRetry;

  final void Function(SseEvent event)? _onEvent;
  final void Function(String comment)? _onComment;
  final void Function(Duration retry)? _onRetry;

  // Current incomplete line, accumulated across feeds via a StringBuffer so a
  // line spanning many chunks stays O(n) rather than O(n^2).
  final StringBuffer _line = StringBuffer();
  bool _lineHasContent = false;

  // Per-event accumulation, reset on every dispatch.
  String _data = '';
  int _dataFieldCount = 0;
  String? _eventType;

  // Persists across events, per the spec's "last event ID" buffer.
  String? _lastEventId;

  // True until the first code unit of the stream is inspected (for BOM).
  bool _atStart = true;

  // The previous code unit was a lone CR that terminated a line; if the next
  // code unit is LF it belongs to that CRLF and must be swallowed. Persists
  // across [feed] calls so a CRLF split on the chunk boundary is handled.
  bool _pendingCr = false;

  /// Feeds a chunk of decoded text into the parser. Safe to call with empty,
  /// partial, or multi-event chunks.
  void feed(String chunk) {
    if (chunk.isEmpty) return;
    var i = 0;
    if (_atStart) {
      _atStart = false;
      if (chunk.codeUnitAt(0) == _bom) i = 1;
    }
    for (; i < chunk.length; i++) {
      final c = chunk.codeUnitAt(i);
      if (_pendingCr) {
        _pendingCr = false;
        if (c == _lf) continue; // swallow the LF half of a CRLF
      }
      if (c == _lf) {
        _endLine();
      } else if (c == _cr) {
        _endLine();
        _pendingCr = true;
      } else {
        _line.writeCharCode(c);
        _lineHasContent = true;
      }
    }
  }

  /// Signals end-of-stream.
  ///
  /// When [dispatchPending] is true, a final event that arrived without its
  /// terminating blank line is still dispatched (lenient mode — matches a
  /// `LineSplitter` that emits an unterminated final line). When false
  /// (default) any incomplete trailing block is discarded, as the spec
  /// requires. Either way the parser is left reset and reusable.
  void close({bool dispatchPending = false}) {
    if (dispatchPending) {
      if (_lineHasContent) {
        final last = _line.toString();
        _line.clear();
        _lineHasContent = false;
        _processLine(last);
      }
      _dispatch();
    }
    reset();
  }

  /// Clears all parser state, including the persistent last-event-id, so the
  /// instance can be reused for a fresh stream.
  void reset() {
    _line.clear();
    _lineHasContent = false;
    _data = '';
    _dataFieldCount = 0;
    _eventType = null;
    _lastEventId = null;
    _atStart = true;
    _pendingCr = false;
  }

  void _endLine() {
    final line = _line.toString();
    _line.clear();
    _lineHasContent = false;
    _processLine(line);
  }

  void _processLine(String line) {
    if (line.isEmpty) {
      _dispatch();
      return;
    }
    if (line.codeUnitAt(0) == _colon) {
      // Comment. The spec leaves the remainder untouched (no space-stripping).
      _onComment?.call(line.substring(1));
      return;
    }
    final colon = line.indexOf(':');
    if (colon == -1) {
      _processField(line, '');
      return;
    }
    final field = line.substring(0, colon);
    var value = line.substring(colon + 1);
    if (value.isNotEmpty && value.codeUnitAt(0) == _space) {
      value = value.substring(1);
    }
    _processField(field, value);
  }

  void _processField(String field, String value) {
    switch (field) {
      case 'data':
        _data = _dataFieldCount == 0 ? value : '$_data\n$value';
        _dataFieldCount++;
      case 'event':
        _eventType = value;
      case 'id':
        // The spec ignores only id values that contain a NULL character.
        if (!_containsNul(value)) {
          _lastEventId = value;
        }
      case 'retry':
        if (_isAsciiDigits(value)) {
          _onRetry?.call(Duration(milliseconds: int.parse(value)));
        }
      // Any other field name is ignored per spec.
    }
  }

  void _dispatch() {
    if (_dataFieldCount == 0) {
      // No data this block: reset the event type buffer and emit nothing.
      _eventType = null;
      return;
    }
    final event = SseEvent(
      id: _lastEventId,
      event: (_eventType == null || _eventType!.isEmpty) ? null : _eventType,
      data: _data,
    );
    _data = '';
    _dataFieldCount = 0;
    _eventType = null;
    _onEvent?.call(event);
  }

  static bool _containsNul(String s) {
    for (var i = 0; i < s.length; i++) {
      if (s.codeUnitAt(i) == _nul) return true;
    }
    return false;
  }

  static bool _isAsciiDigits(String s) {
    if (s.isEmpty) return false;
    for (var i = 0; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (c < _zero || c > _nine) return false;
    }
    return true;
  }
}
