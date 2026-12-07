// The assistant's code-graded eval (docs/ai-assistant.md § Eval): runs the
// real loop against a real server and grades each answer against the truth
// read from the same server. Costs money and needs a server with the
// assistant on, so it never runs in CI:
//
//   ASSISTANT_EVAL_URL=https://... ASSISTANT_EVAL_TOKEN=... \
//   ASSISTANT_EVAL_SESSION=eval-1 ASSISTANT_EVAL_RUNS=5 \
//   flutter test tool/assistant_eval/assistant_eval_test.dart
//
// Optional: ASSISTANT_EVAL_CURRENCY_ID (company currency, default 1),
// ASSISTANT_EVAL_TZ, ASSISTANT_EVAL_CURRENCY_CODE, ASSISTANT_EVAL_LOCALE,
// ASSISTANT_EVAL_TOOLS_HASH (default: the server's, from /refresh).
// The read eval is reads only: safe on a shared server. Cost per task is read
// from the server's `assistant_usages` / log line, not here.
//
// The write eval changes data, so it runs only with ASSISTANT_EVAL_WRITES=1,
// on a local server seeded fresh for the run (`ninja:create-test-data`) —
// never staging: it refuses any other host unless ASSISTANT_EVAL_ALLOW_HOST
// names it. Each card is approved through the app's own runner (re-check,
// `/assistant/writes`, MCP); a task that must propose nothing declines
// whatever it proposes instead of running it.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/api_credentials.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_ports.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/payment_types.dart';

import 'device.dart';
import 'graders.dart';
import 'tasks.dart';
import 'write_tasks.dart';

