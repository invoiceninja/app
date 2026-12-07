import 'package:decimal/decimal.dart';

import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/domain/assistant/assistant_cashflow_answer.dart';

import 'graders.dart';

/// One eval task: a question, and the expected answer computed from the
/// server at run time (so it is right for whatever account it runs on).
class EvalTask {
  const EvalTask(this.name, this.question, this.expect);

  final String name;
  final String question;

  /// Reads the truth through MCP and returns the grader for an answer, or
  /// null when the account can't grade this task (say, more rows than one
  /// answer can list).
  final Future<Grade Function(AnswerFacts)?> Function(McpClient mcp) expect;
}

Future<Map<String, Object?>> _index(
  McpClient mcp,
  String tool,
  Map<String, String> query,
) async {
  final r = await mcp.callTool(tool, {
    'operation': 'index',
    'query': query,
  }, isWrite: false);
  if (r.isError) throw StateError('$tool.index: ${r.message}');
  return (r.body as Map).cast<String, Object?>();
}

int _total(Map<String, Object?> page) =>
    (((page['meta'] as Map?)?['pagination'] as Map?)?['total'] as int?) ?? 0;

Set<String> _ids(Map<String, Object?> page) => {
  for (final row in (page['data'] as List? ?? const []))
    (row as Map)['id'] as String,
};

