import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:logging/logging.dart';

import 'package:admin/data/db/database_opener.dart';
import 'package:admin/data/db/db_open_exception.dart';
import 'package:admin/data/db/last_sent_date_backfill.dart';
import 'package:admin/data/db/nav_state_prefs_carry.dart';
import 'package:admin/data/db/open_failure.dart';
import 'package:admin/data/db/salvage.dart';
import 'package:admin/data/db/schema_repair.dart';
import 'package:admin/data/db/store_corruption.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';

import 'package:admin/data/db/dao/activity_records_dao.dart';
import 'package:admin/data/db/dao/bank_account_dao.dart';
import 'package:admin/data/db/dao/bank_transaction_dao.dart';
import 'package:admin/data/db/dao/client_dao.dart';
import 'package:admin/data/db/dao/companies_dao.dart';
import 'package:admin/data/db/dao/document_dao.dart';
import 'package:admin/data/db/dao/company_gateway_dao.dart';
import 'package:admin/data/db/dao/product_dao.dart';
import 'package:admin/data/db/dao/dashboard_cache_dao.dart';
import 'package:admin/data/db/dao/edit_drafts_dao.dart';
import 'package:admin/data/db/dao/help_bundles_dao.dart';
import 'package:admin/data/db/dao/expense_category_dao.dart';
import 'package:admin/data/db/dao/expense_dao.dart';
import 'package:admin/data/db/dao/credit_dao.dart';
import 'package:admin/data/db/dao/purchase_order_dao.dart';
import 'package:admin/data/db/dao/recurring_invoice_dao.dart';
import 'package:admin/data/db/dao/group_setting_dao.dart';
import 'package:admin/data/db/dao/id_remap_dao.dart';
import 'package:admin/data/db/dao/invoice_dao.dart';
import 'package:admin/data/db/dao/quote_dao.dart';
import 'package:admin/data/db/dao/nav_state_dao.dart';
import 'package:admin/data/db/dao/outbox_dao.dart';
import 'package:admin/data/db/dao/payment_dao.dart';
import 'package:admin/data/db/dao/payment_term_dao.dart';
import 'package:admin/data/db/dao/project_dao.dart';
import 'package:admin/data/db/dao/recurring_expense_dao.dart';
import 'package:admin/data/db/dao/saved_views_dao.dart';
import 'package:admin/data/db/dao/payment_link_dao.dart';
import 'package:admin/data/db/dao/schedule_dao.dart';
import 'package:admin/data/db/dao/statics_dao.dart';
import 'package:admin/data/db/dao/sync_state_dao.dart';
import 'package:admin/data/db/dao/system_log_dao.dart';
import 'package:admin/data/db/dao/tag_dao.dart';
import 'package:admin/data/db/dao/task_dao.dart';
import 'package:admin/data/db/dao/task_status_dao.dart';
import 'package:admin/data/db/dao/tax_rate_dao.dart';
import 'package:admin/data/db/dao/token_dao.dart';
import 'package:admin/data/db/dao/transaction_rule_dao.dart';
import 'package:admin/data/db/dao/user_dao.dart';
import 'package:admin/data/db/dao/webhook_dao.dart';
import 'package:admin/data/db/dao/user_settings_dao.dart';
import 'package:admin/data/db/dao/design_dao.dart';
import 'package:admin/data/db/dao/device_prefs_dao.dart';
import 'package:admin/data/db/dao/device_contact_link_dao.dart';
import 'package:admin/data/db/dao/vendor_dao.dart';
import 'package:admin/data/db/tables/bank_accounts_table.dart';
import 'package:admin/data/db/tables/bank_transactions_table.dart';
import 'package:admin/data/db/tables/clients_table.dart';
import 'package:admin/data/db/tables/help_bundles_table.dart';
import 'package:admin/data/db/tables/companies_table.dart';
import 'package:admin/data/db/tables/company_gateways_table.dart';
import 'package:admin/data/db/tables/dashboard_cache_table.dart';
import 'package:admin/data/db/tables/designs_table.dart';
import 'package:admin/data/db/tables/device_contact_links_table.dart';
import 'package:admin/data/db/tables/device_prefs_table.dart';
import 'package:admin/data/db/tables/document_records_table.dart';
import 'package:admin/data/db/tables/documents_table.dart';
import 'package:admin/data/db/tables/drafts_table.dart';
import 'package:admin/data/db/tables/edit_drafts_table.dart';
import 'package:admin/data/db/tables/expense_categories_table.dart';
import 'package:admin/data/db/tables/expenses_table.dart';
import 'package:admin/data/db/tables/group_settings_table.dart';
import 'package:admin/data/db/tables/id_remap_table.dart';
import 'package:admin/data/db/tables/credits_table.dart';
import 'package:admin/data/db/tables/purchase_orders_table.dart';
import 'package:admin/data/db/tables/recurring_invoices_table.dart';
import 'package:admin/data/db/tables/invoices_table.dart';
import 'package:admin/data/db/tables/quotes_table.dart';
import 'package:admin/data/db/tables/nav_state_table.dart';
import 'package:admin/data/db/tables/outbox_table.dart';
import 'package:admin/data/db/tables/payment_terms_table.dart';
import 'package:admin/data/db/tables/payments_table.dart';
import 'package:admin/data/db/tables/products_table.dart';
import 'package:admin/data/db/tables/projects_table.dart';
import 'package:admin/data/db/tables/recurring_expenses_table.dart';
import 'package:admin/data/db/tables/saved_views_table.dart';
import 'package:admin/data/db/tables/payment_links_table.dart';
import 'package:admin/data/db/tables/schedules_table.dart';
import 'package:admin/data/db/tables/statics_table.dart';
import 'package:admin/data/db/tables/sync_state_table.dart';
import 'package:admin/data/db/tables/system_logs_table.dart';
import 'package:admin/data/db/tables/activity_records_table.dart';
import 'package:admin/data/db/tables/tags_table.dart';
import 'package:admin/data/db/tables/task_statuses_table.dart';
import 'package:admin/data/db/tables/tasks_table.dart';
import 'package:admin/data/db/tables/tax_rates_table.dart';
import 'package:admin/data/db/tables/tokens_table.dart';
import 'package:admin/data/db/tables/transaction_rules_table.dart';
import 'package:admin/data/db/tables/user_settings_table.dart';
import 'package:admin/data/db/tables/user_table.dart';
import 'package:admin/data/db/tables/vendors_table.dart';
import 'package:admin/data/db/tables/webhooks_table.dart';

part 'app_database.g.dart';

final _log = Logger('AppDatabase');

