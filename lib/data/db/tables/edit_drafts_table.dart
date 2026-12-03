import 'package:drift/drift.dart';

/// What an edit screen holds that has not been saved yet, kept on the device
/// so a crash, a freeze the user force-quits, an OS kill or a power cut does
/// not lose it (docs/unsaved-edit-drafts.md).
///
/// One row per open editor ([owner]), written a moment after the last change
/// and whenever the app is backgrounded, and deleted when the editor is left
/// clean — saved, discarded, or never touched. A row whose [owner] is not an
/// editor open in this process was not closed cleanly: the editor offers it
/// back when it opens on the same record, and the shell names it once per
/// launch. Restoring only fills the form; nothing here is ever sent.
///
/// Durable (`kTableRetention`): the user's own unsaved work, which exists
/// nowhere else. Scoped by company and user, and wiped with the rest of the
/// local data by a sign-out that destroys it. Added in schema v22, beside
/// the `drafts` table v1 declared and nothing ever wrote.
@DataClassName('EditDraftRow')
class EditDrafts extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get companyId => text().named('company_id')();
  TextColumn get userId => text().named('user_id')();

  /// The outbox wire name of the record's entity (`invoice`, `client`).
  TextColumn get entityType => text().named('entity_type')();

  /// The record the editor was open on — a `tmp_` id for one whose create has
  /// not landed — or `''` for a new record's form.
  TextColumn get recordId => text().named('record_id')();

  /// The entity's route (`/invoices`), for the way back to the editor.
  TextColumn get route => text()();

  /// The editor that writes the row: a token of this process's launch and
  /// the editor (`EditDraftRepository`). Any other value is a row nobody
  /// closed.
  TextColumn get owner => text()();

  /// The record as the form opened on it, as the save would send it (its
  /// `toApiJson`) — what a restore compares the draft against, so only the
  /// fields the user changed are laid over the record as stored by then. Null
  /// for a new record.
  TextColumn get baseJson => text().named('base_json').nullable()();

  /// The form's draft, as the save would send it.
  TextColumn get draftJson => text().named('draft_json')();

  /// What the record is called where the draft is offered ("Invoice · 0042"),
  /// in the language of the moment it was written.
  TextColumn get label => text().withDefault(const Constant(''))();

  IntColumn get createdAt => integer().named('created_at')();
  IntColumn get updatedAt => integer().named('updated_at')();
}