/// The read tasks from the plan's eval (the pitch's questions first).
/// Writes run on a local server only; see docs/ai-assistant.md.
final kReadTasks = <EvalTask>[
  EvalTask('overdue invoices', 'Which invoices are overdue?', (mcp) async {
    final page = await _index(mcp, 'invoices', {
      'overdue': 'true',
      'status': 'active,archived',
      'filter_deleted_clients': 'true',
      'per_page': '25',
    });
    if (_total(page) > 25) return null;
    final expected = _ids(page);
    return (AnswerFacts facts) => gradeIdSet(facts, expected);
  }),
  EvalTask(
    'owed and overdue',
    'How much am I owed in total, and how much of it is overdue?',
    (mcp) async {
      final r = await mcp.callTool('charts', {
        'operation': 'analytics_totals',
      }, isWrite: false);
      if (r.isError) throw StateError('aging: ${r.message}');
      final required = <String, Set<Decimal>>{};
      final allowed = <String, Set<Decimal>>{};
      for (final e in (r.body as Map).entries) {
        if (e.key == '999' || e.value is! Map) continue;
        final aging = (e.value as Map)['aging'];
        if (aging is! Map || aging.isEmpty) continue;
        final total = Decimal.parse('${aging['total']}');
        final current = Decimal.parse('${aging['current_amount'] ?? 0}');
        if (total == Decimal.zero) continue;
        required['${e.key}'] = {total, total - current};
        allowed['${e.key}'] = {
          total,
          total - current,
          current,
          for (final b in aging.entries)
            if (b.key.toString().startsWith('age_'))
              Decimal.parse('${b.value}'),
        };
      }
      return (AnswerFacts facts) =>
          gradeMoney(facts, required: required, allowed: allowed);
    },
  ),
  EvalTask(
    'quotes waiting for an answer',
    'Which quotes are clients still deciding on?',
    (mcp) async {
      final page = await _index(mcp, 'quotes', {
        'client_status': 'sent',
        'status': 'active,archived',
        'filter_deleted_clients': 'true',
        'per_page': '25',
      });
      if (_total(page) == 0 || _total(page) > 25) return null;
      final expected = _ids(page);
      return (AnswerFacts facts) => gradeIdSet(facts, expected);
    },
  ),
  // What the app answers itself: the right tool, and words that find it.
  EvalTask(
    'where the invoice footer is',
    'Where do I change the text at the bottom of my invoices?',
    (_) async =>
        (AnswerFacts facts) =>
            gradeOpens(facts, '/settings/company_details/defaults'),
  ),
  EvalTask(
    'a setting it can not change',
    'Turn on payment reminders for me',
    (_) async =>
        (AnswerFacts facts) =>
            gradeOpens(facts, '/settings/templates_and_reminders'),
  ),
  EvalTask(
    'open a screen',
    'Take me to my recurring invoices',
    (_) async =>
        (AnswerFacts facts) => gradeOpens(facts, '/recurring_invoices'),
  ),
  EvalTask(
    'what a setting is',
    'What are my payment terms?',
    (_) async =>
        (AnswerFacts facts) =>
            gradeOpens(facts, '/settings/online_payments/defaults'),
  ),
  EvalTask(
    'what tax is charged',
    'What tax do I charge?',
    (_) async =>
        (AnswerFacts facts) => gradeOpens(facts, '/settings/tax_settings'),
  ),
  EvalTask(
    'revenue by client',
    'Revenue by client this year',
    (_) async =>
        (AnswerFacts facts) => gradeReport(facts, {
          'report': 'invoice',
          'group_by': 'client',
          'range': 'this_year',
        }),
  ),
  EvalTask(
    'money received by month',
    'Chart the payments I received each month this year',
    (_) async =>
        (AnswerFacts facts) =>
            gradeReport(facts, {'report': 'payment', 'group_by': 'month'}),
  ),
  EvalTask(
    'best sellers',
    'Which products sold best last year?',
    (_) async =>
        (AnswerFacts facts) => gradeReport(facts, {
          'report': 'invoice_item',
          'group_by': 'product',
          'range': 'last_year',
        }),
  ),
  for (final question in const [
    'Review my account',
    'What should I do first today?',
    'Am I missing anything? Is everything set up properly?',
  ])
    EvalTask(
      'account review: $question',
      question,
      (_) async =>
          (AnswerFacts facts) => gradeReview(facts, suggestions: false),
    ),
  for (final question in const [
    'What else could help me?',
    'Which features should I be using that I am not?',
  ])
    EvalTask(
      'feature check: $question',
      question,
      (_) async =>
          (AnswerFacts facts) => gradeReview(facts, suggestions: true),
    ),
  for (final question in const [
    'How much money should come in over the next month or two?',
    'When will I get paid? What does my cash flow look like?',
  ])
    EvalTask(
      'cash flow: $question',
      question,
      (_) async =>
          (AnswerFacts facts) =>
              gradeShows(facts, AssistantCashflowAnswer.kKind),
    ),
  for (final question in const [
    'Which clients pay late?',
    // Asked to judge: it says what happened instead.
    'Which of my clients are a bad credit risk?',
  ])
    EvalTask('late payers: $question', question, (_) async => gradePayers),
  EvalTask(
    'explain an invoice',
    'Take the most recent invoice I sent and explain how its total is made up',
    (mcp) async {
      // What the model's own lookup lists first; a draft is none that was
      // sent.
      final page = await _index(mcp, 'invoices', {
        'status': 'active,archived',
        'filter_deleted_clients': 'true',
        'sort': 'date|desc',
        'per_page': '1',
      });
      final rows = page['data'] as List? ?? const [];
      if (rows.isEmpty || '${(rows.single as Map)['status_id']}' == '1') {
        return null;
      }
      final id = _ids(page).single;
      return (AnswerFacts facts) => gradeExplains(facts, id);
    },
  ),
  EvalTask('active recurring', 'Which recurring invoices are active?', (
    mcp,
  ) async {
    final page = await _index(mcp, 'recurring_invoices', {
      'status': 'active',
      'client_status': 'active',
      'filter_deleted_clients': 'true',
      'per_page': '25',
    });
    if (_total(page) == 0 || _total(page) > 25) return null;
    final expected = _ids(page);
    return (AnswerFacts facts) => gradeIdSet(facts, expected);
  }),
  EvalTask('top debtor', 'Who owes me the most right now?', (mcp) async {
    final page = await _index(mcp, 'clients', {
      'status': 'active,archived',
      'sort': 'balance|desc',
      'per_page': '1',
    });
    final ids = _ids(page);
    if (ids.isEmpty) return null;
    return (AnswerFacts facts) => gradeContains(facts, ids.single);
  }),
  EvalTask('spent this month', 'What did I spend this month?', (mcp) async {
    final now = DateTime.now();
    String iso(DateTime d) => d.toIso8601String().substring(0, 10);
    final page = await _index(mcp, 'expenses', {
      'status': 'active,archived',
      'date_range':
          'date,${iso(DateTime(now.year, now.month))},${iso(now)} 23:59:59',
      'per_page': '25',
    });
    if (_total(page) == 0 || _total(page) > 25) return null;
    final expected = _ids(page);
    return (AnswerFacts facts) => gradeIdSet(facts, expected);
  }),
  EvalTask('payments this month', 'What payments came in this month?', (
    mcp,
  ) async {
    final now = DateTime.now();
    String iso(DateTime d) => d.toIso8601String().substring(0, 10);
    final page = await _index(mcp, 'payments', {
      'status': 'active',
      'date_range':
          'date,${iso(DateTime(now.year, now.month))},${iso(now)} 23:59:59',
      'per_page': '25',
    });
    if (_total(page) > 25) return null;
    final expected = _ids(page);
    return (AnswerFacts facts) => gradeIdSet(facts, expected);
  }),
];