@DriftDatabase(
  tables: [
    Clients,
    Products,
    Outbox,
    IdRemap,
    SyncStateRows,
    Statics,
    Drafts,
    EditDrafts,
    NavState,
    Companies,
    Accounts,
    Documents,
    UserSettings,
    Users,
    DashboardCache,
    SavedViews,
    GroupSettings,
    Tasks,
    TaskStatuses,
    Tags,
    Projects,
    CompanyGateways,
    PaymentTerms,
    TaxRates,
    ExpenseCategories,
    Vendors,
    Expenses,
    RecurringExpenses,
    Designs,
    PaymentLinks,
    Schedules,
    Invoices,
    Quotes,
    Credits,
    PurchaseOrders,
    RecurringInvoices,
    BankAccounts,
    BankTransactions,
    TransactionRules,
    Payments,
    SystemLogs,
    Webhooks,
    Tokens,
    DeviceContactLinks,
    DevicePrefs,
    DocumentRecords,
    HelpBundles,
    ActivityRecords,
    ActivityReviews,
  ],
  daos: [
    ClientDao,
    ProductDao,
    CompanyGatewayDao,
    OutboxDao,
    IdRemapDao,
    SyncStateDao,
    StaticsDao,
    EditDraftsDao,
    HelpBundlesDao,
    ActivityRecordsDao,
    NavStateDao,
    CompaniesDao,
    UserSettingsDao,
    UserDao,
    DashboardCacheDao,
    SavedViewsDao,
    GroupSettingDao,
    TaskDao,
    TaskStatusDao,
    TagDao,
    ProjectDao,
    PaymentTermDao,
    TaxRateDao,
    ExpenseCategoryDao,
    VendorDao,
    ExpenseDao,
    RecurringExpenseDao,
    DesignDao,
    PaymentLinkDao,
    ScheduleDao,
    InvoiceDao,
    QuoteDao,
    CreditDao,
    PurchaseOrderDao,
    RecurringInvoiceDao,
    BankAccountDao,
    BankTransactionDao,
    TransactionRuleDao,
    PaymentDao,
    SystemLogDao,
    WebhookDao,
    TokenDao,
    DeviceContactLinkDao,
    DevicePrefsDao,
    DocumentDao,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// Whether this open created the store — a fresh install, a cleared
  /// browser, or a reset (`OpenedDatabase.wasReset` tells that one apart).
  /// Set by [MigrationStrategy.onCreate], so it is meaningful only once the
  /// store has opened. The What's New dialog reads it to tell an update from
  /// an install (docs/whats-new-dialog.md).
  bool get createdThisOpen => _createdThisOpen;
  bool _createdThisOpen = false;

  /// Runs [body] with every commit it makes synced to disk.
  ///
  /// The native store runs `synchronous = NORMAL` in WAL
  /// (`configureStoreConnection`): a commit reaches the OS, not the disk, so a
  /// power cut can lose the last few. For nearly every write that is the
  /// trade the speed is worth. Not for the outbox's in-flight claim: lost, the
  /// row reads `pending` after the reboot and is sent again although the
  /// server may already have it, which is what `MutationKind.deliverySafety`
  /// exists to prevent. The writer is the one connection that commits, so
  /// `synchronous = FULL` on it syncs the WAL on each commit until the last
  /// overlapping call is done, then the setting goes back to what it was
  /// (NORMAL natively; on web and in memory the default, which is FULL
  /// already). docs/migrations.md § The native store runs in WAL.
  Future<T> durably<T>(Future<T> Function() body) async {
    if (_durableCalls++ == 0) _durableReady = _raiseSynchronous();
    try {
      await _durableReady;
      return await body();
    } finally {
      if (--_durableCalls == 0) await _restoreSynchronous();
    }
  }

  int _durableCalls = 0;
  Future<void>? _durableReady;
  int? _relaxedSynchronous;

  // Best-effort both ways: a claim that can't be made durable is still made,
  // as it was before the store ran in WAL.
  Future<void> _raiseSynchronous() async {
    try {
      _relaxedSynchronous ??=
          (await customSelect(
                'PRAGMA synchronous',
              ).getSingle()).data.values.first
              as int;
      await customStatement('PRAGMA synchronous = FULL');
    } catch (e) {
      _log.warning('Could not make a write durable: $e');
    }
  }

  Future<void> _restoreSynchronous() async {
    final relaxed = _relaxedSynchronous;
    if (relaxed == null) return;
    try {
      await customStatement('PRAGMA synchronous = $relaxed');
    } catch (e) {
      _log.warning('Could not restore synchronous = $relaxed: $e');
    }
  }

  @override
  int get schemaVersion => 28;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    // v1 is the shipped baseline (squashed pre-launch). The app is now in beta,
    // so installed databases hold real user data — every schema change from
    // here needs a real forward migration: bump `schemaVersion`, add an
    // `onUpgrade` step below, re-dump + re-generate, and extend the matrix test.
    // Skipping that is silent data loss — `isSchemaIntact()` (below) wipes any
    // DB whose columns don't match. Full workflow: `docs/migrations.md`.
    //
    // The company-scoped performance indexes and the Client filter indexes are
    // created imperatively (drift doesn't model them, so they're not part of
    // `createAll()`), hence the explicit calls here; `CREATE INDEX IF NOT
    // EXISTS` keeps this idempotent. NOTE: `onCreate` runs for fresh installs
    // only — `onUpgrade` re-runs both helpers so new indexes reach
    // already-installed databases.
    onCreate: (m) async {
      _createdThisOpen = true;
      await m.createAll();
      await createPerformanceIndexes(this);
      await createClientFilterIndexes(this);
      await createListSortIndexes(this);
      await createActiveRecordIndexes(this);
    },
    // v1 → v2: add `nav_state.keyboard_shortcuts_json` (device-local keyboard
    // shortcut overrides). A single nullable column — no data backfill needed
    // (null = "all defaults"). Manual `addColumn` (no versioned-schema
    // generation required for a plain column add).
    //
    // v2 → v3: add `nav_state.sidebar_badge_modes_json` (device-local sidebar
    // counter choices). Same shape — nullable, null = "every row on total".
    //
    // v3 → v4: add `nav_state.confirm_actions` (device-local "Confirm actions"
    // preference). Non-nullable with a `true` default, so SQLite's
    // `ADD COLUMN ... DEFAULT 1` backfills installed databases — existing users
    // get the guard switched on, matching a fresh install.
    //
    // v4 → v5: add `nav_state.contacts_sync_json` (device-local contacts-sync
    // preference) and the `device_contact_links` table (the address-book link
    // index). Both are nullable / brand new, so there's nothing to backfill —
    // an upgraded install simply has the feature switched off.
    //
    // v5 → v6: add `nav_state.status_tabs` (device-local "show the status tab
    // strip above lists" preference, invoiceninja/app#98). Same shape as
    // `confirm_actions`: non-nullable with a `true` default, so SQLite's
    // `ADD COLUMN ... DEFAULT 1` backfills installed databases and existing
    // users get the strip switched on, matching a fresh install.
    //
    // v6 → v7: add `nav_state.phone_actions_json` (device-local tap-to-call
    // preference, invoiceninja/app#109). Nullable with no backfill, and
    // deliberately NOT the `confirm_actions` bool shape: null has to mean
    // "ask this device", because the tap-to-call default follows
    // `Env.isTouchPrimary` (on for a phone, off for a desktop with no `tel:`
    // handler) and a SQL default can only pick one. See
    // `PhoneActionsSettings.deviceDefaults` and `docs/tap-to-call.md`.
    //
    // v7 → v8: add `nav_state.sidebar_menu_json` (device-local main-menu layout
    // + order + per-row visibility, invoiceninja/app#125). Nullable with no
    // backfill: null means "the app's own order, list layout, everything
    // shown", which is exactly what every installed database renders today, so
    // an upgraded install is byte-identical to a fresh one until the user opens
    // the card. Not the `status_tabs` bool shape — the interesting half is an
    // *ordered list* whose default is computed from the entity registry at
    // runtime, so there is no literal a SQL default could hold.
    //
    // v8 → v9: add `nav_state.tasks_view` (device-local Tasks layout — the
    // `TasksViewMode.name` last picked from the Tasks AppBar toggle,
    // invoiceninja/app#133). Nullable with no backfill: null means "never
    // chosen", which resolves to the list — exactly what every installed
    // database renders today, so an upgraded install is identical to a fresh
    // one until the user picks a view. Not the `status_tabs` bool shape (five
    // modes, and the default is an enum value rather than a SQL literal).
    //
    // v9 → v10: add `nav_state.hide_unverified_users` (device-local "keep
    // people who have never confirmed their email address out of Assigned
    // User fields", invoiceninja/app#150). The `confirm_actions` /
    // `status_tabs` bool shape, but with a **false** default: SQLite's
    // `ADD COLUMN ... DEFAULT 0` backfills installed databases to off, which
    // is what a fresh install gets too, so an upgraded app behaves exactly as
    // it did before. Defaulting it on would silently drop colleagues out of
    // everyone's pickers — see the column's own doc.
    //
    // v10 → v11: add `nav_state.hide_empty_panels` (device-local "leave
    // dashboard panels with nothing to show off the dashboard",
    // invoiceninja/app#161). Nullable with no backfill: null means
    // "automatic" — on for a phone, off everywhere else — which a SQL default
    // could not express (the `phone_actions_json` reasoning), so an upgraded
    // install lands on exactly the answer a fresh one gets on the same device.
    //
    // v11 → v12: the `device_prefs` key/value table, and the seventeen
    // preference columns above copied into it (`carryNavStatePrefs`). The last
    // preference migration: every step since v1 added a `nav_state`
    // preference column, and a new preference is now a `DevicePrefKeys` entry
    // with no schema change at all. The old columns stay (rollback-safe) and
    // frozen — `test/lint/nav_state_columns_frozen_test.dart`.
    //
    // v12 → v13: no table or column — the bump exists so installed databases
    // run the index pass at the end of the steps below and gain
    // `createListSortIndexes` (the five billing documents' default list order,
    // `LOWER(number)`, which no index served: page 1 of an invoice list sorted
    // every row in the table to return fifty — docs/performance-tracking.md).
    //
    // v13 → v14: the `document_records` table — the company-wide Documents
    // list (`GET /api/v1/documents`). Brand new and a cache, so there is
    // nothing to backfill: the list's first page fills it. Not the old
    // `documents` scaffold table, which stays untouched (see the table doc).
    //
    // v14 → v15: add `device_contact_links.raw_contact_id` — the address-book
    // entry contacts sync inserted for each card, so a delete can tell our
    // card from the user's own contact once Android has merged the two.
    // Nullable with no backfill: null means "not checked yet", and the
    // reconcile settles it the first time it acts on the row
    // (`ownsDeviceContact`, docs/contacts-sync.md).
    //
    // v15 → v16: add `clients.contact_search` and `vendors.contact_search` —
    // every contact's searchable fields, already folded, so the list search
    // matches a contact with an `instr` instead of parsing every payload
    // (docs/local-search-matching.md). Nullable with no backfill here:
    // folding is Dart work over every payload, too slow to hold the open for,
    // so `fillContactSearch` fills the old rows after a company activates and
    // the search reads a NULL row's payload until then.
    //
    // v17 → v18: add `invoices.last_sent_date` and `quotes.last_sent_date` —
    // the server's sent stamp, which `toApiJson` leaves off and so a local
    // save used to drop, for the Last Sent Date list column to show and sort
    // by. Backfilled here from the payload: one SQL `json_extract` pass, no
    // Dart work, and the `= ''` guard makes a re-run a no-op.
    //
    // v18 → v19: no table or column, like v13 — the bump exists so installed
    // databases run the index pass at the end of the steps below and gain the
    // parent-record indexes (`kIndexedForeignKeys`: a record screen's
    // embedded tabs read every row of the company to find a client's
    // invoices) and the other lists' default-order indexes
    // (`kDefaultSortIndexes`).
    //
    // v20 → v21: no table or column, like v13 and v19 — the index pass below
    // adds `createActiveRecordIndexes`, the covering index every sidebar badge
    // and status-tab count reads instead of every row's payload.
    //
    // v21 → v22: the `edit_drafts` table — an editor's unsaved changes, kept
    // so a crash or a force-quit does not lose them
    // (docs/unsaved-edit-drafts.md). Brand new, so nothing to backfill. v1
    // declared `drafts` for this, and nothing ever wrote a row to it; it
    // stays declared, unused, because a schema version only ever adds
    // (`schema_additive_test`).
    //
    // v23 → v24: no table or column, like v13, v19 and v21. The client and
    // vendor lists now order by name case-insensitively, as the server pages
    // them (a nameless client by its contact), so their default-sort index
    // changed expression, and with it its name (`kDefaultSortIndexNames`):
    // `IF NOT EXISTS` would leave the installed one on bare `name`, which the
    // planner can't use, and page 1 sorted every client again. The step drops
    // the old index; the index pass below creates the new one.
    //
    // v24 → v25: no table or column either. The billing documents' Number sort
    // became natural (`documentNumberSortKey`: a blank number highest, then
    // the shorter number, then the text), so every index that ends in their
    // sort key changed expression and name (`numberSortIndexName`,
    // `parentRecordIndexName`, `activeRecordIndexName`). The step drops the
    // `LOWER(number)` ones, which no list can walk any more; the index pass
    // below creates the new ones. The payments list's default sort gained the
    // order the payments of one day were entered in (`PaymentDao`'s
    // `_enteredOrder`), so its sort and parent-record indexes were rebuilt
    // the same way (`kPaymentSortKey`).
    //
    // v26 → v27: the `activity_records` table — automatic timesheets' record
    // of what the user worked in, on this device only — and
    // `activity_reviews`, which company reviewed which of its days
    // (docs/automatic-timesheets.md). Brand new and a cache, so nothing to
    // backfill: it fills only once the user turns recording on.
    //
    // v27 → v28: no table or column. The Number sort ignores what comes before
    // the first digit (`documentNumberSortKey`), as the server does, so the
    // same three families of billing-document indexes changed expression and
    // name again. The step drops the v25 ones.
    onUpgrade: (m, from, to) async {
      // One transaction, and every step safe to run twice. drift calls
      // `onUpgrade` outside any transaction and bumps `user_version` only after
      // it returns, so an upgrade interrupted halfway (the app killed, the tab
      // closed) used to leave the early columns added under the OLD version —
      // and the next launch re-ran `ADD COLUMN` into "duplicate column name",
      // which the opener answered by wiping the database, outbox included. The
      // transaction rolls a failed step's siblings back with it;
      // [_addColumnIfMissing] turns a re-run after commit-then-kill (the
      // version bump is a separate write) into a no-op instead of an error.
      //
      // Failures are rethrown as [DatabaseMigrationException] so the opener
      // can tell "this upgrade failed" apart from an unrelated error that
      // merely surfaced during the open — see `classifyDbOpenFailure`.
      try {
        await transaction(() async {
          if (from < 2) {
            await _addColumnIfMissing(
              m,
              navState,
              navState.keyboardShortcutsJson,
            );
          }
          if (from < 3) {
            await _addColumnIfMissing(
              m,
              navState,
              navState.sidebarBadgeModesJson,
            );
          }
          if (from < 4) {
            await _addColumnIfMissing(m, navState, navState.confirmActions);
          }
          if (from < 5) {
            await _addColumnIfMissing(m, navState, navState.contactsSyncJson);
            await m.createTable(deviceContactLinks);
          }
          if (from < 6) {
            await _addColumnIfMissing(m, navState, navState.statusTabs);
          }
          if (from < 7) {
            await _addColumnIfMissing(m, navState, navState.phoneActionsJson);
          }
          if (from < 8) {
            await _addColumnIfMissing(m, navState, navState.sidebarMenuJson);
          }
          if (from < 9) {
            await _addColumnIfMissing(m, navState, navState.tasksView);
          }
          if (from < 10) {
            await _addColumnIfMissing(
              m,
              navState,
              navState.hideUnverifiedUsers,
            );
          }
          if (from < 11) {
            await _addColumnIfMissing(m, navState, navState.hideEmptyPanels);
          }
          if (from < 12) {
            await m.createTable(devicePrefs);
            await carryNavStatePrefs(this);
          }
          if (from < 14) {
            // Guarded like the missing-table backstop below: a re-run after
            // commit-then-kill must be a no-op, not "table already exists".
            final exists = await customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'document_records'",
            ).get();
            if (exists.isEmpty) await m.createTable(documentRecords);
          }
          if (from < 15) {
            await _addColumnIfMissing(
              m,
              deviceContactLinks,
              deviceContactLinks.rawContactId,
            );
          }
          if (from < 16) {
            await _addColumnIfMissing(m, clients, clients.contactSearch);
            await _addColumnIfMissing(m, vendors, vendors.contactSearch);
          }
          if (from < 17) {
            await _addColumnIfMissing(
              m,
              userSettings,
              userSettings.reactSettingsJson,
            );
          }
          if (from < 18) {
            await _addColumnIfMissing(m, invoices, invoices.lastSentDate);
            await _addColumnIfMissing(m, quotes, quotes.lastSentDate);
            await backfillLastSentDates(this);
          }
          if (from < 20) {
            // DocuNinja's `enable_modules` flag. Added false; the next
            // login / refresh rewrites the row from the envelope.
            await _addColumnIfMissing(m, companies, companies.enableModules);
          }
          if (from < 22) {
            // Guarded like v14's: a re-run after commit-then-kill must be a
            // no-op, not "table already exists".
            final exists = await customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'edit_drafts'",
            ).get();
            if (exists.isEmpty) await m.createTable(editDrafts);
          }
          if (from < 23) {
            // The AI assistant's availability. Added null (hidden); the next
            // login / refresh writes it.
            await _addColumnIfMissing(m, companies, companies.assistantJson);
          }
          if (from < 24) {
            // Replaced by `kDefaultSortIndexNames`' case-insensitive indexes,
            // which the index pass below creates. `IF EXISTS`: safe to re-run.
            for (final t in kDefaultSortIndexNames.keys) {
              await customStatement(
                'DROP INDEX IF EXISTS idx_${t}_company_sort',
              );
            }
          }
          if (from < 25) {
            // Replaced by the natural-number-sort indexes the index pass below
            // creates. `IF EXISTS`: safe to re-run.
            for (final t in kNumberSortedTables) {
              for (final old in [
                'idx_${t}_company_number',
                'idx_${t}_company_active',
                for (final fk in kIndexedForeignKeys) 'idx_${t}_company_$fk',
              ]) {
                await customStatement('DROP INDEX IF EXISTS $old');
              }
            }
            // Replaced by the `kPaymentSortKey` indexes, likewise.
            for (final old in [
              'idx_payments_company_sort',
              for (final fk in kIndexedForeignKeys) 'idx_payments_company_$fk',
            ]) {
              await customStatement('DROP INDEX IF EXISTS $old');
            }
          }
          if (from < 26) {
            // The user guide's offline copy for the help panel
            // (docs/in-app-help.md). Guarded like v14's: a re-run after
            // commit-then-kill must be a no-op, not "table already exists".
            final exists = await customSelect(
              "SELECT 1 FROM sqlite_master WHERE type = 'table' "
              "AND name = 'help_bundles'",
            ).get();
            if (exists.isEmpty) await m.createTable(helpBundles);
          }
          if (from < 27) {
            // drift's `createTable` is `CREATE TABLE IF NOT EXISTS`, so a
            // re-run after commit-then-kill is a no-op without a guard.
            await m.createTable(activityRecords);
            await m.createTable(activityReviews);
          }
          if (from < 28) {
            // Replaced by the prefix-ignoring Number-sort indexes the index
            // pass below creates. `IF EXISTS`: safe to re-run.
            for (final t in kNumberSortedTables) {
              for (final old in [
                'idx_${t}_company_number_natural',
                'idx_${t}_company_active_natural',
                for (final fk in kIndexedForeignKeys)
                  'idx_${t}_company_${fk}_natural',
              ]) {
                await customStatement('DROP INDEX IF EXISTS $old');
              }
            }
          }
          // Create any declared table this database is missing, before the
          // index pass below touches it.
          //
          // `user_version = 1` is not one schema. v1 was squashed repeatedly
          // while the app was pre-beta, so tables were folded into the
          // baseline without a version bump — `tags` arrived in `8c4d8b7e`
          // (2026-06-11) with `schemaVersion` still 1. A database written by
          // a build from *before* that therefore reports v1, takes none of the
          // steps above (they only add `nav_state` columns), and then
          // `createPerformanceIndexes` runs `CREATE INDEX … ON tags` against
          // a table that does not exist.
          //
          // That threw `no such table: main.tags` out of `onUpgrade`, so the
          // open failed and the catch in `openAppDatabase` wiped the whole
          // database — pending offline edits included — on every such
          // upgrade. It is what the 2026-09-22 web demo did to every
          // returning visitor.
          //
          // Explicitly diffing against `sqlite_master` rather than leaning on
          // `createAll()`: only the genuinely missing tables are touched, and
          // it does not depend on whether drift's generated DDL carries
          // `IF NOT EXISTS`. A table that exists but is missing a *column* is
          // a different failure, and `isSchemaIntact()` already catches it.
          final existingTables = (await customSelect(
            "SELECT name FROM sqlite_master WHERE type = 'table'",
          ).get()).map((row) => row.data['name'] as String).toSet();
          for (final table in allTables) {
            if (!existingTables.contains(table.actualTableName)) {
              _log.warning(
                'Upgrade from v$from: creating missing table '
                '${table.actualTableName}',
              );
              await m.createTable(table);
            }
          }
          // Idempotent (CREATE INDEX IF NOT EXISTS) — re-run so any index a
          // future step adds reaches installed DBs. Cheap no-op for the
          // current indexes.
          await createPerformanceIndexes(this);
          await createClientFilterIndexes(this);
          await createListSortIndexes(this);
          await createActiveRecordIndexes(this);
        });
      } catch (e, st) {
        // The steps rolled back. Before declaring the upgrade failed — which
        // the opener answers with a reset — try to reach the declared shape
        // directly: every step so far only adds columns and tables, so the
        // shape is all an upgrade has to produce, and a repair keeps the
        // user's data where a reset destroys it. Cursors are reset either
        // way, so the cache re-downloads anything a skipped step would have
        // transformed.
        try {
          await repairSchema(this, forceCursorReset: true);
          if (await isSchemaIntact(this)) {
            _log.warning(
              'Upgrade v$from → v$to failed; repaired the schema instead',
              e,
              st,
            );
            // The repair restores shape, not data: it created `device_prefs`
            // empty. The carry runs once per store, so it is safe here — and
            // best-effort, since preferences are not worth a reset.
            if (from < 12) {
              try {
                await carryNavStatePrefs(this);
              } catch (carryError, carrySt) {
                _log.warning(
                  'Copying the nav_state preferences after the repair failed',
                  carryError,
                  carrySt,
                );
              }
            }
            // Likewise the v18 column, added empty. A cache column, so a
            // failure only leaves it blank until the cursor-reset re-download.
            if (from < 18) {
              try {
                await backfillLastSentDates(this);
              } catch (fillError, fillSt) {
                _log.warning(
                  'Backfilling last_sent_date after the repair failed',
                  fillError,
                  fillSt,
                );
              }
            }
            return;
          }
        } catch (repairError, repairSt) {
          _log.severe(
            'Repairing after a failed upgrade failed too',
            repairError,
            repairSt,
          );
        }
        Error.throwWithStackTrace(
          DatabaseMigrationException(from: from, to: to, cause: e),
          st,
        );
      }
    },
  );

  /// `ALTER TABLE … ADD COLUMN` unless the column is already there. Every
  /// upgrade step must be idempotent — see the note at the top of `onUpgrade`.
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, dynamic> table,
    GeneratedColumn<Object> column,
  ) async {
    final existing = await customSelect(
      'PRAGMA table_info(${table.actualTableName})',
    ).get();
    if (existing.any((row) => row.data['name'] == column.name)) return;
    await m.addColumn(table, column);
  }

  int _dataGeneration = 0;

  /// Bumped by [wipe] and [wipeForCompany], before and after the delete.
  /// Anything in memory that vouches for rows being in this store (the search
  /// memo, `SearchFetchMemo`) compares it and forgets itself on a change.
  int get dataGeneration => _dataGeneration;

  /// Wipe every table — except the device's own preferences. Called only by
  /// `LocalDataDisposer.wipeAll`.
  ///
  /// Loops over [allTables] — Drift's generated list of every `@DriftTable`
  /// declared on the database — so a new entity added to the
  /// `@DriftDatabase(tables: …)` list is cleared automatically without
  /// touching this method. `device_prefs` keeps [DevicePrefKeys.keptOnWipe]
  /// (the theme, the language, …) and loses the rest: what describes the
  /// signed-in account goes with the account.
  Future<void> wipe() async {
    _dataGeneration++;
    await transaction(() async {
      for (final table in allTables) {
        if (table == devicePrefs) continue;
        await delete(table).go();
      }
      await (delete(
        devicePrefs,
      )..where((p) => p.key.isNotIn(DevicePrefKeys.keptOnWipe))).go();
    });
    _dataGeneration++;
  }

  /// Wipe rows for a single company across every `company_id`-scoped table.
  /// Used by Danger Zone → Purge / Delete so a destructive op on company A
  /// doesn't silently nuke pending edits on company B.
  ///
  /// Discovery is automatic: any `@DriftTable` whose `$columns` includes a
  /// column named `company_id` gets a `DELETE … WHERE company_id = ?` —
  /// adding a new company-scoped entity needs no edits here. The `companies`
  /// table itself is intentionally NOT scoped this way (the row belongs to
  /// the account record, not "to itself"), so it's never touched here. Use
  /// `companiesDao` if you need to remove the row.
  Future<void> wipeForCompany(String companyId) async {
    _dataGeneration++;
    await transaction(() async {
      for (final table in allTables) {
        final hasCompanyId = table.$columns.any((c) => c.name == 'company_id');
        if (!hasCompanyId) continue;
        // `table.actualTableName` is the Drift-generated identifier from a
        // `@DriftTable` annotation — never user input — so the inline
        // interpolation here is safe. `companyId` is bound through the `?`
        // placeholder, so SQL injection there is impossible regardless.
        await customStatement(
          'DELETE FROM ${table.actualTableName} WHERE company_id = ?',
          [companyId],
        );
      }
    });
    _dataGeneration++;
  }
}

