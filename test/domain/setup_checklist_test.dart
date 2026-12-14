import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/domain/setup_checklist.dart';

/// The dashboard checklist's rows (docs/first-run-welcome.md): ordered for
/// the first sent invoice, starting with progress, and honest about a logo
/// that is still on its way.
void main() {
  ChecklistRowState stateOf(SetupChecklistFacts f, SetupChecklistItem i) =>
      setupChecklistRows(f).firstWhere((r) => r.item == i).state;

  test('a fresh company starts one in, with clients next', () {
    final rows = setupChecklistRows(const SetupChecklistFacts());
    expect(rows.map((r) => r.item), [
      for (final i in SetupChecklistItem.values)
        if (i != SetupChecklistItem.tapToPay) i,
    ], reason: 'Tap to Pay on iPhone only where it is offered');
    expect(completedCount(rows), 1);
    expect(nextChecklistItem(rows), SetupChecklistItem.clients);
  });

  test('a logo queued in the outbox counts as done', () {
    const f = SetupChecklistFacts(
      hasClient: true,
      logoUpload: LogoUploadState.uploading,
    );
    expect(stateOf(f, SetupChecklistItem.logo), ChecklistRowState.uploading);
    final rows = setupChecklistRows(f);
    expect(completedCount(rows), 3);
    expect(nextChecklistItem(rows), SetupChecklistItem.terms);
  });

  test('a failed upload is not done, and leads so Retry is first', () {
    const f = SetupChecklistFacts(logoUpload: LogoUploadState.failed);
    expect(stateOf(f, SetupChecklistItem.logo), ChecklistRowState.failed);
    expect(nextChecklistItem(setupChecklistRows(f)), SetupChecklistItem.logo);
  });

  test('a logo on the company wins over any upload state', () {
    const f = SetupChecklistFacts(
      hasLogo: true,
      logoUpload: LogoUploadState.failed,
    );
    expect(stateOf(f, SetupChecklistItem.logo), ChecklistRowState.done);
  });

  // Payment terms and reminders are what new users miss most: the step sits
  // after the logo and before the first invoice, which they shape.
  test('terms and reminders come after the logo, before the invoice', () {
    final rows = setupChecklistRows(
      const SetupChecklistFacts(hasLogo: true, hasClient: true),
    );
    expect(rows.map((r) => r.item).toList().sublist(2, 5), [
      SetupChecklistItem.logo,
      SetupChecklistItem.terms,
      SetupChecklistItem.invoice,
    ]);
    expect(nextChecklistItem(rows), SetupChecklistItem.terms);
    expect(countedTotal(rows), 6);
  });

  test('terms count as done once payment terms are set or a reminder is '
      'on, from the company settings', () {
    expect(termsOrRemindersSet(null), isFalse);
    expect(termsOrRemindersSet(const CompanySettings()), isFalse);
    // A new company's defaults: no terms, every reminder off.
    expect(
      termsOrRemindersSet(
        const CompanySettings(
          paymentTerms: '',
          enableReminder1: false,
          enableReminder2: false,
          enableReminder3: false,
          enableReminderEndless: false,
        ),
      ),
      isFalse,
    );
    // Net 0 is a choice too.
    expect(
      termsOrRemindersSet(const CompanySettings(paymentTerms: '0')),
      isTrue,
    );
    expect(
      termsOrRemindersSet(const CompanySettings(paymentTerms: '30')),
      isTrue,
    );
    expect(
      termsOrRemindersSet(const CompanySettings(enableReminder2: true)),
      isTrue,
    );
    expect(
      termsOrRemindersSet(const CompanySettings(enableReminderEndless: true)),
      isTrue,
    );
    const f = SetupChecklistFacts(hasTermsOrReminders: true);
    expect(stateOf(f, SetupChecklistItem.terms), ChecklistRowState.done);
  });

  test('sending the first invoice comes before payments', () {
    const f = SetupChecklistFacts(
      hasLogo: true,
      hasClient: true,
      hasTermsOrReminders: true,
    );
    expect(
      nextChecklistItem(setupChecklistRows(f)),
      SetupChecklistItem.invoice,
    );
  });

  test('a picked step shows until it is done, then the next one does', () {
    final rows = setupChecklistRows(const SetupChecklistFacts());
    SetupChecklistItem? shown(List<SetupChecklistRow> rows) =>
        activeChecklistItem(rows, picked: SetupChecklistItem.invoice);
    expect(shown(rows), SetupChecklistItem.invoice);
    expect(
      shown(setupChecklistRows(const SetupChecklistFacts(sentInvoice: true))),
      SetupChecklistItem.clients,
    );
    expect(
      activeChecklistItem(rows, picked: SetupChecklistItem.business),
      SetupChecklistItem.clients,
    );
  });

  test('everything done has no next row', () {
    const f = SetupChecklistFacts(
      hasLogo: true,
      sentInvoice: true,
      hasGateway: true,
      hasClient: true,
      hasTermsOrReminders: true,
    );
    final rows = setupChecklistRows(f);
    expect(nextChecklistItem(rows), isNull);
    expect(completedCount(rows), rows.length);
    expect(doneIds(rows), {
      for (final i in SetupChecklistItem.values)
        if (i != SetupChecklistItem.tapToPay) i.name,
    });
  });

  test('Tap to Pay on iPhone comes last where it is offered, and '
      'never counts or leads', () {
    const f = SetupChecklistFacts(
      hasLogo: true,
      sentInvoice: true,
      hasGateway: true,
      tapToPay: false,
    );
    final rows = setupChecklistRows(f);
    expect(rows.last.item, SetupChecklistItem.tapToPay);
    expect(countedTotal(rows), 6);
    expect(completedCount(rows), 4);
    expect(nextChecklistItem(rows), SetupChecklistItem.clients);
    final all = setupChecklistRows(
      const SetupChecklistFacts(
        hasLogo: true,
        sentInvoice: true,
        hasGateway: true,
        hasClient: true,
        hasTermsOrReminders: true,
        tapToPay: false,
      ),
    );
    expect(nextChecklistItem(all), isNull);
    expect(completedCount(all), countedTotal(all));
  });
}
