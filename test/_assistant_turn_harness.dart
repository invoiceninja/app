import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/assistant/assistant_api.dart';

/// A [MockClient] whose [handler] scripts the AI assistant's turns the easy
/// way — answering `POST /assistant/messages` with a 200 and the turn's
/// events as an SSE body (`event: …` / `data: …` blocks) — while the app
/// sees the server's real delivery (docs/ai-assistant.md § Streaming): a 202
/// with a turn id, then `GET /assistant/turns/{id}` answering every message,
/// done. With no socket in a test, the turn reader polls at once, so the
/// scripted turn arrives without any time passing.
///
/// [firstFetchEmpty] answers each turn's first fetch with nothing yet, so the
/// turn arrives on the next poll, a second later: for a widget test that
/// must see the reply while it is still being written (it then pumps time).
///
/// Any other answer to the POST (a refusal, a real 202) passes through, and
/// every other request goes to [handler]. The fetch and stop of a turn the
/// harness started never reach [handler], so request logs stay as they were;
/// those of a turn [handler] started itself do.
MockClient assistantTurnClient(
  Future<http.Response> Function(http.Request) handler, {
  bool firstFetchEmpty = false,
}) {
  final turns = <String, List<Map<String, Object?>>>{};
  final fetched = <String>{};
  var started = 0;
  return MockClient((req) async {
    final path = req.url.path;
    final messages = path.startsWith('${AssistantApi.turnsPath}/')
        ? turns[Uri.decodeComponent(
            path.substring(AssistantApi.turnsPath.length + 1),
          )]
        : null;
    if (messages != null) {
      final id = messages.first['turn_id']! as String;
      if (req.method == 'DELETE') return http.Response('', 204);
      if (firstFetchEmpty && fetched.add(id)) {
        return _json({'turn_id': id, 'messages': <Object?>[], 'done': false});
      }
      final after = int.tryParse(req.url.queryParameters['after'] ?? '') ?? 0;
      return _json({
        'turn_id': id,
        'messages': [
          for (final m in messages)
            if ((m['seq']! as int) > after) m,
        ],
        'done': true,
      });
    }
    final res = await handler(req);
    if (req.method == 'POST' &&
        path == AssistantApi.messagesPath &&
        res.statusCode == 200) {
      final id = 'turn-${++started}';
      turns[id] = [
        // The job's empty first message: it picked the turn up.
        {'turn_id': id, 'seq': 1, 'events': <Object?>[], 'done': false},
        {
          'turn_id': id,
          'seq': 2,
          'events': sseEvents(res.body),
          'done': true,
          'status': 'completed',
          'error_type': null,
          'retry_after': null,
        },
      ];
      return _json({
        'turn_id': id,
        'channel': '',
        'event': 'assistant.turn',
      }, status: 202);
    }
    return res;
  });
}

http.Response _json(Object body, {int status = 200}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Splits an SSE body into the `{event, data}` pairs a turn message carries.
List<Map<String, String?>> sseEvents(String body) => [
  for (final block in body.split('\n\n'))
    if (_event(block) case final e?) e,
];

Map<String, String?>? _event(String block) {
  String? event;
  final data = <String>[];
  for (final line in block.split('\n')) {
    if (line.startsWith('event:')) event = line.substring(6).trim();
    if (line.startsWith('data:')) data.add(line.substring(5).trimLeft());
  }
  if (data.isEmpty) return null;
  return {'event': event, 'data': data.join('\n')};
}