/// Open the app database, recovering only from failures a fresh store fixes.
///
/// Platform specifics live behind [openDatabaseExecutor] /
/// [destroyDatabaseStore] in `database_opener.dart`: an encrypted SQLCipher
/// file (keyed from the OS keychain) on native, an unencrypted IndexedDB /
/// OPFS store via drift WASM on web. This orchestrator — the `SELECT 1`
/// probe, the [isSchemaIntact] check, and the failure handling — is
/// platform-agnostic and identical on every target.
///
/// The store is the only home of the user's unsynced work (the outbox,
/// `id_remap`, dirty and `tmp_` rows), so a failure is first classified
/// ([classifyDbOpenFailure]) and the store is destroyed only when that can
/// actually help:
///   1. The file is corrupt / not a database, or one of our `onUpgrade`
///      steps failed and could not be repaired → quarantine the store, open
///      fresh, and carry its durable and anchor tables (the outbox,
///      `id_remap`, saved views, device prefs, the session's company rows)
///      into the new one — `recovery` says how that went. Only the cache is
///      lost; it downloads again.
///   2. The open succeeds but a table is missing a column the code expects
///      (a prior migration didn't fully apply) → [repairSchema] first: missing
///      tables are created, nullable / defaulted columns added in place, and
///      a broken cache table rebuilt. Only when that can't reach the declared
///      shape — a durable table missing a column it can't add — does it fall
///      through to the reset. Without this backstop a missing column surfaces
///      as a fatal `SqliteException` deep inside login.
///   3. Anything else — a lock another tab or process holds (on web that is
///      just the app being open twice), a full disk, an error nobody has
///      classified — leaves the store untouched. Native retries once after
///      [transientRetryDelay]; then [DatabaseUnavailableException] is thrown
///      and `main` renders a retry screen. This path used to reset too, which
///      threw the outbox away over a condition a reload cures.
///
/// Recovery that does not work throws [DatabaseResetFailedException] rather
/// than reporting a reset it did not achieve; `main` renders an actionable
/// screen for it.
///
/// `wasReset` and `recovery` reach the user once, through
/// `LocalDataRecoveryNotice` (a toast when everything came across, a dialog
/// when unsynced work may not have), and `main` logs `recovery`. Neither
/// routes to `/login` or forces a re-sync: the cache refills from the server
/// as the user moves around. Anything else that needs to react to a wipe has
/// to be wired up first — don't assume these fields already did it.
///
/// A store found corrupt only *after* it opened — a damaged table page the
/// probe never reads — is marked by the [StoreCorruptionWatch] every opened
/// database carries (`OpenedDatabase.corruption`). The next open reads that
/// mark ([readCorruptMark]) and checks the store with `PRAGMA quick_check`: a
/// store that passes keeps running and the mark is dropped; one that fails
/// takes the same reset as a corrupt open, then the mark is cleared. When
/// [corruptResetWaitsForOutbox] (web by default, where a reset carries
/// nothing across) and the outbox still holds rows, the store is kept, marked,
/// until they have synced.
///
/// [openExecutor] / [destroyStore] / [readQuarantined] override the platform
/// seam and exist only
/// so tests can drive the recovery contract: the real ones need
/// `path_provider` + the OS keychain on native and a browser on web, so the
/// branch that matters most — recovery that *fails* — is otherwise unreachable
/// under `flutter test`. [transientRetries] defaults to one retry on native
/// and none on web, where a timed-out open can still complete later and hold
/// the store's lock in this very page, so an in-process retry would queue
/// behind our own abandoned attempt — reloading the page is the clean retry.
Future<OpenedDatabase> openAppDatabase({
  Future<QueryExecutor> Function()? openExecutor,
  Future<bool> Function()? destroyStore,
  Future<QuarantinedStore?> Function()? readQuarantined,
  Future<bool> Function(QuarantinedStore store)? requeueQuarantined,
  int? transientRetries,
  Duration transientRetryDelay = const Duration(seconds: 2),
  Future<bool> Function()? markCorrupt,
  Future<bool> Function()? readCorruptMark,
  Future<void> Function()? clearCorruptMark,
  bool? corruptResetWaitsForOutbox,
}) async {
  final openStore = openExecutor ?? openDatabaseExecutor;
  final destroy = destroyStore ?? destroyDatabaseStore;
  // Like the salvage seams: a test that injects the store gets no platform
  // mark (the real one needs `path_provider` or a browser) unless it injects
  // the mark seams too.
  final platformStore = openExecutor == null && destroyStore == null;
  final watch = StoreCorruptionWatch(
    mark: markCorrupt ?? (platformStore ? markStoreCorrupt : () async => false),
  );
  final readMark =
      readCorruptMark ??
      (platformStore ? storeMarkedCorrupt : () async => false);
  final clearMark =
      clearCorruptMark ?? (platformStore ? clearStoreCorruptMark : () async {});
  final waitsForOutbox = corruptResetWaitsForOutbox ?? kIsWeb;
  var hadCorruptMark = false;
  // A test that injects the store seams gets no salvage unless it injects a
  // reader too — the real one needs `path_provider` and the keychain.
  final readOld =
      readQuarantined ??
      (openExecutor == null && destroyStore == null
          ? readQuarantinedStore
          : () async => null);
  final requeue =
      requeueQuarantined ??
      (readQuarantined == null && openExecutor == null && destroyStore == null
          ? requeueSalvage
          : (_) async => false);
  // Every successful open takes a pending salvage, not only a reset in this
  // process: the one before may have died between quarantine and import, or
  // the boot screen's Reset asked for it before a relaunch. A salvage put off
  // fails the open ([_salvageInto]) with the store closed, like any open
  // failure that leaves the data alone.
  Future<OpenedDatabase> finish(
    AppDatabase db, {
    required bool wasReset,
  }) async {
    try {
      final recovery = await _salvageInto(db, readOld, requeue);
      watch.arm();
      return (
        db: db,
        wasReset: wasReset,
        recovery: recovery,
        corruption: watch,
        hadCorruptMark: hadCorruptMark,
      );
    } on DatabaseUnavailableException {
      await _closeQuietly(db);
      rethrow;
    }
  }

  final retries = transientRetries ?? (kIsWeb ? 0 : 1);
  Future<AppDatabase> openFresh() async =>
      AppDatabase((await openStore()).interceptWith(watch));

  // Whether [db] — open, schema intact — is the store to run on. False when
  // an earlier launch marked it corrupt, `quick_check` agrees, and nothing
  // unsynced is in the way: the caller resets it. A check that errors for
  // any other reason (a lock, an I/O error) throws, to be classified like
  // any other open failure — the store untouched.
  Future<bool> keepDespiteMark(AppDatabase db) async {
    final bool marked;
    try {
      marked = await readMark();
    } catch (e, st) {
      _log.warning('Reading the corrupt mark failed; ignoring it', e, st);
      return true;
    }
    if (!marked) return true;
    hadCorruptMark = true;
    if (await _passesQuickCheck(db)) {
      _log.warning(
        'The local database was marked corrupt but passes quick_check; '
        'keeping it and dropping the mark',
      );
      await clearMark();
      return true;
    }
    if (!await corruptStoreMayReset(db, waitsForOutbox: waitsForOutbox)) {
      _log.severe(
        'The local database is corrupt, but its outbox holds changes a reset '
        'here would lose; keeping it, marked, until they have synced',
      );
      return true;
    }
    _log.severe('The local database was marked corrupt; resetting local data');
    return false;
  }

  Future<OpenedDatabase> resetAndReopen() async {
    final destroyed = await destroy();
    final db = await openFresh();
    // Verify, never assume. This used to `return (db: …, wasReset: true)`
    // straight after `destroyDatabaseStore()`, which on web swallowed its own
    // failures — so a browser that refused to delete the store left the app
    // reopening the *same* corrupt database while reporting a clean reset.
    // Every subsequent write failed, across every reload, invisibly.
    //
    // `isSchemaIntact` is the same check that sent us down this path, so a
    // genuinely fresh store passes it by construction; if it still fails, the
    // recovery did not work and saying so is the only honest option.
    if (!destroyed || !await isSchemaIntact(db)) {
      await db.close();
      throw DatabaseResetFailedException(
        destroyed
            ? 'the local database is still not usable after being reset'
            : 'the local database could not be cleared',
      );
    }
    // The store any mark named is gone. Taken only now: a reset that failed
    // above leaves it for the next open to try again.
    try {
      await clearMark();
    } catch (e, st) {
      _log.warning('Clearing the corrupt mark failed', e, st);
    }
    return finish(db, wasReset: true);
  }

  for (var attempt = 0; ; attempt++) {
    AppDatabase? opened;
    try {
      final db = opened = await openFresh();
      // Force a trivial query so a corrupt store (or wrong key — `PRAGMA key`
      // doesn't fail eagerly, the first read does) surfaces here, not later.
      // This also drives the lazy connection open + runs any pending
      // migrations.
      await db.customSelect('SELECT 1').getSingleOrNull();
      // A check or a repair that *errors* — a lock, an I/O error, a full disk
      // — is not drift: it propagates to the catch below and is classified
      // like any other open failure. Only drift the repair cannot fix resets.
      // Awaited, so a salvage put off by [finish] reaches the
      // `on DatabaseUnavailableException` clause below instead of skipping it.
      if (await _schemaIntact(db)) {
        if (await keepDespiteMark(db)) return await finish(db, wasReset: false);
        await _closeQuietly(db);
        break;
      }
      // Drifted — a prior migration didn't fully land on this device. Bring
      // it to the declared shape in place when that costs nothing but cache;
      // reset only when it can't (a durable table missing a column that
      // can't be added).
      try {
        final report = await repairSchema(db);
        if (await _schemaIntact(db)) {
          _log.warning('Local schema had drifted; repaired in place: $report');
          if (await keepDespiteMark(db)) {
            return await finish(db, wasReset: false);
          }
          await _closeQuietly(db);
          break;
        }
      } on SchemaUnrepairableException catch (e, st) {
        _log.severe('The drifted schema cannot be repaired in place', e, st);
      }
      _log.severe('Drift schema drift detected; resetting local data');
      await _closeQuietly(db);
      break;
    } on DatabaseUnavailableException {
      // A salvage put off ([finish]). Retrying here would take its marker
      // again and spend another of its attempts on the same failure.
      rethrow;
    } on KeyringUnavailableException {
      // The OS secret store is unreachable, so we couldn't get the encryption
      // key. Resetting can't help (destroying the DB file then reopening
      // re-throws here on the next key fetch — the Linux snap crash-loop), and
      // it would needlessly wipe the user's data over a transient/permission
      // issue. Propagate so main() can show an actionable error screen.
      rethrow;
    } catch (e, st) {
      // Close first, whatever happens next: `resetAndReopen` renames the
      // database file, and on Windows SQLite's VFS opens without
      // FILE_SHARE_DELETE, so renaming a file the background isolate still
      // holds fails with a sharing violation. On POSIX the rename succeeds
      // but leaks the isolate and file handle for the process lifetime. A
      // retry needs the handle released just the same.
      await _closeQuietly(opened);
      final kind = classifyDbOpenFailure(e);
      if (kind.resetRecovers) {
        _log.severe(
          'Drift open failed (${kind.name}); recovering by resetting local '
          'data',
          e,
          st,
        );
        break;
      }
      if (attempt < retries) {
        _log.warning(
          'Drift open failed (${kind.name}); retrying with the store '
          'untouched',
          e,
          st,
        );
        await Future<void>.delayed(transientRetryDelay);
        continue;
      }
      _log.severe(
        'Drift open failed (${kind.name}); leaving the store untouched',
        e,
        st,
      );
      throw DatabaseUnavailableException(kind, e);
    }
  }
  return resetAndReopen();
}

