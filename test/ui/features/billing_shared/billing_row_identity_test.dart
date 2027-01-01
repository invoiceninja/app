import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/currency.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/datetime_format.dart';
import 'package:admin/ui/core/list/embedded_list_parent_scope.dart';
import 'package:admin/ui/core/widgets/formatter_scope.dart';
import 'package:admin/ui/features/billing_shared/billing_row_identity.dart';
import 'package:admin/utils/formatting.dart';

import '../../../_localization_helper.dart';

/// The narrow billing row leads with who the document is for, so a phone user
/// sees the whole client name — user feedback, Dec 2026: on a 360 px phone
/// "#R2235" / "Emy Be… · Due 12/18/…" left the name about twelve characters.
final _formatter = Formatter(
  settings: CompanyFormatSettings.fallback,
  currencies: {
    '1': Currency(
      id: '1',
      name: 'USD',
      code: 'USD',
      symbol: r'$',
      precision: 2,
      thousandSeparator: ',',
      decimalSeparator: '.',
      swapCurrencySymbol: false,
      exchangeRate: Decimal.one,
    ),
  },
  countries: const {},
  dateFormats: const {'5': DatetimeFormat(id: '5', format: 'MMM d, yyyy')},
);

const _longName = 'Emy Bergstrom-Halvorsen Consulting Group';

void main() {
  final due = Date(2030, 3, 14);
  final dueText = 'Due ${_formatter.date(due.toIso())}';

  int? partyMaxLines;

  Widget identity({String partyId = 'c1', Date? date}) => BillingRowIdentity(
    number: 'R2235',
    partyId: partyId,
    party: (style, maxLines) {
      partyMaxLines = maxLines;
      return Text(
        _longName,
        style: style,
        maxLines: maxLines,
        overflow: TextOverflow.ellipsis,
      );
    },
    date: date,
  );

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    String? embeddedUnder,
    double width = 180,
  }) async {
    partyMaxLines = null;
    Widget body = SizedBox(width: width, child: child);
    if (embeddedUnder != null) {
      body = EmbeddedListParentScope(parentId: embeddedUnder, child: body);
    }
    await tester.pumpWidget(
      MaterialApp(
        theme: buildInTheme(InTheme.light),
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Scaffold(
          body: FormatterScope(
            formatter: _formatter,
            child: Align(alignment: AlignmentDirectional.topStart, child: body),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the party leads, over the number and the date', (tester) async {
    await pump(tester, identity(date: due));
    final name = tester.getRect(find.text(_longName));
    final number = tester.getRect(find.text('#R2235'));
    final date = tester.getRect(find.text(dueText));
    expect(name.bottom, lessThanOrEqualTo(number.top));
    expect(number.center.dy, date.center.dy, reason: 'one line');
    expect(number.left, lessThan(date.left));
  });

  testWidgets('a long name takes two lines instead of ellipsizing at once', (
    tester,
  ) async {
    await pump(tester, identity(date: due));
    expect(partyMaxLines, 2);
    final line = tester.getSize(find.text('#R2235')).height;
    expect(
      tester.getSize(find.text(_longName)).height,
      greaterThan(line * 1.5),
      reason: 'at 180 px the name wraps onto its second line',
    );
  });

  testWidgets('no party: the number leads and the date follows', (
    tester,
  ) async {
    await pump(tester, identity(partyId: '', date: due));
    expect(find.text(_longName), findsNothing);
    expect(
      tester.getRect(find.text('#R2235')).bottom,
      lessThanOrEqualTo(tester.getRect(find.text(dueText)).top),
    );
  });

  testWidgets(
    "a document's own date is bare, and a screen reader hears what it is",
    (tester) async {
      final own = _formatter.date(due.toIso());
      await pump(
        tester,
        BillingRowIdentity(
          number: 'R2235',
          partyId: 'c1',
          party: (style, maxLines) => Text(_longName, style: style),
          date: due,
          dateLabelKey: null,
          spokenDateLabel: 'Invoice Date',
        ),
      );
      expect(find.text(own), findsOneWidget);
      expect(find.text(dueText), findsNothing);
      expect(find.bySemanticsLabel('Invoice Date $own'), findsOneWidget);
    },
  );

  testWidgets('no date: the number alone under the party', (tester) async {
    await pump(tester, identity());
    expect(find.text('#R2235'), findsOneWidget);
    expect(find.textContaining('·'), findsNothing);
  });

  testWidgets('embedded under its own party: the name is not repeated', (
    tester,
  ) async {
    await pump(tester, identity(date: due), embeddedUnder: 'c1');
    expect(find.text(_longName), findsNothing);
    expect(
      tester.getRect(find.text('#R2235')).bottom,
      lessThanOrEqualTo(tester.getRect(find.text(dueText)).top),
    );
  });

  testWidgets('embedded under another record (a project): the party leads', (
    tester,
  ) async {
    await pump(tester, identity(date: due), embeddedUnder: 'p1');
    expect(find.text(_longName), findsOneWidget);
  });
}
