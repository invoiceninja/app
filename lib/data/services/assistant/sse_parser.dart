import 'dart:async';
import 'dart:convert';

/// One Server-Sent Event, as the AI-assistant proxy relays them
/// (`POST /api/v1/assistant/messages`, docs/ai-assistant.md).
///
/// The proxy forwards Anthropic's stream unchanged, so [event] is the
/// Messages-API event name (`message_start`, `content_block_delta`, …) and
/// [data] its JSON payload, still encoded. Decoding is left to the caller so a
/// block can be stored as the exact string it arrived as.
class SseEvent {
  const SseEvent({required this.data, this.event, this.id});

  /// The `event:` field, or null when the event had none (spec default
  /// "message").
  final String? event;

  /// Every `data:` line of the event, joined with `\n`.
  final String data;

  /// The `id:` field, when present.
  final String? id;

  @override
  String toString() => 'SseEvent($event, $data)';
}

/// Parses a byte stream of `text/event-stream` into [SseEvent]s, per the
/// WHATWG event-stream rules the proxy relies on:
///
/// * a blank line dispatches the event being built;
/// * a line starting with `:` is a comment — the proxy's `: ping` keepalives
///   land here and are dropped (they exist only to reset idle timers);
/// * `field: value` strips one leading space from the value; a line with no
///   colon is a field with an empty value;
/// * several `data:` lines join with `\n`;
/// * an event with no `data` is not dispatched;
/// * an unterminated event at end of stream is discarded — a half-received
///   event must never be acted on.
///
/// Bytes split anywhere (inside a UTF-8 sequence, inside a line, between `\r`
/// and `\n`) parse the same as one chunk.
class SseParser extends StreamTransformerBase<List<int>, SseEvent> {
  const SseParser();

  @override
  Stream<SseEvent> bind(Stream<List<int>> stream) {
    return stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .transform(const _SseLineParser());
  }
}

class _SseLineParser extends StreamTransformerBase<String, SseEvent> {
  const _SseLineParser();

  @override
  Stream<SseEvent> bind(Stream<String> lines) async* {
    String? event;
    String? id;
    final data = <String>[];

    await for (final line in lines) {
      if (line.isEmpty) {
        if (data.isNotEmpty) {
          yield SseEvent(event: event, data: data.join('\n'), id: id);
        }
        event = null;
        id = null;
        data.clear();
        continue;
      }
      if (line.startsWith(':')) continue;

      final colon = line.indexOf(':');
      final String field;
      String value;
      if (colon == -1) {
        field = line;
        value = '';
      } else {
        field = line.substring(0, colon);
        value = line.substring(colon + 1);
        if (value.startsWith(' ')) value = value.substring(1);
      }

      switch (field) {
        case 'event':
          event = value;
        case 'data':
          data.add(value);
        case 'id':
          id = value;
        default:
          // `retry` and unknown fields are ignored.
          break;
      }
    }
  }
}