/// What [openAppDatabase] hands back: the database, whether it had to be
/// reset, and — when it was — what became of the user's local data.
///
/// [corruption] watches the open database for a corrupt page found later and
/// marks the store for the next open; [hadCorruptMark] says this open found
/// such a mark (and checked, and reset or kept, the store), so a boot that
/// meets corruption again does not reload a second time.
typedef OpenedDatabase = ({
  AppDatabase db,
  bool wasReset,
  LocalDataRecovery? recovery,
  StoreCorruptionWatch corruption,
  bool hadCorruptMark,
});

/// Whether a store found corrupt may be reset now. Always when the reset
/// carries the outbox across (native's salvage); when it can't
/// ([waitsForOutbox] — web, which has no salvage yet), only while the outbox
/// holds nothing, so a damaged cache page never costs a change that can still
/// sync. An outbox the corruption has reached can't sync either, so that
/// resets too; any other error reading it is rethrown.
Future<bool> corruptStoreMayReset(
  AppDatabase db, {
  required bool waitsForOutbox,
}) async {
  if (!waitsForOutbox) return true;
  try {
    return !await db.outboxDao.hasAnyRows();
  } catch (e) {
    if (classifyDbOpenFailure(e) == DbOpenFailureKind.corrupt) return true;
    rethrow;
  }
}

