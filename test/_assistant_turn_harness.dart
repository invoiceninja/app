import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/data/services/assistant/assistant_api.dart';

import '_assistant_server.dart';

/// A [MockClient] whose [handler] scripts the AI assistant's replies the easy
/// way — answering `POST /assistant/messages` with a 200 and the model's
/// events as an SSE body (`event: …` / `data: …` blocks) — while the app
/// sees the server's real delivery (docs/ai-assistant.md § Streaming): a 202
/// with a message id, then `GET /assistant/messages/{id}` answering the
/// reply. With no socket in a test, the reader polls at once, so the
/// scripted reply arrives without any time passing. Asked for again, a reply
/// is scripted like a new message.
///
/// [firstFetchEmpty] answers each reply's first fetch with nothing yet, so it
/// arrives on the next poll, a second later: for a widget test that must see
/// the reply while it is still being written (it then pumps time).
///
/// Any other answer to the POST (a refusal, a real 202) passes through, and
/// every other request goes to [handler]. The fetch and stop of a reply the
/// harness started never reach [handler], so request logs stay as they were;
/// those of one [handler] started itself do.
MockClient assistantTurnClient(
  Future<http.Response> Function(http.Request) handler, {
  bool firstFetchEmpty = false,
}) {
  final replies = <String, Map<String, Object?>>{};
  final fetched = <String>{};
  var started = 0;
  Future<http.Response> start(http.Request req, {String? again}) async {
    final res = await handler(req);
    if (res.statusCode != 200) return res;
    final id = again ?? 'message-${++started}';
    replies[id] = _reply(res.body);
    fetched.remove(id);
    return _json({
      'conversation_id': 'conversation-1',
      'message_id': id,
      'channel': '',
      'event': 'assistant.turn',
    }, status: 202);
  }

  return MockClient((req) async {
    final path = req.url.path;
    if (req.method == 'POST' && path == AssistantApi.messagesPath) {
      return start(req);
    }
    if (started > 0 && path.startsWith('${AssistantApi.conversationsPath}/')) {
      return http.Response('', 204);
    }
    final [id, ...rest] = path.startsWith('${AssistantApi.messagesPath}/')
        ? path.substring(AssistantApi.messagesPath.length + 1).split('/')
        : [''];
    final reply = replies[id];
    if (reply == null) return handler(req);
    if (rest.contains('retry')) {
      return start(
        http.Request('POST', req.url.replace(path: AssistantApi.messagesPath))
          ..body = req.body,
        again: id,
      );
    }
    if (req.method == 'DELETE') {
      return _json({...reply, 'status': 'stopped', 'tool_calls': <Object?>[]});
    }
    if (firstFetchEmpty && fetched.add(id)) {
      return _json({'status': 'running', 'text': ''});
    }
    return _json(reply);
  });
}

/// The reply the server makes of an SSE [body].
Map<String, Object?> _reply(String body) {
  final assembler = AssistantStreamAssembler();
  final text = StringBuffer();
  for (final e in sseEvents(body)) {
    final update = assembler.add(e['event'], e['data']!);
    if (update is AssistantTextDelta) text.write(update.delta);
  }
  final reply = assistantReplyOf(
    assembler,
    AssistantServerTranscript()..addUserTurn(text: 'q'),
  );
  return {
    'status': reply.status.name,
    'stop_reason': reply.stopReason,
    'error_type': reply.errorType,
    'retry_after': null,
    'text': '$text',
    'tool_calls': [
      for (final use in reply.toolUses)
        {'id': use.id, 'name': use.name, 'input': use.input},
    ],
  };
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
