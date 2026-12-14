import 'package:flutter/foundation.dart';

import 'package:admin/data/models/domain/company_settings.dart';

/// The dashboard's "Start getting paid" checklist, as pure facts → rows
/// (docs/first-run-welcome.md). In the order the work is done: the business
/// is set up already (the wizard did it, so the bar starts with progress),
/// then clients, the logo, payment terms and reminders, the first invoice,
/// and being paid for it.
///
/// [tapToPay] is optional and last, after every required step: offered only
/// to someone who can finish it (an iPhone that can take Tap to Pay on iPhone,
/// in an iPhone country), and never counted — the card is complete without it
/// (docs/in-person-payments.md).
enum SetupChecklistItem {
  business,
  clients,
  logo,
  terms,
  invoice,
  payments,
  tapToPay,
}

/// Where the logo stands. An upload queued in the outbox counts as done — the
/// user did it, and the row must not read "not done" while it is offline.
enum LogoUploadState { none, uploading, failed }

enum ChecklistRowState { done, uploading, failed, todo }

@immutable
class SetupChecklistFacts {
  const SetupChecklistFacts({
    this.hasLogo = false,
    this.logoUpload = LogoUploadState.none,
    this.sentInvoice = false,
    this.hasGateway = false,
    this.hasClient = false,
    this.hasTermsOrReminders = false,
    this.tapToPay,
  });

  final bool hasLogo;
  final LogoUploadState logoUpload;

  /// An invoice past draft exists.
  final bool sentInvoice;
  final bool hasGateway;
  final bool hasClient;

  /// The company has default payment terms (`settings.payment_terms` not
  /// blank) or an invoice reminder switched on. Both start off on a new
  /// company (`CompanySettings::defaults()`), so either one is the user's
  /// own choice.
  final bool hasTermsOrReminders;

  /// Tap to Pay on iPhone: null when not offered here, else whether it's set
  /// up.
  final bool? tapToPay;

  @override
  bool operator ==(Object other) =>
      other is SetupChecklistFacts &&
      other.hasLogo == hasLogo &&
      other.logoUpload == logoUpload &&
      other.sentInvoice == sentInvoice &&
      other.hasGateway == hasGateway &&
      other.hasClient == hasClient &&
      other.hasTermsOrReminders == hasTermsOrReminders &&
      other.tapToPay == tapToPay;

  @override
  int get hashCode => Object.hash(
    hasLogo,
    logoUpload,
    sentInvoice,
    hasGateway,
    hasClient,
    hasTermsOrReminders,
    tapToPay,
  );
}

/// The terms step's tick: default payment terms chosen, or an invoice
/// reminder on. Read from the company's own settings, so a change made on the
/// web counts as well.
bool termsOrRemindersSet(CompanySettings? s) {
  if (s == null) return false;
  return (s.paymentTerms ?? '').trim().isNotEmpty ||
      (s.enableReminder1 ?? false) ||
      (s.enableReminder2 ?? false) ||
      (s.enableReminder3 ?? false) ||
      (s.enableReminderEndless ?? false);
}

@immutable
class SetupChecklistRow {
  const SetupChecklistRow(this.item, this.state);

  final SetupChecklistItem item;
  final ChecklistRowState state;

  /// Counts toward progress: done, or an upload on its way.
  bool get isComplete =>
      state == ChecklistRowState.done || state == ChecklistRowState.uploading;

  /// Counts toward the progress and "all done" — every step but the
  /// optional Tap to Pay on iPhone one.
  bool get counts => item != SetupChecklistItem.tapToPay;

  String get id => item.name;
}

List<SetupChecklistRow> setupChecklistRows(SetupChecklistFacts f) {
  ChecklistRowState flag(bool done) =>
      done ? ChecklistRowState.done : ChecklistRowState.todo;
  final logo = f.hasLogo
      ? ChecklistRowState.done
      : switch (f.logoUpload) {
          LogoUploadState.uploading => ChecklistRowState.uploading,
          LogoUploadState.failed => ChecklistRowState.failed,
          LogoUploadState.none => ChecklistRowState.todo,
        };
  return [
    const SetupChecklistRow(
      SetupChecklistItem.business,
      ChecklistRowState.done,
    ),
    SetupChecklistRow(SetupChecklistItem.clients, flag(f.hasClient)),
    SetupChecklistRow(SetupChecklistItem.logo, logo),
    SetupChecklistRow(SetupChecklistItem.terms, flag(f.hasTermsOrReminders)),
    SetupChecklistRow(SetupChecklistItem.invoice, flag(f.sentInvoice)),
    SetupChecklistRow(SetupChecklistItem.payments, flag(f.hasGateway)),
    if (f.tapToPay case final tapToPay?)
      SetupChecklistRow(SetupChecklistItem.tapToPay, flag(tapToPay)),
  ];
}

/// The step to do next: a logo that failed to upload, so its Retry leads,
/// else the first not yet complete. The optional Tap to Pay on iPhone row
/// never leads.
SetupChecklistItem? nextChecklistItem(List<SetupChecklistRow> rows) {
  final todo = rows.where((r) => r.counts && !r.isComplete);
  return (todo.where((r) => r.state == ChecklistRowState.failed).firstOrNull ??
          todo.firstOrNull)
      ?.item;
}

/// The step the card shows: the one the user [picked] while it is still to
/// do, else [nextChecklistItem].
SetupChecklistItem? activeChecklistItem(
  List<SetupChecklistRow> rows, {
  SetupChecklistItem? picked,
}) => rows.any((r) => r.item == picked && r.counts && !r.isComplete)
    ? picked
    : nextChecklistItem(rows);

int completedCount(List<SetupChecklistRow> rows) =>
    rows.where((r) => r.counts && r.isComplete).length;

/// The steps that count toward progress.
int countedTotal(List<SetupChecklistRow> rows) =>
    rows.where((r) => r.counts).length;

/// Item ids that count as done, as the card remembers them between visits.
Set<String> doneIds(List<SetupChecklistRow> rows) => {
  for (final r in rows)
    if (r.isComplete) r.id,
};