/// `PRAGMA quick_check` says the store is sound. A corrupt error from the
/// check itself is a no; any other error is rethrown, for the open to
/// classify.
Future<bool> _passesQuickCheck(AppDatabase db) async {
  try {
    final rows = await db.customSelect('PRAGMA quick_check').get();
    return rows.length == 1 && rows.single.data.values.first == 'ok';
  } catch (e) {
    if (classifyDbOpenFailure(e) == DbOpenFailureKind.corrupt) return false;
    rethrow;
  }
}

/// Carry the durable and anchor rows of the store a reset just quarantined
/// into the fresh [db]. Null when the platform has no salvage (web, for now)
/// or there was nothing quarantined. A salvage failure is reported, and the
/// fresh database is still usable — except one a later open may not hit
/// ([salvageRetries]: a full disk, a lock): that one is marked again
/// ([requeue]) and throws [DatabaseUnavailableException], so the app never
/// starts on a store the user's unsynced work did not reach. Once [requeue]
/// declines (after [kMaxSalvageAttempts]), it is reported like the rest.
Future<LocalDataRecovery?> _salvageInto(
  AppDatabase db,
  Future<QuarantinedStore?> Function() readOld,
  Future<bool> Function(QuarantinedStore store) requeue,
) async {
  Future<void> putOff(QuarantinedStore store, Object error) async {
    if (!salvageRetries(error) || !await requeue(store)) return;
    _log.severe(
      'Salvaging ${store.source} failed; it is marked for the next open',
      dbErrorText(error),
    );
    throw DatabaseUnavailableException(classifyDbOpenFailure(error), error);
  }

  final QuarantinedStore? store;
  try {
    store = await readOld();
  } catch (e, st) {
    _log.severe('Reading the quarantined store failed', dbErrorText(e), st);
    return LocalDataUnrecoverable(reason: dbErrorText(e));
  }
  if (store == null) return null;
  if (!store.readable) {
    await putOff(store, store.error!);
    _log.severe(
      'The quarantined store at ${store.source} is unreadable: '
      '${store.error}',
    );
    return LocalDataUnrecoverable(
      reason: '${store.error}',
      // Kept already, unless the reader left it for [putOff].
      retainedAt: await retainQuarantinedStore(store.source),
    );
  }
  try {
    // Synced to disk: the `.salvage` marker is already gone, so a power cut
    // that took this commit (`synchronous = NORMAL` acknowledges before the
    // disk has it) would lose the imported outbox rows for good.
    final salvaged = store;
    final (:rowsByTable, :incompleteTables) = await db.durably(
      () => importSalvaged(db, salvaged),
    );
    if (incompleteTables.isEmpty) {
      _log.warning('Carried $rowsByTable over from ${store.source}');
      return LocalDataSalvaged(rowsByTable: rowsByTable, source: store.source);
    }
    final kept = await retainQuarantinedStore(store.source);
    _log.severe(
      'Salvage left rows behind in $incompleteTables; the old store is kept '
      'at $kept',
    );
    return LocalDataSalvaged(
      rowsByTable: rowsByTable,
      source: kept,
      incompleteTables: incompleteTables,
    );
  } catch (e, st) {
    // One transaction: whatever failed it left nothing in [db].
    await putOff(store, e);
    _log.severe('Importing the salvaged rows failed', dbErrorText(e), st);
    return LocalDataUnrecoverable(
      reason: 'import failed: ${dbErrorText(e)}',
      retainedAt: await retainQuarantinedStore(store.source),
    );
  }
}

