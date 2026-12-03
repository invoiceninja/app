import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// CI lint: what users say to the AI assistant, and the records it reads,
/// never reach a log, Sentry, the diagnostics log or the Debug Panel's
/// request capture (docs/ai-assistant.md § How it fits together; the plan's
/// privacy rule). A message can name clients, amounts and emails, and those
/// stores are kept, shipped in bug reports and shown to support.
///
/// Three things keep it so, and each is pinned here:
/// 1. The assistant's own code logs nothing at all — no `Logger`, `print`,
///    `debugPrint`, Sentry call or breadcrumb, and no capture store.
/// 2. It reaches the server only through `ApiClient.postJsonRaw` and
///    `ApiClient.openStream`.
/// 3. Those two methods never touch the capture store (every other
///    `ApiClient` method records its body there for the Debug Panel).
/// 4. "Report this reply" — a message holding the question and the reply —
///    goes through `SupportApi.sendMessageRaw`, which uses only
///    `postJsonRaw`, never the support form's captured `sendMessage`.
void main() {
  const roots = [
    'lib/domain/assistant',
    'lib/ui/features/assistant',
    'lib/data/services/assistant',
    'lib/data/services/mcp',
    'lib/app/assistant_controller.dart',
  ];

  List<File> files() => [
    for (final root in roots)
      if (FileSystemEntity.isFileSync(root))
        File(root)
      else
        for (final f in Directory(root).listSync(recursive: true))
          if (f is File && f.path.endsWith('.dart')) f,
  ];

  test('assistant code logs nothing', () {
    final logging = RegExp(
      r'\bLogger\(|\bprint\(|debugPrint\(|\bSentry\b|addBreadcrumb|'
      r'DebugCaptureStore|developer\.log\(|DiagnosticsLog|'
      r'FlutterError\.report|dart:developer',
    );
    final offenders = <String>[];
    final scanned = files();
    for (final file in scanned) {
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final code = lines[i].trimLeft();
        if (code.startsWith('//') || code.startsWith('*')) continue;
        if (logging.hasMatch(code)) {
          offenders.add('${file.path}:${i + 1}: $code');
        }
      }
    }
    expect(
      scanned.length,
      greaterThanOrEqualTo(15),
      reason: 'The scan found too few assistant files; it is probably broken.',
    );
    expect(
      offenders,
      isEmpty,
      reason:
          'Assistant content (messages, records read, replies) must not '
          'reach a log, Sentry or the Debug Panel capture.',
    );
  });

  test('assistant code reaches the server only through the raw methods', () {
    final apiCall = RegExp(r'_api\.(\w+)\(');
    final offenders = <String>[];
    var calls = 0;
    for (final file in files()) {
      final source = file.readAsStringSync();
      // Only where `_api` is the raw client (the assistant API and the MCP
      // client); elsewhere it is one of those wrappers.
      if (!RegExp(r'final ApiClient _api\b').hasMatch(source)) continue;
      for (final m in apiCall.allMatches(source)) {
        calls++;
        final method = m.group(1)!;
        if (method != 'postJsonRaw' && method != 'openStream') {
          offenders.add('${file.path}: _api.$method(');
        }
      }
    }
    expect(calls, greaterThanOrEqualTo(5), reason: 'The scan found no calls.');
    expect(offenders, isEmpty);
  });

  test('the raw methods never touch the capture store', () {
    final source = File('lib/data/services/api_client.dart').readAsStringSync();
    for (final method in ['postJsonRaw', 'openStream']) {
      final start = source.indexOf(RegExp('> $method\\('));
      expect(start, greaterThan(0), reason: '$method not found');
      // Up to the next member at class level.
      final rest = source.substring(start);
      final end = RegExp(r'\n  [A-Za-z_@/]').firstMatch(rest.substring(1));
      final body = end == null ? rest : rest.substring(0, end.start + 1);
      expect(
        body,
        isNot(contains('_debugCaptureStore')),
        reason: '$method must not record request or response bodies',
      );
    }
  });

  test('a reported reply goes out raw', () {
    final services = File('lib/app/services.dart').readAsStringSync();
    final wiring = RegExp(
      r'sendReport:\s*\(\w+\)\s*=>\s*\w+\.(\w+)\(',
    ).allMatches(services).toList();
    expect(wiring, hasLength(1), reason: 'sendReport wiring not found');
    expect(wiring.single.group(1), 'sendMessageRaw');

    final support = File(
      'lib/data/services/support_api.dart',
    ).readAsStringSync();
    final start = support.indexOf('Future<void> sendMessageRaw(');
    expect(start, greaterThan(0), reason: 'sendMessageRaw not found');
    final rest = support.substring(start);
    final end = RegExp(r'\n  [A-Za-z_@/]').firstMatch(rest.substring(1));
    final body = end == null ? rest : rest.substring(0, end.start + 1);
    final calls = [
      for (final m in RegExp(r'_api\.(\w+)\(').allMatches(body)) m.group(1),
    ];
    expect(calls, ['postJsonRaw']);
  });
}
