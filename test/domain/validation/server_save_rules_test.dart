import 'package:decimal/decimal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/billing/line_item.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/validation/server_save_rules.dart';
import 'package:admin/ui/features/invoices/view_models/invoice_edit_view_model.dart';
import 'package:admin/ui/features/recurring_invoices/view_models/recurring_invoice_edit_view_model.dart';

/// docs/form-fields.md § A save the server would refuse is refused on the
/// device. Each rule is the server's (`Store*Request` / `Update*Request`),
/// keyed as its 422 keys it.
void main() {
  Decimal d(String s) => Decimal.parse(s);

  group('overServerMax', () {
    test('only a value above 99999999999999 is refused', () {
      expect(
        overServerMax({
          'a': d('99999999999999'),
          'b': d('100000000000000'),
          'c': d('-100000000000000'),
        }),
        {'b': SaveRuleError.tooLarge},
      );
    });
  });

  group('billingDocAmountErrors', () {
    test('amount is the sum of cost times quantity', () {
      final draft = emptyInvoice().copyWith(
        lineItems: [
          emptyLineItem().copyWith(cost: d('60000000000000'), quantity: d('1')),
          emptyLineItem().copyWith(cost: d('50000000000000'), quantity: d('1')),
        ],
      );
      expect(billingDocAmountErrors(draft), {'amount': SaveRuleError.tooLarge});
    });

    test('discount and the surcharges are capped on their own keys', () {
      final draft = emptyInvoice().copyWith(
        discount: d('100000000000000'),
        customSurcharge3: d('100000000000000'),
      );
      expect(billingDocAmountErrors(draft), {
        'discount': SaveRuleError.tooLarge,
        'custom_surcharge3': SaveRuleError.tooLarge,
      });
    });

    test('an ordinary invoice passes', () {
      final draft = emptyInvoice().copyWith(
        lineItems: [emptyLineItem().copyWith(cost: d('10'), quantity: d('3'))],
      );
      expect(billingDocAmountErrors(draft), isEmpty);
    });
  });

  group('partialNeedsDueDate', () {
    final dated = emptyInvoice().copyWith(
      partial: d('10'),
      partialDueDate: const Date(2026, 1, 5),
    );

    test('a partial due date with no due date is refused', () {
      expect(partialNeedsDueDate(dated), {'due_date': SaveRuleError.required});
    });

    test('a due date satisfies it', () {
      expect(
        partialNeedsDueDate(dated.copyWith(dueDate: const Date(2026, 2, 1))),
        isEmpty,
      );
    });

    test('a zero partial drops the partial due date first', () {
      expect(
        partialNeedsDueDate(dated.copyWith(partial: Decimal.zero)),
        isEmpty,
      );
    });
  });

  group('nextSendDateErrors', () {
    // 2026-03-10 at 23:30 in UTC−5 is already 2026-03-11 on the server.
    final now = DateTime.utc(2026, 3, 11, 4, 30);

    test('yesterday on the server clock is the earliest allowed', () {
      expect(nextSendDateErrors(const Date(2026, 3, 10), now: now), isEmpty);
      expect(nextSendDateErrors(const Date(2026, 3, 9), now: now), {
        'next_send_date': SaveRuleError.tooEarly,
      });
    });

    test('a blank date asks nothing', () {
      expect(nextSendDateErrors(null, now: now), isEmpty);
    });

    test('applies to a recurring invoice draft', () {
      final draft = emptyRecurringInvoice().copyWith(
        nextSendDate: const Date(2020, 1, 1),
      );
      expect(nextSendDateErrors(draft.nextSendDate), isNotEmpty);
    });
  });

  group('contact emails', () {
    test('Laravel accepts a@b, refuses a missing side or a space', () {
      expect(isAcceptableEmail('a@b'), isTrue);
      expect(isAcceptableEmail(' jo@example.com '), isTrue);
      expect(isAcceptableEmail('jo@'), isFalse);
      expect(isAcceptableEmail('@example.com'), isFalse);
      expect(isAcceptableEmail('jo example@x.com'), isFalse);
      expect(isAcceptableEmail('jo@x..com'), isFalse);
      expect(isAcceptableEmail('jo@@x.com'), isFalse);
    });

    test('a blank email asks nothing; a malformed one is flagged by row', () {
      expect(contactEmailErrors(['', 'bad', 'ok@x.com']), {
        'contacts.1.email': SaveRuleError.invalidEmail,
      });
    });

    test('distinct flags every row of the set, exactly (case counts)', () {
      expect(contactEmailErrors(['a@x.com', 'b@x.com', 'a@x.com ']), {
        'contacts.0.email': SaveRuleError.duplicate,
        'contacts.2.email': SaveRuleError.duplicate,
      });
      expect(contactEmailErrors(['a@x.com', 'A@x.com']), isEmpty);
    });

    test('blank contacts seeded by the server never collide', () {
      expect(contactEmailErrors(['', '', '']), isEmpty);
    });
  });

  group('paymentOverpaysInvoices', () {
    test(
      'a row above its invoice\'s open amount is refused, by wire index',
      () {
        expect(
          paymentOverpaysInvoices(
            [
              (invoiceId: 'a', amount: d('50')),
              (invoiceId: 'b', amount: d('120')),
            ],
            {'a': d('50'), 'b': d('100')},
          ),
          {'invoices.1.amount': SaveRuleError.exceedsBalance},
        );
      },
    );

    test(
      'an invoice whose open amount the form never learned asks nothing',
      () {
        expect(
          paymentOverpaysInvoices([(invoiceId: 'a', amount: d('9'))], {}),
          isEmpty,
        );
      },
    );
  });
}