Future<void> _closeQuietly(AppDatabase? db) async {
  if (db == null) return;
  try {
    await db.close();
  } catch (e, st) {
    _log.warning('closing the broken database failed', e, st);
  }
}

/// Checks every declared table's column set against what SQLite reports
/// via `PRAGMA table_info`. Returns false if any expected column or table
/// is missing — i.e. a prior schema migration didn't land on this device.
///
/// Cheaper and more reliable than `SELECT col, col, ... LIMIT 0` probes:
/// SQLite's legacy "double-quoted string fallback" (a misspelled column in
/// `SELECT "foo"` silently resolves to the string literal `'foo'`) means
/// the SELECT-probe variant misses missing columns entirely.
///
/// Exposed (not private) so integration tests can verify the drift-detection
/// path without needing the platform-specific path_provider glue around the
/// real [openAppDatabase].
///
/// Any error reads as "not intact". [openAppDatabase] uses [_schemaIntact]
/// instead, so that a lock or an I/O error during the check is classified like
/// any other open failure rather than taken for drift — which resets.
Future<bool> isSchemaIntact(AppDatabase db) async {
  try {
    return await _schemaIntact(db);
  } catch (e, st) {
    _log.severe('Drift schema validation failed', e, st);
    return false;
  }
}

/// [isSchemaIntact], letting a failed query throw.
Future<bool> _schemaIntact(AppDatabase db) async {
  for (final table in db.allTables) {
    final rows = await db
        .customSelect('PRAGMA table_info(${table.actualTableName})')
        .get();
    if (rows.isEmpty) {
      _log.severe('Table missing: ${table.actualTableName}');
      return false;
    }
    final actual = rows.map((r) => r.data['name'] as String).toSet();
    for (final expected in table.columnsByName.keys) {
      if (!actual.contains(expected)) {
        _log.severe('Column missing: ${table.actualTableName}.$expected');
        return false;
      }
    }
  }
  return true;
}