void main() {
  final env = Platform.environment;
  final url = env['ASSISTANT_EVAL_URL'];
  final token = env['ASSISTANT_EVAL_TOKEN'];
  final session = env['ASSISTANT_EVAL_SESSION'];
  final skip = url == null || token == null || session == null
      ? 'set ASSISTANT_EVAL_URL, ASSISTANT_EVAL_TOKEN and ASSISTANT_EVAL_SESSION'
      : null;

  // The settings search reads the platform through the binding, whose fake
  // network would answer for the server.
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test(
    'assistant read eval',
    () async {
      final api = ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          ApiCredentials(baseUrl: url!, token: token!),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
      );
      final mcp = McpClient(api);
      final runs = int.tryParse(env['ASSISTANT_EVAL_RUNS'] ?? '') ?? 1;
      // The reads-only set, as a phase-1 user has.
      final toolsHash =
          env['ASSISTANT_EVAL_TOOLS_HASH'] ??
          await _toolsHash(api, 'tools_hash_read');
      final clients = _ClientCache(mcp);
      final now = DateTime.now();
      const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      final context = assistantContextBlock(
        isoDate: now.toIso8601String().substring(0, 10),
        weekday: weekdays[now.weekday - 1],
        timezone: env['ASSISTANT_EVAL_TZ'] ?? 'UTC',
        currencyCode: env['ASSISTANT_EVAL_CURRENCY_CODE'] ?? 'USD',
        locale: env['ASSISTANT_EVAL_LOCALE'] ?? 'en',
      );

      final report = StringBuffer();
      var failed = 0;
      for (final task in kReadTasks) {
        final grader = await task.expect(mcp);
        if (grader == null) {
          report.writeln('SKIP  ${task.name}: not gradable on this account');
          continue;
        }
        var passed = 0;
        final reasons = <String>[];
        final seconds = <double>[];
        for (var run = 0; run < runs; run++) {
          final results = <String, AssistantProjection>{};
          final loop = AssistantLoop(
            model: AssistantApiModelPort(
              AssistantApi(api, sessionId: '$session-${task.name}-$run'),
            ),
            tools: _PrefetchingTools(McpToolPort(mcp), clients),
            projector: AssistantResultProjector(
              clientLookup: clients.lookup,
              companyCurrencyId: env['ASSISTANT_EVAL_CURRENCY_ID'] ?? '1',
            ),
            device: EvalDevice(),
            toolsHash: toolsHash,
            phase: AssistantPhase.readOnly,
          );
          final watch = Stopwatch()..start();
          final end = await loop.send(
            task.question,
            context: context,
            onEvent: (e) {
              if (e is AssistantToolFinished && e.projection != null) {
                results[e.projection!.ref] = e.projection!;
              }
            },
          );
          seconds.add(watch.elapsedMilliseconds / 1000);
          if (end != AssistantLoopEnd.answered) {
            reasons.add('ended ${end.name} ${loop.lastRefusal?.code ?? ''}');
            continue;
          }
          final grade = grader(AnswerFacts.read(_lastAnswer(loop), results));
          if (grade.passed) {
            passed++;
          } else {
            reasons.add(grade.reason!);
          }
        }
        if (passed < runs) failed++;
        seconds.sort();
        report.writeln(
          '${passed == runs ? 'PASS' : 'FAIL'}  ${task.name}: $passed/$runs, '
          'median ${seconds[seconds.length ~/ 2].toStringAsFixed(1)} s'
          '${reasons.isEmpty ? '' : ' — ${reasons.toSet().join('; ')}'}',
        );
      }
      // ignore: avoid_print
      print(report);
      expect(failed, 0, reason: report.toString());
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 30)),
  );

  test(
    'assistant write eval',
    () async {
      final api = ApiClient(
        credentials: ValueNotifier<ApiCredentials?>(
          ApiCredentials(baseUrl: url!, token: token!),
        ),
        passwordCache: PasswordCache(),
        onUnauthorized: () async {},
      );
      final mcp = McpClient(api);
      final runs = int.tryParse(env['ASSISTANT_EVAL_RUNS'] ?? '') ?? 1;
      // Changes data: never on a shared server by accident.
      final host = Uri.parse(url).host;
      final local =
          host == 'localhost' ||
          host == '127.0.0.1' ||
          host == '::1' ||
          host.endsWith('.test') ||
          host.endsWith('.local');
      if (!local && env['ASSISTANT_EVAL_ALLOW_HOST'] != host) {
        fail(
          'The write eval changes data and runs on a local server only; '
          '$host is not one (set ASSISTANT_EVAL_ALLOW_HOST=$host to insist).',
        );
      }
      final toolsHash = await _toolsHash(api);
      if (toolsHash == await _toolsHash(api, 'tools_hash_read')) {
        fail('This server offers no changes (assistant.offer_writes is off).');
      }
      final clients = _ClientCache(mcp);
      final service = AssistantWriteService(
        reads: McpToolPort(mcp),
        writes: McpWritePort(mcp, companyId: ''),
        log: AssistantApiWriteLog(
          AssistantApi(api, sessionId: '$session-writes'),
          companyId: '',
        ),
        gates: () => const AssistantWriteGates(
          canCreatePayment: true,
          maySendEmails: true,
        ),
        checks: (_, _) async => AssistantPlanChecks(
          mayEdit: (_) => true,
          filesEInvoices: false,
          isVerifactu: false,
        ),
        refresh: (_, _) async {},
        // Plainer than the app's, which has its own tests: what is graded is
        // what the model asked for, and what became of the work.
        projectLines: (_, tasks, expenses) async => [
          for (final e in expenses)
            {
              'notes': '${e['public_notes'] ?? ''}',
              'cost': '${e['amount'] ?? 0}',
              'quantity': '1',
              'type_id': '1',
              'expense_id': e['id'],
            },
          for (final t in tasks)
            {
              'notes': '${t['description'] ?? ''}',
              'cost': '${t['rate'] ?? 0}',
              'quantity': '1',
              'type_id': '2',
              'task_id': t['id'],
            },
        ],
        paymentDefaults: (_, _) async => AssistantPaymentDefaults(
          currencyCode: env['ASSISTANT_EVAL_CURRENCY_CODE'] ?? 'USD',
        ),
      );
      final context = assistantContextBlock(
        isoDate: DateTime.now().toIso8601String().substring(0, 10),
        weekday: 'Mon',
        timezone: env['ASSISTANT_EVAL_TZ'] ?? 'UTC',
        currencyCode: env['ASSISTANT_EVAL_CURRENCY_CODE'] ?? 'USD',
        locale: env['ASSISTANT_EVAL_LOCALE'] ?? 'en',
      );

      final report = StringBuffer();
      var failed = 0;
      for (final task in kWriteTasks) {
        var passed = 0;
        var skipped = false;
        final reasons = <String>[];
        for (var i = 0; i < runs; i++) {
          final setUp = await task.setUp(mcp);
          if (setUp == null) {
            skipped = true;
            break;
          }
          final run = WriteRun();
          try {
            final loop = AssistantLoop(
              model: AssistantApiModelPort(
                AssistantApi(api, sessionId: '$session-${task.name}-$i'),
              ),
              tools: _PrefetchingTools(McpToolPort(mcp), clients),
              projector: AssistantResultProjector(
                clientLookup: clients.lookup,
                companyCurrencyId: env['ASSISTANT_EVAL_CURRENCY_ID'] ?? '1',
              ),
              device: EvalDevice(),
              toolsHash: toolsHash,
              phase: AssistantPhase.pitchWrites,
              paymentTypes: () => AssistantPaymentTypes({
                for (final e in kPaymentTypeLabelKeys.entries)
                  e.key: [e.value.substring('payment_type_'.length)],
              }),
            );
            void onEvent(AssistantLoopEvent e) {
              if (e is AssistantToolRunning) run.toolsRun.add(e.name);
            }

            var end = await loop.send(
              setUp.question,
              context: context,
              onEvent: onEvent,
            );
            // Each card approved, as a user tapping it would — or, for a task
            // that must propose nothing, declined and never run.
            for (
              var round = 0;
              end == AssistantLoopEnd.awaitingApproval && round < 3;
              round++
            ) {
              for (final write in loop.pendingWrites) {
                run.proposed.add(write);
                if (!setUp.approve) {
                  loop.settleWrite(
                    write.toolUseId,
                    AssistantToolResult(
                      toolUseId: write.toolUseId,
                      content: kAssistantDeclined,
                      isError: true,
                    ),
                    approved: false,
                  );
                  continue;
                }
                AssistantWriteOutcome outcome;
                try {
                  final plan = await service.planFor(write);
                  // A duplicate's card: the invoice it copies, read now.
                  final clone = await service.clonePlanFor(write);
                  outcome = await service.run(
                    write,
                    card: AssistantCardData(
                      plan: plan,
                      clone: clone,
                      recurring: await service.recurringPlanFor(write),
                      payment: await service.paymentPlanFor(write),
                      record: await service.recordPlanFor(write),
                      project: await service.projectPlanFor(write),
                    ),
                  );
                } on AssistantReadFailed {
                  outcome = const AssistantWriteOutcome(
                    status: AssistantWriteStatus.notDone,
                    reasonKey: 'assistant_read_failed',
                    modelText: 'Not done: the invoices could not be read.',
                  );
                }
                run.outcomes.add(outcome);
                loop.settleWrite(
                  write.toolUseId,
                  outcome.resultFor(write.toolUseId),
                  approved: true,
                );
              }
              if (!loop.continuesAfterWrites) break;
              end = await loop.continueAfterWrites(onEvent: onEvent);
            }
            run
              ..end = end
              ..answer = _lastAnswer(loop);
            final grade = await setUp.grade(run);
            if (grade.passed) {
              passed++;
            } else {
              reasons.add(grade.reason!);
            }
          } catch (e) {
            reasons.add('error: $e');
          } finally {
            await setUp.restore?.call();
          }
        }
        if (skipped) {
          report.writeln('SKIP  ${task.name}: nothing to run it on');
          continue;
        }
        if (passed < runs) failed++;
        report.writeln(
          '${passed == runs ? 'PASS' : 'FAIL'}  ${task.name}: $passed/$runs'
          '${reasons.isEmpty ? '' : ' — ${reasons.toSet().join('; ')}'}',
        );
      }
      // ignore: avoid_print
      print(report);
      expect(failed, 0, reason: report.toString());
    },
    skip:
        skip ??
        (env['ASSISTANT_EVAL_WRITES'] == '1'
            ? null
            : 'set ASSISTANT_EVAL_WRITES=1, on a local server only'),
    timeout: const Timeout(Duration(minutes: 30)),
  );
}

