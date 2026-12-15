import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:admin/app/docs_links.dart';
import 'package:admin/data/services/help/help_guide_client.dart';

/// Nothing about the user, the company or a self-hosted server's address ever
/// goes to the user guide: a request carries a topic id or the words searched,
/// the app (`desktop` / `mobile`), and from the panel a Yes / No — and a link
/// the look (`palette`, `accent`, `host`) and `src=app`. Each request the app
/// can make is held to exactly that.
void main() {
  const base = 'https://guide.example.test';
  final answer = File(
    'test/fixtures/help/tasks_track_time.json',
  ).readAsStringSync();
  final bundle = File(
    'test/fixtures/help/bundle_desktop.json',
  ).readAsStringSync();

  late List<http.Request> sent;
  late HelpGuideClient client;

  setUp(() {
    sent = [];
    client = HelpGuideClient(
      baseUrl: () => base,
      httpClient: MockClient((request) async {
        sent.add(request);
        final path = request.url.path;
        if (path.endsWith('/bundle.json')) {
          return _json(bundle, 200, headers: {'etag': '"b1"'});
        }
        if (path.endsWith('/search.json')) {
          return _json(
            jsonEncode({
              'query': 'timer',
              'results': [
                {
                  'title': 'Tasks',
                  'heading': 'Track time with a timer',
                  'url': '/docs/tasks/#track-time',
                  'snippet': ' … Tap <mark>Tasks</mark> &amp; go … ',
                  'kind': 'hub',
                },
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/feedback')) return http.Response('', 204);
        return _json(answer, 200, headers: {'etag': '"a1"'});
      }),
    );
  });

  test('every request carries only the guide\'s own parameters', () async {
    await client.topic('desktop', 'invoices.view.@send_email', etag: '"a0"');
    await client.bundle('mobile', etag: '"b0"');
    final hits = await client.search('desktop', 'stop a timer');
    await client.feedback(
      app: 'desktop',
      page: 'tasks#track-time',
      helpful: true,
    );
    expect(sent, hasLength(4));

    final allowedPaths = [
      RegExp(r'^/docs/api/v1/help/(desktop|mobile)/[a-z0-9_@.]+\.json$'),
      RegExp(r'^/docs/api/v1/search\.json$'),
      RegExp(r'^/docs/api/v1/feedback$'),
    ];
    for (final r in sent) {
      expect(r.url.origin, base);
      expect(
        // Dart writes `@` as `%40`; the guide reads either.
        allowedPaths.any((p) => p.hasMatch(Uri.decodeComponent(r.url.path))),
        isTrue,
        reason: r.url.path,
      );
      expect(
        r.url.queryParameters.keys.toSet().difference({'q', 'app'}),
        isEmpty,
        reason: '${r.url}',
      );
      expect(
        r.headers.keys.map((k) => k.toLowerCase()).toSet().difference({
          'accept',
          'if-none-match',
          'content-type',
        }),
        isEmpty,
        reason: '${r.headers}',
      );
    }
    final search = sent[2];
    expect(search.url.queryParameters, {'q': 'stop a timer', 'app': 'desktop'});
    final feedback = sent[3];
    expect(feedback.method, 'POST');
    expect(jsonDecode(feedback.body), {
      'kind': 'helpful',
      'value': 'yes',
      'page': 'tasks#track-time',
      'app': 'desktop',
    });
    expect(sent[0].headers['If-None-Match'], '"a0"');

    // Search hits come back absolute and as plain text.
    expect(hits, isA<HelpFetched<dynamic>>());
    final hit = (hits as HelpFetched).value.single;
    expect(hit.url, '$base/docs/tasks/#track-time');
    expect(hit.snippet, '… Tap Tasks & go …');
  });

  test('a link into the guide carries the look and src=app, nothing else', () {
    debugSetGuideBaseUrl(base);
    addTearDown(() => debugSetGuideBaseUrl(null));
    const look = GuideLook(
      app: GuideApp.desktop,
      palette: 'midnight',
      accent: 'A8E22F',
      hosted: false,
    );
    final link = Uri.parse(guideUrl('tasks.weekly', look)!);
    expect(link.queryParameters.keys.toSet(), {
      'app',
      'palette',
      'accent',
      'host',
      'src',
    });
    // A page of the guide gets the look; any other address is left alone.
    expect(
      Uri.parse(
        withGuideLook('$base/docs/tasks/?app=desktop#track-time', look),
      ).queryParameters.keys.toSet(),
      {'app', 'palette', 'accent', 'host', 'src'},
    );
    expect(
      withGuideLook('https://elsewhere.test/page', look),
      'https://elsewhere.test/page',
    );
  });

  test('with the guide off nothing is sent', () async {
    final off = HelpGuideClient(
      baseUrl: () => null,
      httpClient: MockClient((r) async {
        fail('sent ${r.url}');
      }),
    );
    expect(await off.topic('desktop', 'tasks'), isA<HelpFailed<dynamic>>());
    expect(await off.bundle('desktop'), isA<HelpFailed<dynamic>>());
    expect(await off.feedback(app: 'desktop', page: 'x', helpful: true), false);
  });
}

/// A JSON body as the guide sends it: UTF-8, with its charset.
http.Response _json(String body, int status, {Map<String, String>? headers}) =>
    http.Response.bytes(
      utf8.encode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
    );
