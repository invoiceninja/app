import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/api/expense_api_model.dart';
import 'package:admin/data/models/domain/expense.dart';
import 'package:admin/data/models/domain/task.dart';
import 'package:admin/data/models/domain/time_entry.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/domain/billing/invoice_line_grouping.dart';
import 'package:admin/ui/features/billing_shared/add_unbilled/unbilled_line_items.dart';
import 'package:admin/utils/formatting.dart';

Expense _expense(
  String id, {
  String publicNotes = '',
  String number = '',
  String amount = '10',
  String categoryId = '',
  String vendorId = '',
  String date = '',
  bool shouldBeInvoiced = true,
}) => Expense.fromApi(
  ExpenseApi(
    id: id,
    publicNotes: publicNotes,
    number: number,
    amount: amount,
    categoryId: categoryId,
    vendorId: vendorId,
    date: date,
    shouldBeInvoiced: shouldBeInvoiced,
  ),
);

final _formatter = Formatter(
  settings: const CompanyFormatSettings(
    currencyId: '1',
    countryId: '840',
    dateFormatId: 'X',
    useCommaAsDecimalPlace: false,
    showCurrencyCode: false,
    enableMilitaryTime: false,
    locale: '',
  ),
  currencies: const {},
  countries: const {},
  dateFormats: const {'X': DatetimeFormat(id: 'X', format: 'dd/MM/yyyy')},
);

const _h = '<div class="project-header">';