/// Create the company-scoped list/sort/count indexes. Auto-discovers the
/// per-entity tables (any Drift table carrying a `company_id` column) so a
/// newly-added entity is covered without editing this list.
///
/// `(company_id, updated_at)` serves the company filter + the default
/// `updated_at` ordering + the keyset pagination cursor; `(company_id,
/// is_deleted)` serves the active/deleted state filter and the badge
/// `COUNT(*)`. Not part of `createAll()` (drift doesn't model these indexes),
/// so the migration strategy calls it explicitly; `IF NOT EXISTS` keeps it
/// safe to call on `onCreate` and on every subsequent boot.
Future<void> createPerformanceIndexes(AppDatabase db) async {
  for (final table in db.allTables) {
    final columns = table.$columns.map((c) => c.name).toSet();
    if (!columns.contains('company_id')) continue;
    final t = table.actualTableName;
    if (columns.contains('updated_at')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_${t}_company_updated '
        'ON $t (company_id, updated_at)',
      );
    }
    if (columns.contains('is_deleted')) {
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS idx_${t}_company_deleted '
        'ON $t (company_id, is_deleted)',
      );
    }
    final sortKey = defaultSortKeyOf(t, columns);
    for (final fk in kIndexedForeignKeys) {
      if (!columns.contains(fk)) continue;
      await db.customStatement(
        'CREATE INDEX IF NOT EXISTS ${parentRecordIndexName(t, fk)} '
        'ON $t (company_id, $fk${sortKey == null ? '' : ', $sortKey'})',
      );
    }
  }
}

/// The expression [table]'s list is ordered by when the user has not picked a
/// sort: [kNumberSortKey] for the billing documents, [kDefaultSortIndexes]
/// for the other lists, else `updated_at` (tasks) when the table has one.
///
/// The parent-record indexes end in it. Ordered by its default and filtered to
/// one parent, a list otherwise made SQLite choose between the parent index
/// (then sort what it found) and the sort index (then read the whole company
/// to find the parent's rows), and it chose the sort index: a client with
/// twenty invoices among five thousand read all five thousand. With the sort
/// key trailing, one index serves both.
String? defaultSortKeyOf(String table, Set<String> columns) {
  if (kNumberSortedTables.contains(table)) return kNumberSortKey;
  final listed = kDefaultSortIndexes[table];
  if (listed != null) return listed;
  return columns.contains('updated_at') ? 'updated_at' : null;
}

/// The parent-record columns a list is filtered on: a record screen's
/// embedded tabs (a client's invoices, a project's tasks, a vendor's
/// expenses), the per-client figures, and a list the user narrowed to one
/// parent. Without an index each of those read every row the company has to
/// find the few that belong to the parent. One index per table that carries
/// the column — `company_id`, the column, then the list's default sort —
/// discovered like the two above; see [defaultSortKeyOf] for why the sort key
/// trails.
const kIndexedForeignKeys = <String>[
  'client_id',
  'vendor_id',
  'project_id',
  'invoice_id',
];

/// The name of [table]'s [kIndexedForeignKeys] index on [fk]. A billing
/// document's ends in [kNumberSortKey] and a payment's in [kPaymentSortKey];
/// each was renamed when its key changed (v25, and v28 for the documents), and
/// the upgrade drops the old names.
String parentRecordIndexName(String table, String fk) {
  if (kNumberSortedTables.contains(table)) {
    return 'idx_${table}_company_${fk}_digits';
  }
  if (table == 'payments') return 'idx_payments_company_${fk}_entered';
  return 'idx_${table}_company_$fk';
}

/// Targeted indexes for the high-cardinality Client filter columns
/// (`country_id` / `group_settings_id`) that the generic
/// [createPerformanceIndexes] loop doesn't cover (it only indexes
/// `updated_at` / `is_deleted`). Called from the migration strategy on fresh
/// installs; `IF NOT EXISTS` keeps it idempotent.
Future<void> createClientFilterIndexes(AppDatabase db) async {
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_clients_company_country '
    'ON clients (company_id, country_id)',
  );
  await db.customStatement(
    'CREATE INDEX IF NOT EXISTS idx_clients_company_group '
    'ON clients (company_id, group_settings_id)',
  );
}

/// The tables whose list opens sorted by Number ([kNumberSortKey]) — the five
/// billing documents (`InvoiceDao._sortExpression` and its siblings).
const kNumberSortedTables = <String>[
  'invoices',
  'quotes',
  'credits',
  'purchase_orders',
  'recurring_invoices',
];

/// `documentNumberSortKey` (`entity_query_helpers.dart`) as SQL: the order the
/// billing documents' lists open in. A blank number highest, then the number
/// from its first digit on, the shorter first and then by text, then the whole
/// number, case-insensitively (docs/entity-lists.md § A document number sorts
/// naturally, a blank one highest).
///
/// Every index that ends in it must match what drift emits for that helper
/// expression for expression — the `''` a literal, never a bound `?` — or the
/// planner silently stops using it; `migration_test` checks the plans.
/// Changing it needs new index names and a schema bump that drops the old
/// ones: `IF NOT EXISTS` leaves an installed index as it was.
const kNumberSortKey =
    "printf('%d%010d%s%s', number = '', LENGTH($_numberFromFirstDigit), "
    'LOWER($_numberFromFirstDigit), LOWER(number))';

/// `number` without whatever comes before its first digit: `LTRIM`'s second
/// argument is the set of characters to strip, here every character of the
/// number that is not a digit.
const _numberFromFirstDigit =
    'LTRIM(number, '
    'REPLACE(REPLACE(REPLACE(REPLACE(REPLACE('
    'REPLACE(REPLACE(REPLACE(REPLACE(REPLACE('
    "number, '0', ''), '1', ''), '2', ''), '3', ''), '4', ''), "
    "'5', ''), '6', ''), '7', ''), '8', ''), '9', ''))";

/// The name of [table]'s Number-sort index (v28: the key that ignores a
/// prefix; v25's `…_number_natural` counted it, and v12's
/// `idx_<table>_company_number` was on `LOWER(number)`).
String numberSortIndexName(String table) =>
    'idx_${table}_company_number_digits';