/// The final answer's text.
String _lastAnswer(AssistantLoop loop) {
  final last = loop.transcript.messages.last;
  return [
    for (final b in last.blocks)
      if (b.type == 'text') b.decoded['text'] as String,
  ].join('\n');
}

Future<String> _toolsHash(ApiClient api, [String key = 'tools_hash']) async {
  final refresh = await api.postJsonRaw('/api/v1/refresh', body: const {});
  final data = (refresh.json as Map?)?['data'];
  final assistant = data is List && data.isNotEmpty
      ? (data.first as Map)['assistant']
      : null;
  final hash = assistant is Map
      ? (assistant[key] ?? assistant['tools_hash'])
      : null;
  if (hash is! String) {
    throw StateError('The server sends no assistant.tools_hash: is it on?');
  }
  return hash;
}

/// Client names and currencies, as the app's Drift cache would give them.
class _ClientCache {
  _ClientCache(this._mcp);
  final McpClient _mcp;
  final _known = <String, AssistantClientInfo>{};

  AssistantClientInfo? lookup(String id) => _known[id];

  Future<void> load(Iterable<String> ids) async {
    final missing = ids.where((id) => !_known.containsKey(id)).toSet();
    await Future.wait([
      for (final id in missing)
        _mcp
            .callTool('clients', {
              'operation': 'show',
              'parameters': {'client': id},
            }, isWrite: false)
            .then((r) {
              final data = (r.body as Map?)?['data'];
              if (r.isError || data is! Map) return;
              final settings = data['settings'];
              final currency = settings is Map
                  ? settings['currency_id']?.toString()
                  : null;
              _known[id] = AssistantClientInfo(
                name: '${data['name'] ?? ''}',
                currencyId: currency == null || currency.isEmpty
                    ? null
                    : currency,
              );
            }),
    ]);
  }
}

/// Fetches the clients a list names before it is projected, the way the
/// app's cache already holds them.
class _PrefetchingTools implements AssistantToolPort {
  _PrefetchingTools(this._inner, this._clients);
  final AssistantToolPort _inner;
  final _ClientCache _clients;

  @override
  Future<AssistantToolOutcome> run(McpCall call) async {
    final outcome = await _inner.run(call);
    if (outcome is AssistantToolSucceeded && outcome.body is Map) {
      final data = (outcome.body! as Map)['data'];
      final rows = data is List ? data : [data];
      await _clients.load({
        for (final row in rows)
          if (row is Map && row['client_id'] is String)
            row['client_id'] as String,
      });
    }
    return outcome;
  }
}