void main() {
  group('ExpenseLineGrouping', () {
    test('ids are stable and an unknown one is one line per expense', () {
      expect(ExpenseLineGrouping.values.map((g) => g.id), [
        'per_expense',
        'by_category',
        'by_vendor',
        'by_date',
      ]);
      for (final g in ExpenseLineGrouping.values) {
        expect(ExpenseLineGrouping.fromId(g.id), g);
      }
      expect(
        ExpenseLineGrouping.fromId('nope'),
        ExpenseLineGrouping.perExpense,
      );
      expect(ExpenseLineGrouping.fromId(null), ExpenseLineGrouping.perExpense);
    });
  });

  group('expensesToLineItems', () {
    final mixed = [
      _expense(
        'e1',
        publicNotes: 'Taxi',
        categoryId: 'c_travel',
        vendorId: 'v_zed',
        date: '2026-03-02',
      ),
      _expense(
        'e2',
        number: '0042',
        categoryId: 'c_meals',
        vendorId: 'v_acme',
        date: '2026-03-01',
      ),
      _expense('e3', publicNotes: 'Stamps', date: '2026-03-02'),
      _expense(
        'e4',
        publicNotes: 'Lunch',
        categoryId: 'c_meals',
        vendorId: 'v_zed',
        date: '2026-02-28',
      ),
      _expense('e5', publicNotes: 'Hotel', categoryId: 'c_travel'),
    ];
    const categories = {'c_travel': 'Travel', 'c_meals': 'meals'};
    const vendors = {'v_zed': 'Zed Cabs', 'v_acme': 'Acme'};

    test('an expense with no public notes says what it was, less what the '
        'heading above it says', () {
      String notesOf(ExpenseLineGrouping grouping) => expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        grouping: grouping,
        categoryNames: categories,
        vendorNames: vendors,
        formatter: _formatter,
      ).firstWhere((l) => l.expenseId == 'e2').notes;
      expect(
        notesOf(ExpenseLineGrouping.perExpense),
        'meals (Acme, 01/03/2026)',
      );
      expect(notesOf(ExpenseLineGrouping.byCategory), 'Acme, 01/03/2026');
      expect(
        notesOf(ExpenseLineGrouping.byVendor),
        '${_h}Acme</div>\nmeals (01/03/2026)',
      );
      expect(
        notesOf(ExpenseLineGrouping.byDate),
        '${_h}01/03/2026</div>\nmeals (Acme)',
      );
    });

    test('the heading is never said again, and where it names the expense '
        'the date is enough', () {
      String notesOf(
        ExpenseLineGrouping grouping, {
        String categoryId = '',
        String vendorId = '',
      }) => expensesToLineItems(
        [
          _expense(
            'e1',
            number: '0042',
            categoryId: categoryId,
            vendorId: vendorId,
            date: '2026-03-01',
          ),
        ],
        invoiceInclusive: false,
        grouping: grouping,
        categoryNames: const {'c_uber': 'Uber', 'c_meals': 'Meals'},
        vendorNames: const {'v_uber': 'UBER', 'v_acme': 'Acme', 'v_none': ''},
        formatter: _formatter,
      ).single.notes.split('\n').last;
      const byCategory = ExpenseLineGrouping.byCategory;
      const byVendor = ExpenseLineGrouping.byVendor;
      expect(
        notesOf(byCategory, categoryId: 'c_uber', vendorId: 'v_uber'),
        '01/03/2026',
      );
      expect(
        notesOf(byVendor, categoryId: 'c_uber', vendorId: 'v_uber'),
        '01/03/2026',
      );
      expect(notesOf(byCategory, categoryId: 'c_meals'), '01/03/2026');
      expect(notesOf(byVendor, vendorId: 'v_acme'), '01/03/2026');
      // No heading names these.
      expect(notesOf(byCategory), '#0042');
      expect(notesOf(byVendor, vendorId: 'v_none'), '#0042');
    });

    test('text typed for a line is used as it is, a cleared one is blank', () {
      final lines = expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        categoryNames: categories,
        vendorNames: vendors,
        formatter: _formatter,
        descriptions: const {'e1': 'Taxi to the site', 'e2': ''},
      );
      expect(lines[0].notes, 'Taxi to the site');
      expect(lines[1].notes, '');
      expect(lines[2].notes, 'Stamps');
    });

    test('one line per expense equals expenseToLineItem over the list', () {
      for (final inclusive in [false, true]) {
        expect(expensesToLineItems(mixed, invoiceInclusive: inclusive), [
          for (final e in mixed)
            expenseToLineItem(e, invoiceInclusive: inclusive),
        ]);
      }
    });

    test('markup reaches every line', () {
      final lines = expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        markupPercent: Decimal.fromInt(20),
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: categories,
      );
      expect(lines.map((l) => l.cost).toSet(), {Decimal.fromInt(12)});
    });

    test('by category: by name, case-insensitively, "No category" last; '
        'by date inside a run', () {
      final lines = expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: categories,
        formatter: _formatter,
        noCategoryLabel: 'No category',
      );
      expect(lines.map((l) => l.expenseId), ['e4', 'e2', 'e1', 'e5', 'e3']);
      expect(lines.map((l) => l.notes), [
        '${_h}meals</div>\nLunch',
        // No public notes and no vendor's name: its date.
        '01/03/2026',
        '${_h}Travel</div>\nTaxi',
        // Undated, after the dated one.
        'Hotel',
        '${_h}No category</div>\nStamps',
      ]);
    });

    test('by vendor: the run with none last', () {
      final lines = expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byVendor,
        vendorNames: vendors,
        noVendorLabel: 'No vendor',
      );
      expect(lines.map((l) => l.expenseId), ['e2', 'e4', 'e1', 'e3', 'e5']);
      expect(lines.map((l) => l.notes), [
        '${_h}Acme</div>\n#0042',
        '${_h}Zed Cabs</div>\nLunch',
        'Taxi',
        '${_h}No vendor</div>\nStamps',
        'Hotel',
      ]);
    });

    test('the categories the names can not resolve share one headed run, '
        'after the named and before none', () {
      final lines = expensesToLineItems(
        [
          _expense('a', publicNotes: 'A'),
          _expense('b', publicNotes: 'B', categoryId: 'c_gone'),
          _expense('c', publicNotes: 'C', categoryId: 'c_travel'),
          _expense('d', publicNotes: 'D', categoryId: 'c_other_gone'),
        ],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: categories,
      );
      expect(lines.map((l) => l.notes), [
        '${_h}Travel</div>\nC',
        '${_h}Unnamed category</div>\nB',
        'D',
        '${_h}No category</div>\nA',
      ]);
    });

    test(
      'a vendor with a blank name is headed as unnamed, never by its id',
      () {
        final lines = expensesToLineItems(
          [
            _expense('a', publicNotes: 'A', vendorId: 'v_blank'),
            _expense('b', publicNotes: 'B', vendorId: 'v_acme'),
          ],
          invoiceInclusive: false,
          grouping: ExpenseLineGrouping.byVendor,
          vendorNames: const {'v_blank': '  ', 'v_acme': 'Acme'},
        );
        expect(lines.map((l) => l.notes), [
          '${_h}Acme</div>\nB',
          '${_h}Unnamed vendor</div>\nA',
        ]);
        expect(lines.any((l) => l.notes.contains('v_blank')), isFalse);
      },
    );

    test('under every grouping each line sits under the heading of its own '
        'run', () {
      final expenses = [
        ...mixed,
        _expense('g1', categoryId: 'c_gone', vendorId: 'v_gone'),
        _expense('g2', categoryId: 'c_gone2', vendorId: 'v_blank'),
      ];
      final vendorsWithBlank = {...vendors, 'v_blank': ''};
      String runOf(ExpenseLineGrouping g, String id) {
        final e = expenses.firstWhere((x) => x.id == id);
        String named(String key, Map<String, String> names) => key.isEmpty
            ? 'none'
            : (names[key] ?? '').trim().isEmpty
            ? 'unnamed'
            : key;
        return switch (g) {
          ExpenseLineGrouping.byCategory => named(e.categoryId, categories),
          ExpenseLineGrouping.byVendor => named(e.vendorId, vendorsWithBlank),
          ExpenseLineGrouping.byDate => e.date?.toIso() ?? 'none',
          ExpenseLineGrouping.perExpense => '',
        };
      }

      for (final g in ExpenseLineGrouping.values) {
        if (g == ExpenseLineGrouping.perExpense) continue;
        final lines = expensesToLineItems(
          expenses,
          invoiceInclusive: false,
          grouping: g,
          categoryNames: categories,
          vendorNames: vendorsWithBlank,
        );
        expect(lines.first.notes, startsWith(_h), reason: g.id);
        final seen = <String>{};
        String? current;
        for (final line in lines) {
          final run = runOf(g, line.expenseId!);
          if (line.notes.startsWith(_h)) {
            expect(seen.add(run), isTrue, reason: '${g.id}: one run per key');
            current = run;
          }
          expect(run, current, reason: '${g.id}: ${line.expenseId}');
        }
      }
    });

    test('a name that begins another sorts first whatever the ids, and an '
        'accented name sorts with its letters', () {
      final lines = expensesToLineItems(
        [
          _expense('a', categoryId: 'c_zoo', publicNotes: 'A'),
          _expense('b', categoryId: 'c_air', publicNotes: 'B'),
          _expense('c', categoryId: 'zz', publicNotes: 'C'),
          _expense('d', categoryId: 'c_etude', publicNotes: 'D'),
          _expense('e', categoryId: 'c_fuel', publicNotes: 'E'),
        ],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {
          'c_zoo': 'Zoo',
          'c_air': 'Travel Air',
          // An id that sorts after " air": once, "Travel" went second.
          'zz': 'Travel',
          'c_etude': 'Étude',
          'c_fuel': 'Fuel',
        },
      );
      expect(lines.map((l) => l.expenseId), ['d', 'e', 'c', 'b', 'a']);
    });

    test('two categories sharing a name stay apart', () {
      final lines = expensesToLineItems(
        [
          _expense('a', categoryId: 'c2', publicNotes: 'A'),
          _expense('b', categoryId: 'c1', publicNotes: 'B'),
          _expense('c', categoryId: 'c2', publicNotes: 'C'),
        ],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {'c1': 'Fuel', 'c2': 'fuel'},
      );
      expect(lines.map((l) => l.expenseId), ['b', 'a', 'c']);
      expect(
        lines.where((l) => l.notes.startsWith(_h)).length,
        2,
        reason: 'one heading per category, not one per name',
      );
    });

    test('by date: date order, headed through the formatter; the undated '
        'last, under No date', () {
      final lines = expensesToLineItems(
        mixed,
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byDate,
        formatter: _formatter,
      );
      expect(lines.map((l) => l.expenseId), ['e4', 'e2', 'e1', 'e3', 'e5']);
      expect(lines.map((l) => l.notes), [
        '${_h}28/02/2026</div>\nLunch',
        '${_h}01/03/2026</div>\n#0042',
        '${_h}02/03/2026</div>\nTaxi',
        'Stamps',
        '${_h}No date</div>\nHotel',
      ]);
    });

    test('by date without a formatter heads with the ISO date', () {
      final lines = expensesToLineItems(
        [_expense('a', date: '2026-03-01', publicNotes: 'A')],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byDate,
      );
      expect(lines.single.notes, '${_h}2026-03-01</div>\nA');
    });

    test('a heading is HTML-escaped', () {
      final lines = expensesToLineItems(
        [_expense('a', categoryId: 'c', publicNotes: 'Kit')],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {'c': 'R&D <x>'},
      );
      expect(lines.single.notes, '${_h}R&amp;D &lt;x&gt;</div>\nKit');
    });

    test('a heading over an expense with no notes or number', () {
      final lines = expensesToLineItems(
        [_expense('a', categoryId: 'c')],
        invoiceInclusive: false,
        grouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {'c': 'Fuel'},
      );
      expect(lines.single.notes, '${_h}Fuel</div>');
    });

    test('every grouping keeps one line per expense, each with its id', () {
      for (final g in ExpenseLineGrouping.values) {
        final lines = expensesToLineItems(
          mixed,
          invoiceInclusive: false,
          grouping: g,
          categoryNames: categories,
          vendorNames: vendors,
        );
        expect(lines, hasLength(mixed.length), reason: g.id);
        expect(
          lines.map((l) => l.expenseId).toSet(),
          mixed.map((e) => e.id).toSet(),
          reason: g.id,
        );
        expect(lines.map((l) => l.cost).toSet(), {
          Decimal.fromInt(10),
        }, reason: g.id);
      }
    });
  });

  group('expenseLineHeadingCount', () {
    final expenses = [
      _expense('a', categoryId: 'c1', vendorId: 'v1', date: '2026-01-01'),
      _expense('b', categoryId: 'c1', date: '2026-01-02'),
      _expense('c', categoryId: 'c_gone', date: '2026-01-02'),
      _expense('d'),
    ];

    test('counts every run, each headed', () {
      int count(ExpenseLineGrouping g) => expenseLineHeadingCount(
        expenses,
        g,
        categoryNames: const {'c1': 'Fuel'},
        vendorNames: const {'v1': 'Acme'},
      );
      expect(count(ExpenseLineGrouping.perExpense), 0);
      // Fuel, Unnamed category (c_gone), No category.
      expect(count(ExpenseLineGrouping.byCategory), 3);
      // Acme, No vendor.
      expect(count(ExpenseLineGrouping.byVendor), 2);
      // Two dates and No date.
      expect(count(ExpenseLineGrouping.byDate), 3);
    });

    test('agrees with the headings the lines carry', () {
      for (final g in ExpenseLineGrouping.values) {
        final lines = expensesToLineItems(
          expenses,
          invoiceInclusive: false,
          grouping: g,
          categoryNames: const {'c1': 'Fuel'},
          vendorNames: const {'v1': 'Acme'},
        );
        expect(
          lines.where((l) => l.notes.startsWith(_h)).length,
          expenseLineHeadingCount(
            expenses,
            g,
            categoryNames: const {'c1': 'Fuel'},
            vendorNames: const {'v1': 'Acme'},
          ),
          reason: g.id,
        );
      }
    });
  });

  group('projectInvoiceLineItems expense grouping', () {
    test('defaults to one line per expense, in the given order', () {
      final expenses = [
        _expense('e1', categoryId: 'c2', publicNotes: 'One'),
        _expense('e2', categoryId: 'c1', publicNotes: 'Two'),
      ];
      final items = projectInvoiceLineItems(
        tasks: const [],
        expenses: expenses,
        invoiceInclusive: false,
      );
      expect(items, [
        for (final e in expenses) expenseToLineItem(e, invoiceInclusive: false),
      ]);
    });

    test('routes its expenses through the grouping and the markup, still '
        'dropping what it never bills', () {
      final items = projectInvoiceLineItems(
        tasks: const [],
        expenses: [
          _expense('e1', categoryId: 'c2', publicNotes: 'One'),
          _expense('e2', categoryId: 'c1', publicNotes: 'Two'),
          _expense('e3', categoryId: 'c1', publicNotes: 'Off'),
          _expense('tmp_x', categoryId: 'c1'),
          _expense('e4', categoryId: 'c1', shouldBeInvoiced: false),
        ],
        excludedExpenseIds: const {'e3'},
        invoiceInclusive: false,
        markupPercent: Decimal.fromInt(50),
        expenseGrouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {'c1': 'Alpha', 'c2': 'Beta'},
      );
      expect(items.map((l) => l.expenseId), ['e2', 'e1']);
      expect(items.map((l) => l.notes), [
        '${_h}Alpha</div>\nTwo',
        '${_h}Beta</div>\nOne',
      ]);
      expect(items.map((l) => l.cost).toSet(), {Decimal.fromInt(15)});
    });

    final task = Task(
      id: 't1',
      number: '1',
      description: 'Design',
      rate: Decimal.fromInt(100),
      invoiceId: '',
      clientId: '',
      projectId: '',
      statusId: '',
      statusOrder: 0,
      assignedUserId: '',
      timeLog: [
        TimeEntry(
          start: DateTime.utc(2026, 3, 2, 12),
          stop: DateTime.utc(2026, 3, 2, 13),
        ),
      ],
      customValue1: '',
      customValue2: '',
      customValue3: '',
      customValue4: '',
      updatedAt: DateTime.utc(2026),
      createdAt: DateTime.utc(2026),
      archivedAt: null,
      isDeleted: false,
    );
    final expenses = [
      _expense('e1', categoryId: 'c1', publicNotes: 'One'),
      _expense('e2', categoryId: 'c2', publicNotes: 'Two'),
    ];

    test('grouped expenses go after unheaded task lines, never over them', () {
      final items = projectInvoiceLineItems(
        tasks: [task],
        expenses: expenses,
        invoiceInclusive: false,
        expenseGrouping: ExpenseLineGrouping.byCategory,
        categoryNames: const {'c1': 'Alpha', 'c2': 'Beta'},
        now: DateTime.utc(2026, 4),
      );
      expect(items.map((l) => l.expenseId ?? l.taskId), ['t1', 'e1', 'e2']);
      // Every line after the first heading is its run's.
      expect(items.last.notes, isNot(contains('Design')));
    });

    test('one line per expense keeps its order: expenses, then tasks', () {
      final items = projectInvoiceLineItems(
        tasks: [task],
        expenses: expenses,
        invoiceInclusive: false,
        now: DateTime.utc(2026, 4),
      );
      expect(items.map((l) => l.expenseId ?? l.taskId), ['e1', 'e2', 't1']);
    });
  });
}
