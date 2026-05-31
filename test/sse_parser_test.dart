import 'dart:convert';

import 'package:sse_parser/sse_parser.dart';
import 'package:test/test.dart';

/// Feeds [input] in one shot through the push parser and returns the events.
List<SseEvent> parseAll(
  String input, {
  bool dispatchPending = false,
  void Function(String)? onComment,
  void Function(Duration)? onRetry,
}) {
  final events = <SseEvent>[];
  final parser = SseParser(
    onEvent: events.add,
    onComment: onComment,
    onRetry: onRetry,
  );
  parser.feed(input);
  parser.close(dispatchPending: dispatchPending);
  return events;
}

void main() {
  group('basic dispatch', () {
    test('single data event', () {
      final events = parseAll('data: hello\n\n');
      expect(events, hasLength(1));
      expect(events.single.data, 'hello');
      expect(events.single.event, isNull);
      expect(events.single.id, isNull);
    });

    test('named event type', () {
      final events = parseAll('event: ping\ndata: hi\n\n');
      expect(events.single.event, 'ping');
      expect(events.single.data, 'hi');
    });

    test('empty event value normalises to null (default type)', () {
      expect(parseAll('event:\ndata: x\n\n').single.event, isNull);
    });

    test('multi-line data joins with a single \\n, no trailing newline', () {
      expect(parseAll('data: a\ndata: b\ndata: c\n\n').single.data, 'a\nb\nc');
    });

    test('two empty data fields produce a single newline', () {
      expect(parseAll('data\ndata\n\n').single.data, '\n');
    });

    test('multiple events in one input', () {
      final events = parseAll('data: one\n\ndata: two\n\n');
      expect(events.map((e) => e.data), ['one', 'two']);
    });

    test('a block without any data field dispatches nothing', () {
      expect(parseAll('event: ping\n\n'), isEmpty);
      expect(parseAll('id: 7\n\n'), isEmpty);
    });
  });

  group('field parsing', () {
    test('strips exactly one optional leading space after the colon', () {
      expect(parseAll('data: hello\n\n').single.data, 'hello');
      expect(parseAll('data:hello\n\n').single.data, 'hello');
      expect(parseAll('data:  hello\n\n').single.data, ' hello');
    });

    test('colon-less line is a field name with an empty value', () {
      expect(parseAll('data\n\n').single.data, '');
    });

    test('unknown fields are ignored', () {
      final events = parseAll('foo: bar\ndata: x\nbaz\n\n');
      expect(events.single.data, 'x');
    });

    test('value may itself contain colons', () {
      expect(parseAll('data: a:b:c\n\n').single.data, 'a:b:c');
    });
  });

  group('comments', () {
    test('lines starting with colon are comments, not events', () {
      final comments = <String>[];
      final events = parseAll(': keep-alive\ndata: x\n\n',
          onComment: comments.add);
      expect(events.single.data, 'x');
      expect(comments, [' keep-alive']);
    });

    test('comment-only block dispatches nothing', () {
      expect(parseAll(': just a comment\n\n'), isEmpty);
    });
  });

  group('id field', () {
    test('id persists across events until changed', () {
      final events = parseAll('id: 1\ndata: a\n\ndata: b\n\nid: 2\ndata: c\n\n');
      expect(events.map((e) => e.id), ['1', '1', '2']);
    });

    test('id containing a NULL character is ignored', () {
      final events = parseAll('id: a\u0000b\ndata: x\n\n');
      expect(events.single.id, isNull);
    });
  });

  group('retry field', () {
    test('ASCII-digit retry is reported as a Duration', () {
      Duration? retry;
      parseAll('retry: 2500\ndata: x\n\n', onRetry: (d) => retry = d);
      expect(retry, const Duration(milliseconds: 2500));
    });

    test('non-numeric retry is ignored', () {
      var called = false;
      parseAll('retry: soon\ndata: x\n\n', onRetry: (_) => called = true);
      expect(called, isFalse);
    });
  });

  group('line terminators', () {
    test('CRLF', () {
      expect(parseAll('data: x\r\n\r\n').single.data, 'x');
    });

    test('bare CR', () {
      expect(parseAll('data: x\r\r').single.data, 'x');
    });

    test('mixed CR / LF / CRLF in one stream', () {
      final events = parseAll('data: a\r\ndata: b\rdata: c\n\n');
      expect(events.single.data, 'a\nb\nc');
    });
  });

  group('BOM', () {
    test('a single leading BOM is stripped', () {
      expect(parseAll('\u{FEFF}data: x\n\n').single.data, 'x');
    });

    test('a BOM not at the start is preserved', () {
      expect(parseAll('data: \u{FEFF}x\n\n').single.data, '\u{FEFF}x');
    });
  });

  group('incremental feeding across chunk boundaries', () {
    test('a field split mid-token reassembles', () {
      final events = <SseEvent>[];
      final parser = SseParser(onEvent: events.add);
      parser.feed('da');
      parser.feed('ta: hel');
      parser.feed('lo\n');
      expect(events, isEmpty); // not dispatched until the blank line
      parser.feed('\n');
      expect(events.single.data, 'hello');
    });

    test('CRLF split across two feeds is one terminator', () {
      final events = <SseEvent>[];
      final parser = SseParser(onEvent: events.add);
      parser.feed('data: x\r'); // CR ends the line; LF may follow
      parser.feed('\n'); // completes the CRLF, does not start a blank line
      parser.feed('\r\n'); // now the blank line dispatches
      expect(events.single.data, 'x');
    });

    test('blank-line terminator split across feeds', () {
      final events = <SseEvent>[];
      final parser = SseParser(onEvent: events.add);
      parser.feed('data: x\n');
      parser.feed('\n');
      expect(events.single.data, 'x');
    });
  });

  group('end-of-stream behaviour', () {
    test('incomplete trailing block is discarded by default', () {
      expect(parseAll('data: x'), isEmpty);
      expect(parseAll('data: x\n'), isEmpty);
    });

    test('dispatchPending emits a trailing event without a blank line', () {
      expect(parseAll('data: x', dispatchPending: true).single.data, 'x');
      expect(parseAll('data: a\ndata: b', dispatchPending: true).single.data,
          'a\nb');
    });

    test('dispatchPending on a clean stream does not double-dispatch', () {
      expect(parseAll('data: x\n\n', dispatchPending: true), hasLength(1));
    });
  });

  group('LLM-style payloads', () {
    test('[DONE] is surfaced as ordinary data (no special-casing)', () {
      final events = parseAll('data: {"delta":"hi"}\n\ndata: [DONE]\n\n');
      expect(events.map((e) => e.data), ['{"delta":"hi"}', '[DONE]']);
    });

    test('OpenAI Responses-style event+data pair', () {
      final events = parseAll(
        'event: response.output_text.delta\n'
        'data: {"type":"response.output_text.delta","delta":"Hi"}\n\n',
      );
      expect(events.single.event, 'response.output_text.delta');
      expect(jsonDecode(events.single.data)['delta'], 'Hi');
    });
  });

  group('reset / reuse', () {
    test('reset clears per-stream and persistent state', () {
      final events = <SseEvent>[];
      final parser = SseParser(onEvent: events.add);
      parser.feed('id: 9\ndata: a\n\n');
      parser.reset();
      parser.feed('data: b\n\n');
      expect(events.map((e) => e.id), ['9', null]);
      expect(events.map((e) => e.data), ['a', 'b']);
    });
  });

  group('Stream API', () {
    test('byte stream transformer decodes and parses', () async {
      final bytes = Stream.fromIterable([
        utf8.encode('event: ping\n'),
        utf8.encode('data: hello\n\n'),
      ]);
      final events = await bytes.parseSse().toList();
      expect(events.single.event, 'ping');
      expect(events.single.data, 'hello');
    });

    test('multi-byte UTF-8 char split across byte chunks', () async {
      // 'é' is 0xC3 0xA9; split the two bytes across separate chunks.
      final bytes = Stream.fromIterable([
        [0x64, 0x61, 0x74, 0x61, 0x3A, 0x20, 0xC3], // "data: " + first byte
        [0xA9, 0x0A, 0x0A], // second byte + "\n\n"
      ]);
      final events = await bytes.parseSse().toList();
      expect(events.single.data, 'é');
    });

    test('string stream transformer', () async {
      final events =
          await Stream.fromIterable(['data: a\n\n', 'data: b\n\n'])
              .parseSse()
              .toList();
      expect(events.map((e) => e.data), ['a', 'b']);
    });

    test('dispatchPendingOnDone flushes a trailing unterminated event',
        () async {
      final lenient = await Stream.fromIterable(['data: x'])
          .parseSse(dispatchPendingOnDone: true)
          .toList();
      expect(lenient.single.data, 'x');

      final strict =
          await Stream.fromIterable(['data: x']).parseSse().toList();
      expect(strict, isEmpty);
    });
  });
}