/// An expression index matching the billing documents' default list order.
///
/// Each of their lists opens on `ORDER BY <kNumberSortKey> <dir>, id`, and no
/// index served the number, so SQLite sorted every row of the company —
/// whole rows, payload included — in a temporary B-tree to return the first
/// fifty: 20 ms of SQL for page 1 of 5,000 invoices, on every emission of the
/// list (`invoices.list_first_page`, docs/performance-tracking.md). With the
/// index it walks the first fifty in order and stops: 1 ms. Two columns, not
/// three — SQLite walks the index backwards for a descending sort, so it
/// serves either direction, and the `id` tie-break only orders the rare run
/// of equal numbers.
///
/// The expression must stay what drift emits for `documentNumberSortKey`
/// ([kNumberSortKey]) or the planner silently stops using it; `migration_test`
/// checks the plan of each table's real first-page query.
Future<void> createListSortIndexes(AppDatabase db) async {
  for (final t in kNumberSortedTables) {
    await db.customStatement(
      'CREATE INDEX IF NOT EXISTS ${numberSortIndexName(t)} '
      'ON $t (company_id, $kNumberSortKey)',
    );
  }
  for (final MapEntry(key: t, value: sortKey) in kDefaultSortIndexes.entries) {
    await db.customStatement(
      'CREATE INDEX IF NOT EXISTS ${defaultSortIndexName(t)} '
      'ON $t (company_id, $sortKey)',
    );
  }
}

/// The index every sidebar badge and status-tab count is answered from: one
/// per entity table that has the active-row columns, `(company_id,
/// is_deleted, archived_at)` followed by the columns that table's
/// [kActiveRecordIndexColumns] names.
///
/// Every count is `company_id = ? AND is_deleted = 0 AND archived_at IS NULL`
/// plus its mode's predicate (`BaseEntityDao.badgeBaseFilter`). The index on
/// `(company_id, is_deleted)` found the rows, but `archived_at` and the
/// predicate's columns had to be read from each row, and in these tables they
/// sit after `payload` — an invoice's whole JSON, line items included. So
/// every count read every row's overflow pages, decrypting each: 190 ms for
/// one count over 10,000 invoices in the encrypted store, five of them each
/// time an invoice changed (docs/performance-tracking.md § The store on disk,
/// measured). Covered, a count reads only the index.
///
/// Changing a table's column list needs a new index name (and a drop of the
/// old one): `IF NOT EXISTS` leaves an installed index as it was.
Future<void> createActiveRecordIndexes(AppDatabase db) async {
  for (final table in db.allTables) {
    final columns = table.$columns.map((c) => c.name).toSet();
    if (!columns.containsAll(const [
      'company_id',
      'is_deleted',
      'archived_at',
    ])) {
      continue;
    }
    final t = table.actualTableName;
    final covered = kActiveRecordIndexColumns[t];
    await db.customStatement(
      'CREATE INDEX IF NOT EXISTS ${activeRecordIndexName(t)} '
      'ON $t (company_id, is_deleted, archived_at'
      '${covered == null ? '' : ', $covered'})',
    );
  }
}

/// What each table's [createActiveRecordIndexes] index carries after the
/// active-row prefix: every column a badge mode of that entity reads
/// (`badgeModePredicate`, and the client and vendor counts' subqueries over
/// invoices, expenses and purchase orders), so its count never touches a row.
///
/// The billing documents lead with `status_id` and then their list's sort,
/// [kNumberSortKey]: a status tab that is one status (Draft, Paid) then walks
/// its first fifty in order instead of sorting every row of that status. A
/// mode that reads the payload (a task's `upcoming`, an expense's
/// `assigned_to_me`) can't be covered; it still reads only its own rows.
/// `migration_test` checks every count's plan.
const kActiveRecordIndexColumns = <String, String>{
  'invoices':
      'status_id, $kNumberSortKey, balance, due_date, partial_due_date, '
      'client_id, assigned_user_id',
  'quotes':
      'status_id, $kNumberSortKey, invoice_id, due_date, assigned_user_id',
  'credits': 'status_id, $kNumberSortKey, balance, assigned_user_id',
  'purchase_orders': 'status_id, $kNumberSortKey, vendor_id, assigned_user_id',
  'recurring_invoices': 'status_id, $kNumberSortKey, assigned_user_id',
  'payments': 'status_id, date, amount, applied',
  'expenses': 'is_paid, invoice_id, should_be_invoiced, vendor_id',
  // `id`: the overdue / unpaid-expenses / open-PO counts match it against a
  // subquery. It is a TEXT primary key, so not the rowid an index carries.
  'clients': 'balance, assigned_user_id, id',
  'vendors': 'id',
  'tasks': 'is_running, invoice_id',
  'projects': 'due_date, budgeted_hours, current_hours, assigned_user_id',
  'bank_transactions': 'status_id, date',
  'recurring_expenses': 'status_id, remaining_cycles, last_sent_date',
};

/// The name of [table]'s [createActiveRecordIndexes] index. A billing
/// document's carries [kNumberSortKey], and was renamed each time that changed
/// (v25, v28); the upgrade drops the old name.
String activeRecordIndexName(String table) =>
    kNumberSortedTables.contains(table)
    ? 'idx_${table}_company_active_digits'
    : 'idx_${table}_company_active';

/// The other lists' default order, as each DAO's `_sortExpression` emits it
/// for the list view model's `defaultSortField` — the same reason as the
/// billing documents above: without an index SQLite sorts every row of the
/// company to return the first fifty. Each expression must match the DAO's
/// byte for byte (`LOWER("name")` matches `LOWER(name)`, `"name"` does not
/// match `LOWER(name)`), or the planner silently ignores it; `migration_test`
/// checks the plan of each list's real first-page query.
///
/// Changing a table's expression needs a new index name
/// ([kDefaultSortIndexNames]) and a schema bump that drops the old index:
/// `IF NOT EXISTS` leaves an installed index as it was.
const kDefaultSortIndexes = <String, String>{
  // `ClientDao._sortExpression`'s name sort: case-insensitive, a nameless
  // client by its contact (its display name), the order the server pages in.
  'clients': "LOWER(COALESCE(NULLIF(name, ''), display_name))",
  'vendors': 'LOWER(name)',
  'projects': 'LOWER(name)',
  'products': 'LOWER(product_key)',
  'payments': kPaymentSortKey,
  'expenses': 'date',
  'bank_transactions': 'date',
  'recurring_expenses': 'next_send_date',
  'document_records': 'created_at',
};

/// The default-sort indexes renamed when their expression changed (v24: the
/// client and vendor name sorts became case-insensitive; v25: payments by
/// date, then the order entered); every other table's
/// is `idx_<table>_company_sort`. The upgrade drops the old name.
const kDefaultSortIndexNames = <String, String>{
  'clients': 'idx_clients_company_sort_ci',
  'vendors': 'idx_vendors_company_sort_ci',
  // v25: [kPaymentSortKey].
  'payments': 'idx_payments_company_sort_entered',
};

/// The payments list's default order (`PaymentDao.watchPage`): the date, then
/// the order a day's payments were entered in (`_enteredOrder`: an unsent
/// payment, `created_at` 0, newest, then `created_at`), all in the sort's
/// direction, then `id`. The `created_at = 0` must stay a literal in the DAO,
/// never a bound `?`, or no index matches it; `migration_test` checks the
/// plans.
const kPaymentSortKey = 'date, created_at = 0, created_at';

/// The name of [table]'s [kDefaultSortIndexes] index.
String defaultSortIndexName(String table) =>
    kDefaultSortIndexNames[table] ?? 'idx_${table}_company_sort';

/// Shared denormalized columns every entity table carries: id, company id,
/// tmp id, timestamps, dirty/deleted flags, and the four optional
/// `custom_value` columns Invoice Ninja exposes per entity. Entity tables
/// (Invoice, Quote, Payment, …) declare their per-entity columns alongside
/// these.
///
/// A column-contract reference, not a migration helper — concrete Drift table
/// classes mirror these column names/types.
class StandardEntityColumns {
  const StandardEntityColumns._();

  /// Documents the contract Invoice/Quote/Product/etc. tables follow. Concrete
  /// table classes mirror this list of columns by name and type. The
  /// `customFieldCount` parameter records the per-entity custom-field arity
  /// in the class doc rather than at runtime.
  static const List<String> requiredColumnNames = <String>[
    'id',
    'company_id',
    'temp_id',
    'updated_at',
    'created_at',
    'archived_at',
    'is_dirty',
    'is_deleted',
    'payload',
  ];

  static const List<String> customFieldColumnNames = <String>[
    'custom_value1',
    'custom_value2',
    'custom_value3',
    'custom_value4',
  ];
}
