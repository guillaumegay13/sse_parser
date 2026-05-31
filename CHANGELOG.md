# Changelog

## 0.1.0

- Initial release.
- `SseParser`: push-based, spec-compliant SSE core (`feed` / `close` / `reset`).
- `SseTransformer` + `Stream<String>.parseSse()` / `Stream<List<int>>.parseSse()`.
- WHATWG conformance: BOM strip, `\n` / `\r` / `\r\n` (incl. CRLF split across
  chunks), comment lines, one-space field-value strip, colon-less fields,
  multi-line `data` join, persistent last-event-id with NUL check, ASCII-digit
  `retry`, dispatch only on a blank line after `data`.
