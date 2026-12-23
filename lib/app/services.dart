import 'dart:async';
import 'dart:convert';

import 'package:decimal/decimal.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:drift/drift.dart' show TableUpdateQuery;
import 'package:http/http.dart' as http;

import 'package:admin/app/drafts_review_request.dart';
import 'package:admin/app/focus_filter_controller.dart';
import 'package:admin/app/portal_links_notice_controller.dart';
import 'package:admin/app/background_launch.dart';
import 'package:admin/app/timesheets_backlog.dart';
import 'package:admin/data/services/activity_recorder_bridge.dart';
import 'package:admin/data/services/local_notifications.dart';
import 'package:admin/data/services/timer_notification_bridge.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance.dart';
import 'package:admin/data/services/cloudflare/cloudflare_clearance_client.dart';
import 'package:admin/data/services/http_client_factory.dart';
import 'package:logging/logging.dart';

import 'package:admin/app/lock_after_inactivity_controller.dart';
import 'package:admin/app/accent_color_controller.dart';
import 'package:admin/app/after_saving_controller.dart';
import 'package:admin/app/print_after_saving_controller.dart';
import 'package:admin/app/app_locale_resolver.dart';
import 'package:admin/app/appearance_sync_controller.dart';
import 'package:admin/app/company_label_overrides.dart';
import 'package:admin/app/downloads_folder_controller.dart';
import 'package:admin/app/after_emailing_controller.dart';
import 'package:admin/app/after_emailing_output.dart';
import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/app/script_fonts.dart';
import 'package:admin/app/back_online_signal.dart';
import 'package:admin/app/confirm_actions_controller.dart';
import 'package:admin/app/mobile_app_promo_controller.dart';
import 'package:admin/app/review_prompt_controller.dart';
import 'package:admin/app/terminal_controller.dart';
import 'package:admin/app/terminal_decline_notices.dart';
import 'package:admin/app/welcome_controller.dart';
import 'package:admin/app/whats_new_controller.dart';
import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/app/assistant_switch.dart';
import 'package:admin/app/assistant_work.dart';
import 'package:admin/app/version.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_recurring.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart'
    show assistantIsOn;
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/payment_types.dart';
import 'package:admin/app/activity_recorder.dart';
import 'package:admin/app/comments_inbox_controller.dart';
import 'package:admin/app/review_inbox_controller.dart';
import 'package:admin/app/review_inbox_source.dart';
import 'package:admin/app/sign_out_notice.dart';
import 'package:admin/app/default_items_tab_controller.dart';
import 'package:admin/app/hide_peppol_status_controller.dart';
import 'package:admin/app/hours_format_controller.dart';
import 'package:admin/app/contacts_sync_controller.dart';
import 'package:admin/app/debug_capture_store.dart';
import 'package:admin/app/deep_link_router.dart';
import 'package:admin/app/diagnostics_log.dart';
import 'package:admin/app/entity_modules.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/services/guide_shot_connectivity.dart';
import 'package:admin/app/guide_shot_flags.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/data/services/help/help_guide_client.dart';
import 'package:admin/data/repositories/help_bundle_store.dart';
import 'package:admin/data/repositories/help_repository.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/app/install_channel.dart';
import 'package:admin/app/line_item_hidden_columns_controller.dart';
import 'package:admin/app/list_column_widths_controller.dart';
import 'package:admin/app/list_density_controller.dart';
import 'package:admin/app/locale_controller.dart';
import 'package:admin/app/pending_call_controller.dart';
import 'package:admin/app/phone_actions_controller.dart';
import 'package:admin/app/recently_viewed_controller.dart';
import 'package:admin/app/full_download_scheduler.dart';
import 'package:admin/app/resync_controller.dart';
import 'package:admin/app/home_widgets/pending_timer_stops.dart';
import 'package:admin/app/home_widgets/home_widget_commands.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/repositories/docuninja/docuninja_session.dart';
import 'package:admin/data/services/docuninja/docuninja_api.dart';
import 'package:admin/data/services/docuninja/docuninja_client.dart';
import 'package:admin/data/services/docuninja/docuninja_realtime.dart';
import 'package:admin/data/services/docuninja/docuninja_login_api.dart';
import 'package:admin/domain/home_widgets/timer_surface.dart'
    show StillOnItAfter, keepGoingKey, parseKeepGoing, recordKeepGoing;
import 'package:admin/domain/home_widgets/watch_state.dart'
    show
        parseWatchOffers,
        parseWatchResults,
        recordWatchOffers,
        recordWatchResults;
import 'package:admin/domain/home_widgets/widget_command.dart'
    show WidgetCommandKind;
import 'package:admin/domain/tasks/draft_approval_queue.dart';
import 'package:admin/domain/tasks/handled_time.dart';
import 'package:admin/domain/tasks/logged_here.dart';
import 'package:admin/domain/tasks/auto_timesheets_privacy.dart';
import 'package:admin/app/auto_timesheets_controls.dart';
import 'package:admin/domain/tasks/pinned_timers.dart';
import 'package:admin/domain/tasks/task_schedule.dart'
    show TaskClaimFrom, sortTimeLog;
import 'package:admin/app/home_widgets/home_widget_publisher.dart';
import 'package:admin/app/system_search/system_search_indexer.dart';
import 'package:admin/app/entity_links.dart' show buildEntityDeepLink;
import 'package:admin/app/home_widgets/home_widget_reader.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/data/models/domain/task.dart' show TaskDerived;
import 'package:admin/app/screenshot_window_controller.dart';
import 'package:admin/app/router.dart';
import 'package:admin/app/search_focus_registry.dart';
import 'package:admin/app/budgets/project_budget_loader.dart';
import 'package:admin/app/services_entity_wiring.dart';
import 'package:admin/app/shared_file_intake.dart';
import 'package:admin/app/shortcut_hint_controller.dart';
import 'package:admin/app/shortcuts/keyboard_shortcuts_controller.dart';
import 'package:admin/app/shell_mounted_notifier.dart';
import 'package:admin/app/sidebar_badge_mode_controller.dart';
import 'package:admin/app/sidebar_controller.dart';
import 'package:admin/app/sidebar_menu_controller.dart';
import 'package:admin/app/hide_empty_panels_controller.dart';
import 'package:admin/app/hide_unverified_users_controller.dart';
import 'package:admin/app/show_seconds_controller.dart';
import 'package:admin/app/always_show_scrollbars_controller.dart';
import 'package:admin/app/private_notes_tone_controller.dart';
import 'package:admin/app/document_thumbnails_controller.dart';
import 'package:admin/app/spell_check_controller.dart';
import 'package:admin/app/status_tabs_controller.dart';
import 'package:admin/app/tasks_view_controller.dart';
import 'package:admin/app/text_scale_controller.dart';
import 'package:admin/app/theme_controller.dart';
import 'package:admin/app/web_app_banner_controller.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/domain/custom_field_types.dart';
import 'package:admin/data/models/domain/enabled_modules.dart';
import 'package:admin/data/models/domain/group_setting.dart';
import 'package:admin/data/models/value/company_format_settings.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/models/value/payment_type.dart';
import 'package:admin/data/prefs/device_pref.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth_repository.dart';
import 'package:admin/data/repositories/local_data_disposer.dart';
import 'package:admin/data/repositories/bank_account_repository.dart';
import 'package:admin/data/repositories/bank_transaction_repository.dart';
import 'package:admin/data/repositories/base_entity_repository.dart';
import 'package:admin/data/repositories/calendar_connection_repository.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/repositories/company_gateway_repository.dart';
import 'package:admin/data/repositories/company_repository.dart';
import 'package:admin/data/repositories/company_sync_dispatcher.dart';
import 'package:admin/data/repositories/credit_repository.dart';
import 'package:admin/data/repositories/dashboard_repository.dart';
import 'package:admin/data/repositories/list_totals_repository.dart';
import 'package:admin/data/repositories/edit_draft_repository.dart';
import 'package:admin/data/repositories/number_availability_repository.dart';
import 'package:admin/data/repositories/design_repository.dart';
import 'package:admin/data/repositories/document_repository.dart';
import 'package:admin/data/repositories/embedded_documents_owner.dart';
import 'package:admin/data/repositories/expense_category_repository.dart';
import 'package:admin/data/repositories/expense_repository.dart';
import 'package:admin/data/repositories/group_setting_repository.dart';
import 'package:admin/data/repositories/invoice_repository.dart';
import 'package:admin/data/repositories/payment_link_repository.dart';
import 'package:admin/data/repositories/payment_repository.dart';
import 'package:admin/data/repositories/payment_term_repository.dart';
import 'package:admin/data/repositories/product_repository.dart';
import 'package:admin/data/repositories/project_repository.dart';
import 'package:admin/data/repositories/purchase_order_repository.dart';
import 'package:admin/data/repositories/quickbooks_repository.dart';
import 'package:admin/data/repositories/terminal_repository.dart';
import 'package:admin/data/services/terminal_platform.dart';
import 'package:admin/data/repositories/quote_repository.dart';
import 'package:admin/data/repositories/recurring_expense_repository.dart';
import 'package:admin/data/repositories/recurring_invoice_repository.dart';
import 'package:admin/data/repositories/report_cache_store.dart';
import 'package:admin/data/repositories/reports_repository.dart';
import 'package:admin/data/repositories/saved_views_repository.dart';
import 'package:admin/data/repositories/schedule_repository.dart';
import 'package:admin/data/repositories/settings_repository.dart';
import 'package:admin/data/repositories/statics_repository.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/repositories/system_log_repository.dart';
import 'package:admin/data/repositories/tag_repository.dart';
import 'package:admin/data/repositories/task_repository.dart';
import 'package:admin/data/repositories/task_status_repository.dart';
import 'package:admin/data/repositories/tax_rate_repository.dart';
import 'package:admin/data/repositories/token_repository.dart';
import 'package:admin/data/repositories/transaction_rule_repository.dart';
import 'package:admin/data/repositories/passkey_repository.dart';
import 'package:admin/data/repositories/two_factor_repository.dart';
import 'package:admin/data/repositories/user_repository.dart';
import 'package:admin/data/repositories/user_settings_repository.dart';
import 'package:admin/data/repositories/user_settings_sync_dispatcher.dart';
import 'package:admin/data/repositories/user_sync_dispatcher.dart';
import 'package:admin/data/repositories/vendor_repository.dart';
import 'package:admin/data/repositories/webhook_repository.dart';
import 'package:admin/data/services/activities_api.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/assistant_device_records.dart';
import 'package:admin/domain/tasks/recording_platform.dart';
import 'package:admin/domain/tasks/timesheet_drafts.dart';
import 'package:admin/ui/core/utils/phone_actions.dart' show contactClock;
import 'package:admin/ui/features/tasks/widgets/task_actions.dart'
    show TaskActions;
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/ui/features/assistant/tools/assistant_device_handlers.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/auth_service.dart';
import 'package:admin/data/services/biometric_service.dart';
import 'package:admin/data/services/companies_api.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/data/services/dashboard_api.dart';
import 'package:admin/data/services/entity_totals_api.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/data/services/system_search_bridge.dart';
import 'package:admin/data/db/system_search_reads.dart';
import 'package:admin/domain/system_search/system_search_item.dart';
import 'package:admin/data/services/device_calendar.dart';
import 'package:admin/data/services/device_contacts_service.dart';
import 'package:admin/data/services/device_contacts_service_factory.dart';
import 'package:admin/data/services/document_versions_api.dart';
import 'package:admin/data/services/documents_api.dart';
import 'package:admin/data/services/emails_api.dart';
import 'package:admin/data/services/password_cache.dart';
import 'package:admin/data/services/project_charts_api.dart';
import 'package:admin/data/services/realtime/realtime_service.dart';
import 'package:admin/data/services/refresh_scheduler.dart';
import 'package:admin/data/services/reports_api.dart';
import 'package:admin/data/services/search_api.dart';
import 'package:admin/data/services/pdf_raster.dart';
import 'package:admin/data/services/barcode_scanner.dart';
import 'package:admin/data/services/receipt_text_recognizer.dart';
import 'package:admin/data/services/shared_intake_files.dart';
import 'package:admin/data/services/smtp_api.dart';
import 'package:admin/data/services/statics_service.dart';
import 'package:admin/data/services/portal_access_api.dart';
import 'package:admin/data/services/support_api.dart';
import 'package:admin/data/services/system_api.dart';
import 'package:admin/data/services/system_logs_api.dart';
import 'package:admin/data/services/run_template_api.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/data/services/tls/certificate_trust_store.dart';
import 'package:admin/data/services/token_storage.dart';
import 'package:admin/data/services/token_storage_factory.dart';
import 'package:admin/data/services/passkey_api.dart';
import 'package:admin/data/services/passkey_readiness.dart';
import 'package:admin/data/services/two_factor_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/data/services/user_settings_api.dart';
import 'package:admin/data/services/users_api.dart';
import 'package:admin/domain/contacts_sync/contacts_sync_service.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/welcome.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/expenses/receipt_parser.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';
import 'package:admin/domain/expenses/receipt_scanner.dart';
import 'package:admin/utils/search_fold.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';
import 'package:admin/domain/signup_attribution.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';
import 'package:admin/domain/upgrade/client_usage.dart';
import 'package:admin/domain/upgrade/purchase_delivery.dart';
import 'package:admin/ui/features/docuninja/widgets/docuninja_embed_surface.dart';
import 'package:admin/ui/core/detail/related_tab_counts.dart';
import 'package:admin/ui/features/billing_shared/pdf/pdf_render_cache.dart';
import 'package:admin/ui/features/billing_shared/seed_billing_create_defaults.dart';
import 'package:admin/ui/core/unsaved_changes/unsaved_changes_guard.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/domain/tasks/timer_panel_rules.dart'
    show parseTimerStarts, recordTimerStart, timerStartKey;
import 'package:admin/ui/features/tasks/timer_panel/timer_panel_controller.dart';
import 'package:admin/ui/features/expenses/view_models/expense_edit_view_model.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/perf_trace.dart';
import 'package:admin/app/kanban_prefs_controller.dart';

final Logger _servicesLog = Logger('Services');

/// Fill `contact_search` on the company's clients and vendors stored before
/// v16 (`fillContactSearchColumn`). Until it has, the list search reads those
/// rows' payloads instead — correct, only slower — so a failure here just
/// waits for the next activation.
Future<void> _fillContactSearch(AppDatabase db, String companyId) async {
  try {
    await db.clientDao.fillContactSearch(companyId: companyId);
    await db.vendorDao.fillContactSearch(companyId: companyId);
  } catch (e, s) {
    _servicesLog.fine(
      'contact search fill failed (non-fatal; retried on next activate)',
      e,
      s,
    );
  }
}

/// Top-level helper so the prefetch can fire from the
/// `auth.onActiveCompanyChanged` wrap inside `Services.build` (where the
/// `Services` instance doesn't exist yet) AND from the instance method
/// [Services.prefetchSidebarEntities]. Both call sites use this same body.
Future<void> _prefetchSidebarOnCompanyChange(
  WiredEntities entities,
  String companyId, {
  bool Function()? isStale,
}) => _runSidebarPrefetch(
  entities.firstPagePrefetchers,
  companyId,
  isStale: isStale,
);

/// Max sidebar prefetchers running at once. The fan-out used to be an
/// unbounded `Future.wait` over every sidebar entity; on a company switch
/// that fired ~14 concurrent list fetches whose JSON decode each spawns a
/// `compute()` isolate. The simultaneous isolate-spawn storm starved the
/// decoders past `ApiClient._decodeTimeout`, surfacing as
/// `prefetch failed ... Response parse timed out` in the diagnostics log.
/// A small bound throttles both the isolate spawns and the HTTP burst.
const _kPrefetchConcurrency = 4;

Future<void> _runSidebarPrefetch(
  Map<EntityType, Future<bool> Function(String companyId)> prefetchers,
  String companyId, {
  bool Function()? isStale,
}) async {
  if (companyId.isEmpty) return;
  final jobs = <Future<void> Function()>[];
  for (final spec in kWiredEntityModules) {
    if (spec.sidebarSection == SidebarSection.none) continue;
    final prefetch = prefetchers[spec.type];
    if (prefetch == null) continue;
    jobs.add(
      () => prefetch(companyId).then<void>(
        (_) => null,
        onError: (Object e, StackTrace st) {
          // Best-effort prefetch: the sidebar falls back to on-demand loading,
          // so a transient network blip (timeout / offline) is harmless and
          // shouldn't pollute the WARNING+ diagnostics log. Unexpected errors
          // (parse failures, 5xx, …) stay at WARNING.
          if (e is NetworkException) {
            _servicesLog.fine(
              'prefetch skipped for ${spec.type.name}: ${e.message}',
            );
          } else if (e is CompanySwitchedException) {
            // Raised BY DESIGN whenever a switch lands mid-sweep. Expected
            // conditions must stay out of the WARNING+ diagnostics log.
            _servicesLog.fine('prefetch abandoned for ${spec.type.name}: $e');
          } else {
            _servicesLog.warning(
              'prefetch failed for ${spec.type.name}',
              e,
              st,
            );
          }
        },
      ),
    );
  }
  var next = 0;
  Future<void> worker() async {
    while (true) {
      // A superseded sweep must stop claiming jobs: with a concurrency of 4
      // and ~14 entities, most of a sweep is still queued when the company
      // changes, and those jobs would run under the NEW company's token while
      // writing rows stamped with the OLD `companyId`. The repo-level guard
      // (`BaseEntityRepository.companyStillActive`) catches whatever is already
      // in flight; this stops the rest from ever being issued.
      if (isStale?.call() ?? false) return;
      final i = next++;
      if (i >= jobs.length) return;
      await jobs[i]();
    }
  }

  await traceAsync(
    'prefetch.sweep',
    () => Future.wait([
      for (var w = 0; w < _kPrefetchConcurrency && w < jobs.length; w++)
        worker(),
    ]),
    args: {'jobs': jobs.length},
  );
}

/// Test seam: drive [_runSidebarPrefetch] with a synthetic prefetcher map so a
/// test can assert the concurrency bound holds. Not used in app code.
@visibleForTesting
Future<void> runSidebarPrefetchForTest(
  Map<EntityType, Future<bool> Function(String companyId)> prefetchers,
  String companyId,
) => _runSidebarPrefetch(prefetchers, companyId);

/// Test seam: the configured prefetch concurrency bound.
@visibleForTesting
int get prefetchConcurrencyForTest => _kPrefetchConcurrency;

/// The bag of singletons the app builds on startup. Provided via
/// `Provider<Services>` so ViewModels can read what they need without
/// hand-wiring every constructor.
///
/// Not a service locator — anything beyond app bootstrap should still take
/// its dependencies via constructor injection (ViewModel ctors do this).
///
/// **Split trigger (fired — kept as the rationale):** at `>= 6` wired entity
/// modules the per-entity `<Entity>sApi` + `<Entity>Repository` +
/// `wire<…>(...)` blocks were hoisted out of `Services.build` into
/// `lib/app/services_entity_wiring.dart`. That first hoist moved them into a
/// single ~1,900-line `wireEntities()`, which at 28 entities had the same
/// problem one level down; they are now one top-level `_wire<Entity>(reg)`
/// function each. If a future bag of construction outgrows its home, split by
/// unit of change (one function or file per entity) rather than relocating the
/// pile.
class Services implements SidebarBadgeContext {
  Services._({
    required this.db,
    required this.auth,
    required this.clients,
    required this.products,
    required this.tasks,
    required this.taskStatuses,
    required this.tags,
    required this.projects,
    required this.vendors,
    required this.expenses,
    required this.recurringExpenses,
    required this.expenseCategories,
    required this.companyGateways,
    required this.paymentTerms,
    required this.taxRates,
    required this.designs,
    required this.groupSettings,
    required this.paymentLinks,
    required this.schedules,
    required this.invoices,
    required this.quotes,
    required this.credits,
    required this.purchaseOrders,
    required this.recurringInvoices,
    required this.bankAccounts,
    required this.bankTransactions,
    required this.transactionRules,
    required this.payments,
    required this.webhooks,
    required this.tokens,
    required this.company,
    required this.companies,
    required this.quickbooks,
    required this.terminal,
    required this.calendarConnection,
    required this.dashboard,
    required this.projectCharts,
    required this.reports,
    required this.statics,
    required this.system,
    required this.systemLogs,
    required this.settings,
    required this.userSettings,
    required this.user,
    required this.savedViews,
    required this.twoFactor,
    required this.passkeys,
    required this.passkeyReadiness,
    required this.docuNinja,
    required this.docuNinjaApi,
    required this.docuNinjaLoginApi,
    required this.gallery,
    required this.support,
    required this.portalAccess,
    required this.smtp,
    required this.templates,
    required this.runTemplate,
    required this.activities,
    required this.documentVersions,
    required this.emails,
    required this.search,
    required this.documentsApi,
    required this.documents,
    required this.sync,
    required this.refreshScheduler,
    required this.realtime,
    this.homeWidgets,
    this.homeWidgetCommands,
    this.focusFilter,
    required this.foregroundGate,
    required this.timerNotifications,
    this.purchases,
    required this.entityRegistry,
    required this.connectivity,
    required this.passwordCache,
    required this.apiClient,
    required this.biometric,
    required this.deviceContacts,
    required this.devicePrefs,
    required this.theme,
    required this.accentColor,
    required this.locale,
    required this.textScale,
    required this.listDensity,
    required this.listColumnWidths,
    required this.lineItemHiddenColumns,
    required this.keyboardShortcuts,
    required this.appLocale,
    required this.companyLabels,
    required this.confirmActions,
    required this.statusTabs,
    required this.hideUnverifiedUsers,
    required this.portalLinksNotice,
    required this.tasksView,
    required this.kanbanPrefs,
    required this.hideEmptyPanels,
    required this.afterSaving,
    required this.printAfterSaving,
    required this.defaultItemsTab,
    required this.hoursFormat,
    required this.hidePeppolStatus,
    required this.phoneActions,
    required this.certificateTrust,
    required this.cloudflare,
    required this.signOutNotice,
    required this.mobileAppPromo,
    required this.whatsNew,
    required this.commentsInbox,
    required this.assistant,
    required this.help,
    required this.assistantSelfHosted,
    required this.assistantWrites,
    required this.welcome,
    required this.reviewPrompt,
    required this.spellCheck,
    required this.webAppBanner,
    required this.showSeconds,
    required this.lockAfterInactivity,
    required this.systemSearchEnabled,
    this.systemSearch,
    required this.alwaysShowScrollbars,
    required this.privateNotesTone,
    required this.documentThumbnails,
    required this.downloadsFolder,
    required this.afterEmailing,
    required this.pendingCall,
    required this.contactsSync,
    required this.sidebar,
    required this.sidebarBadgeModes,
    required this.sidebarMenu,
    required this.resync,
    required this.fullDownload,
    required this.recentlyViewed,
    required this.settingsLevel,
    required this.serverVersion,
    required this.clientTooOld,
    required this.unsavedChangesGuard,
    required this.debugCaptureStore,
    required this.debugPanelRevealed,
    required this.sharedIntakeFiles,
    this.diagnosticsLog,
    required Map<EntityType, SidebarCountWatcher> countWatchers,
    required Map<EntityType, Future<bool> Function(String companyId)>
    firstPagePrefetchers,
    required Map<EntityType, BundleApplier> refreshDeltaAppliers,
  }) : _countWatchers = countWatchers,
       _firstPagePrefetchers = firstPagePrefetchers,
       _refreshDeltaAppliers = refreshDeltaAppliers;

  final AppDatabase db;
  final AuthRepository auth;
  final ClientRepository clients;
  final ProductRepository products;

  /// Time tracking — backs the Tasks list/detail/edit screens, the kanban
  /// board, and the global running-timer pill mounted in `AppShell`.
  final TaskRepository tasks;

  /// User-defined task statuses (the kanban columns). Edited under
  /// Settings → Advanced → Task Statuses.
  final TaskStatusRepository taskStatuses;

  /// User-defined tags (name + color), scoped per entity type (task/project).
  /// Fetched on company-activate via [TagRepository.refreshAll]; managed under
  /// Settings → Tags; attached to tasks/projects via the tag picker.
  final TagRepository tags;

  /// Projects — the umbrella entity that groups a client's tasks. Owns
  /// `task_rate` / `budgeted_hours` and is the parent of every task picked
  /// from the Task edit form.
  final ProjectRepository projects;

  /// Vendors — top-level CRUD entity, document-bearing. Parent of every
  /// expense via `vendor_id`. Owns its own contacts list (carried inside
  /// the payload JSON, mirroring Client).
  final VendorRepository vendors;

  /// Expenses — top-level CRUD entity, document-bearing. Links to vendor,
  /// client, project, category, and (optionally) an invoice generated from
  /// the expense. Money fields are `Decimal`; tax tier rates respect
  /// `enabled_expense_tax_rates` from company settings.
  final ExpenseRepository expenses;

  /// Recurring expenses — superset of Expense with frequency / cycles /
  /// next-send-date / stored `status_id`. Start / Stop ride dedicated
  /// `MutationKind.start` / `.stop` outbox rows that route through
  /// `?start=true` / `?stop=true` query params.
  final RecurringExpenseRepository recurringExpenses;

  /// Expense categories — small bundled reference list (id + name + color)
  /// delivered via the `/refresh?first_load=true` envelope alongside the
  /// company AND paginated through `/api/v1/expense_categories` for offline
  /// edits. Settings-only entity reached via Settings → Advanced.
  final ExpenseCategoryRepository expenseCategories;

  /// Payment provider connections (Stripe, PayPal, Authorize.Net, …). Edited
  /// under Settings → Online Payments → Configure Gateways.
  final CompanyGatewayRepository companyGateways;

  /// User-defined payment terms (Net 7, Net 30, …). Edited under Settings →
  /// Advanced → Payment Terms; surfaced as a dropdown on Online Payments →
  /// Defaults. Bundled in the `/refresh` envelope alongside the company.
  final PaymentTermRepository paymentTerms;

  /// Tax rates — small bundled reference list, populates the default-tax
  /// pickers on Settings → Tax Settings. Loaded via `/refresh?first_load=true`
  /// alongside `payment_terms` / `task_statuses`. No CRUD screen yet — the
  /// entity sits in `kDisabledEntityModules` until that page lands.
  final TaxRateRepository taxRates;

  /// Invoice / quote / credit / purchase-order design templates. Bundled via
  /// `/refresh?first_load=true` (data[N].company.designs) — the Invoice
  /// Design pickers and the upcoming Custom Designs CRUD read from this repo.
  final DesignRepository designs;

  final GroupSettingRepository groupSettings;

  /// Payment Links — small bundled reference list delivered via
  /// `/refresh?first_load=true` alongside the company AND paginated
  /// through `/api/v1/subscriptions` for offline edits. Wire name is
  /// `subscription`; we use `payment_link` everywhere internally to
  /// match the user-facing label. Settings-only entity reached via
  /// Settings → Advanced → Payment Links.
  final PaymentLinkRepository paymentLinks;

  /// Schedules ("task schedulers") — bundled settings entity reached via
  /// Settings → Advanced → Schedules. Server includes
  /// `company.task_schedulers` in the `/refresh?first_load=true` envelope;
  /// `ScheduleRepository.applyBundle` upserts into the local table on
  /// every login/refresh.
  final ScheduleRepository schedules;

  /// Invoices — top-level CRUD entity, document-bearing. Line items live as
  /// nested JSON inside the payload (no separate `line_items` table); the
  /// `LineItem` value type is shared with future Quote / Credit /
  /// PurchaseOrder / RecurringInvoice. Custom actions (markSent / markPaid
  /// / email / scheduleEmail / cloneTo{Invoice|Quote|Credit|Recurring|PO}
  /// / autoBill / cancel) ride dedicated `MutationKind`
  /// values routed through `customActions` in `services_entity_wiring`.
  final InvoiceRepository invoices;

  /// Quotes — mirrors Invoice's shape (line items, invitations, taxes,
  /// design, exchange rate) with a quote-specific status enum (Draft /
  /// Sent / Approved / Converted) and the three conversion actions
  /// (`approve`, `convertToInvoice`, `convertToProject`).
  final QuoteRepository quotes;

  /// Credits — mirrors Invoice's shape (line items, invitations, taxes,
  /// design, exchange rate) with a credit-specific status enum (Draft /
  /// Sent / Partial / Applied) and a `paid_to_date` tracker for partial
  /// applications across invoices.
  final CreditRepository credits;

  /// Purchase Orders — vendor-centric mirror of Quote (line items,
  /// invitations, taxes, design, exchange rate). Status lifecycle is
  /// Draft / Sent / Accepted / Received / Cancelled. Owns the `accept`
  /// and `convert_to_expense` custom actions in addition to the usual
  /// mark_sent / email / schedule_email / clone_to_* / run_template /
  /// addComment / cancelEntity surface.
  final PurchaseOrderRepository purchaseOrders;

  /// Recurring Invoices — invoice-shaped template that the server uses to
  /// spawn invoices on a schedule. Owns the `start` / `stop` lifecycle
  /// actions in addition to the usual mark_sent / email / clone_to_* /
  /// run_template surface. Status lifecycle: Draft / Active / Paused /
  /// Completed (with `pending` computed when next_send_date is future).
  final RecurringInvoiceRepository recurringInvoices;

  /// Bank integrations (Yodlee / Nordigen / manual). Edited under
  /// Settings → Bank Accounts. Owns the `refresh_accounts` custom action
  /// that pings the upstream provider for fresh balances.
  final BankAccountRepository bankAccounts;

  /// Bank transactions — top-level workspace entity at `/transactions`.
  /// Owns the four `match` variants (CREDIT/DEBIT × create/link) and the
  /// two bulk actions (`convert_matched`, `unlink`) that move rows
  /// through Unmatched → Matched → Converted.
  final BankTransactionRepository bankTransactions;

  /// Transaction rules — auto-categorize incoming bank transactions.
  /// Edited under Settings → Bank Accounts → Rules.
  final TransactionRuleRepository transactionRules;

  /// Payments — top-level CRUD entity, document-bearing. Two non-CRUD flows
  /// ride dedicated `MutationKind`s: `refundPayment` (`POST /payments/refund`)
  /// and `applyPayment` (`PUT /payments/{id}` with an `invoices` allocations
  /// array). `?email_receipt=…` query flag threads through the outbox via a
  /// synthetic `_send_email` payload key (see `PaymentsApi.create`).
  final PaymentRepository payments;

  /// API webhooks — settings-only entity. Edited under Settings →
  /// Integrations → API Webhooks. Bundled on `/refresh?first_load=true`.
  final WebhookRepository webhooks;

  /// API tokens — settings-only entity. Edited under Settings →
  /// Integrations → API Tokens. Bundled on `/refresh?first_load=true` via
  /// `tokens_hashed` (server returns masked token strings; the raw bearer
  /// secret only on the create response — [TokenRepository.newSecrets] — and
  /// on demand through [TokenRepository.fetchSecret]).
  final TokenRepository tokens;

  final CompanyRepository company;

  /// HTTP service for `/api/v1/companies` — exposed so screens (today: the
  /// Client Portal Settings tab's subdomain availability probe) can call
  /// endpoints outside the standard outbox flow without re-instantiating
  /// the service.
  final CompaniesApi companies;

  /// QuickBooks integration — Account Management → Integrations →
  /// QuickBooks. State lives on `company.quickbooks`; this repo just owns
  /// the connect / disconnect side-effects (one_time_token + authorize URL,
  /// disconnect endpoint).
  final QuickbooksRepository quickbooks;

  /// In-person card payments (docs/in-person-payments.md): the server's
  /// `terminal/config` per company, this phone's card readers, and the reader
  /// connection kept across collections. Reset at every session end and
  /// company switch.
  final TerminalController terminal;

  /// Calendar connection (Google / Microsoft). Stateless integration repo —
  /// the connection lives on `user.settings` server-side and is read back via
  /// `status()`; events/calendars are live provider reads, never in Drift.
  final CalendarConnectionRepository calendarConnection;

  final DashboardRepository dashboard;

  /// Per-project analytics + burn-up charts. Read-only, live server reads
  /// (never persisted to Drift) — same status as the dashboard charts.
  final ProjectChartsApi projectCharts;

  /// Reports — queued-job endpoints (preview / export / email). Used only
  /// by the Reports screen at `/reports`; not part of the entity sync
  /// graph (no Drift table, no outbox row). Each Run POSTs, then polls
  /// the server's `/api/v1/reports/preview/<hash>` (or
  /// `/api/v1/exports/preview/<hash>`) for the materialized result.
  final ReportsRepository reports;

  final StaticsRepository statics;

  /// Self-hosted server diagnostic endpoints (`/health_check`, `/ping`,
  /// `/last_error`) behind the Health Check button in the About dialog.
  /// No persistence — the dialog fetches on open and discards on close.
  final SystemApi system;

  /// Read-only cache of `/api/v1/system_logs` backing Settings → System
  /// Logs. No outbox / mutation surface — the server is the only writer.
  final SystemLogRepository systemLogs;

  final SettingsRepository settings;
  final UserSettingsRepository userSettings;
  final ActivitiesApi activities;

  /// Billing-document version history (the server's `Backup` rows) plus the
  /// per-version PDF fetch. Network-only and cached in memory, like
  /// [activities] — see `docs/document-version-history.md`.
  final DocumentVersionsApi documentVersions;

  /// Read-only client email-history feed + the bounce-reactivation write.
  /// No Drift / outbox-backed entity — the ViewModel fetches live.
  final EmailsApi emails;
  final SearchApi search;

  /// Shared `/api/v1/documents` surface addressed by document id — the
  /// file bytes, bulk download (server-side zip+email export). Per-entity
  /// uploads live on each entity's own api (the URL is entity-scoped).
  final DocumentsApi documentsApi;

  /// The company-wide Documents list — every uploaded file, whatever record
  /// it hangs off (`docs/documents-list.md`).
  final DocumentRepository documents;

  /// Reads/writes the authenticated user's profile (the row behind
  /// Settings > User Details). Distinct from [userSettings], which only
  /// handles the per-(user, company) table_columns flow against
  /// `/api/v1/company_users/{id}`.
  final UserRepository user;

  /// Local-only named snapshots of list-screen filter+sort+search state.
  /// Surfaced in the sidebar's "Saved" section and the bookmark sheet on
  /// each list screen.
  final SavedViewsRepository savedViews;

  final TwoFactorRepository twoFactor;

  /// The signed-in user's passkeys (Settings → User Details → Two-Factor).
  /// Widgets read it as `context.read<PasskeyRepository?>()` — the test fakes
  /// of `Services` throw on a new member.
  final PasskeyRepository passkeys;

  /// Whether passkeys can work on this device against a given server, proven
  /// at runtime (docs/passkeys.md). Read as `context.read<PasskeyReadiness?>()`
  /// for the same reason.
  final PasskeyReadiness passkeyReadiness;

  /// The DocuNinja handshake for the active company (docs/docuninja.md), held
  /// in memory and reset on sign-out and company change. Widgets read it as
  /// `context.read<DocuNinjaSession?>()`: the test fakes of `Services` throw
  /// on a new member.
  final DocuNinjaSession docuNinja;

  /// DocuNinja's document endpoints, on [docuNinja]'s token.
  final DocuNinjaApi docuNinjaApi;

  /// The Invoice Ninja side of DocuNinja: the handshake and account creation.
  final DocuNinjaLoginApi docuNinjaLoginApi;

  /// The template gallery on invoiceninja.org (docs/template-gallery.md).
  /// Widgets read it as `context.read<GalleryRepository?>()`: the test fakes
  /// of `Services` throw on a new member.
  final GalleryRepository gallery;
  final SupportApi support;

  /// Signed, short-lived "View Portal" logins and whether the server offers
  /// them (docs/viewing-the-portal-as-a-contact.md).
  final PortalAccessApi portalAccess;

  /// One-off probe behind Settings → Email Settings → "Send Test Email"
  /// (calls `/api/v1/smtp/check`). Bypasses the outbox — see
  /// [SmtpApi] for why.
  final SmtpApi smtp;

  /// Live email-template rendering for Settings → Templates & Reminders.
  /// POSTs to `/api/v1/templates` with the user's draft subject + body,
  /// the server runs variable substitution, and the preview panel renders
  /// the returned HTML.
  final TemplatesApi templates;

  /// Run Template: queues the server's `template` bulk job and polls its
  /// PDF. Online-only and outside the outbox — it writes no record; see
  /// [RunTemplateApi] and `docs/running-a-template.md`.
  final RunTemplateApi runTemplate;

  final SyncRepository sync;

  /// Foreground delta-refresh pump (periodic + on-resume). Lifecycle
  /// transitions are routed in by `SyncLifecycleObserver`.
  final RefreshScheduler refreshScheduler;

  /// Hosted real-time updates — a pushed "something changed" becomes a
  /// [refreshScheduler] delta. Inert unless `Services.build` was asked for it.
  final RealtimeService realtime;

  /// Keeps the home-screen widgets' snapshot current — null unless the app
  /// asked for it (`Services.build(homeWidgets:)`) on a platform that has
  /// them. See `docs/home-screen-widgets.md`.
  final HomeWidgetPublisher? homeWidgets;

  /// Applies what the widgets queued (Stop timer) — null with [homeWidgets].
  final HomeWidgetCommands? homeWidgetCommands;

  /// The Focus filter (docs/focus-filter.md) — null where there is none
  /// (anything but iPhone, iPad from iOS 17 and the Mac from macOS 14, or a
  /// build without the widgets' channel).
  final FocusFilterController? focusFilter;

  /// Open from the start, except on a launch for the timer notification's
  /// drain, where it opens when the app is opened (`Services.build
  /// (backgroundLaunch:)`, docs/timer-everywhere.md).
  final ForegroundGate foregroundGate;

  /// Android's timer notification: its permission, its state, its settings
  /// (docs/timer-everywhere.md). Answers null or false elsewhere.
  final TimerNotificationBridge timerNotifications;

  /// Delivers paid App Store / Play purchases to the hosted service from app
  /// start — renewals, Ask to Buy approvals and interrupted purchases
  /// included. Null unless the app asked for it
  /// (`Services.build(storePurchases:)`), which `main()` does only on a
  /// store-billing build: the store SDK throws anywhere else.
  final PurchaseDelivery? purchases;

  /// Per-entity dispatchers + metadata. The sync engine, outbox screen,
  /// permissions checks, router branches, and shell navigation all read
  /// from here so adding a new entity is mechanical.
  final EntityRegistry entityRegistry;

  final ConnectivityWatcher connectivity;
  final PasswordCache passwordCache;
  final ApiClient apiClient;
  final BiometricService biometric;

  /// Reads a single contact from the device address book (iOS); a no-op stub on
  /// web / non-iOS so the client-edit "Add from contacts" button hides itself.
  final DeviceContactsService deviceContacts;

  /// This device's preferences (`device_prefs`), mirrored in memory. Loaded
  /// once at boot by `main`; every preference controller below reads and
  /// writes through it, and follows it when a data wipe forgets the account
  /// preferences.
  final DevicePrefsStore devicePrefs;
  final ThemeController theme;

  /// Per-(company, user) accent color resolver. Emits the current user's
  /// `companyUserSettings.accentColor` for the active company; `null` when
  /// the user hasn't picked an override. Listened to by `MaterialApp.router`
  /// so a swatch change or company switch repaints the theme.
  final AccentColorController accentColor;

  /// Device-local app-language override (Settings → User Details →
  /// Preferences). Drives [appLocale] as the top-priority input.
  final LocaleController locale;

  /// Device-local UI text-scale override (Settings → Device Settings). Merged
  /// into `MaterialApp`'s theme [Listenable] so a change rebuilds the app-wide
  /// `MediaQuery` `textScaler`.
  final TextScaleController textScale;

  /// Device-local list row density, Normal / Compact (Settings → Device
  /// Settings, and the toggle beside a list's Columns button). Published to the
  /// tree by `ListDensityScope` in `main.dart`'s `MaterialApp.builder`, so only
  /// the rows and list chrome rebuild when it flips — never the app.
  final ListDensityController listDensity;

  /// Column widths dragged on the wide entity lists, per entity — provided
  /// to every list by `ListColumnWidthsScope` in `main.dart`.
  final ListColumnWidthsController listColumnWidths;

  /// The custom-field columns the billing-doc editor's desktop line-item
  /// table hides, per company and table kind (docs/line-item-columns.md).
  final LineItemHiddenColumnsController lineItemHiddenColumns;

  /// Device-local keyboard-shortcut overrides (Settings → Keyboard Shortcuts).
  /// Resolves user overrides over the catalog defaults and feeds all three
  /// consumers at once: the shell's live `Shortcuts` map, the hold-modifier
  /// hint bar, and the `?` help dialog. A device preference, like [theme] /
  /// [textScale] — and, like them, it survives a sign-out.
  final KeyboardShortcutsController keyboardShortcuts;

  /// The locale `MaterialApp.locale` actually binds to — resolves the device
  /// override over the active company's `settings.language_id` (React parity).
  final AppLocaleResolver appLocale;

  /// The active company's Custom Labels as the app's strings read them —
  /// carried to `Localization.of` by the `CompanyLabelsScope` in `main.dart`.
  /// A `CompanyLabelOverrides` in the app; typed by what its readers need, so
  /// a test double is a plain `ValueNotifier`.
  final ValueListenable<Map<String, String>> companyLabels;

  /// Device-local "Confirm actions" preference — when on, risky entity actions
  /// (Approve, Mark Sent, Cancel, Archive, Delete, …) prompt "Are you sure?"
  /// first. Read it at tap time via `guardedOnTap` /
  /// `showConfirmActionDialog`, never cached into a built widget.
  final ConfirmActionsController confirmActions;

  /// Device-local "show the status tab strip above lists" preference
  /// (Settings → Device Settings). Read live via a `ValueListenableBuilder` in
  /// `EntityListScreenScaffold` — the list's own `ListenableBuilder` watches
  /// the ViewModel, which never fires when this flips.
  final StatusTabsController statusTabs;

  /// Device-local "keep people who have never confirmed their email address
  /// out of Assigned User fields" preference (Settings → Device Settings →
  /// Users, invoiceninja/app#150). Off by default.
  ///
  /// Read live via a `ValueListenableBuilder` — `AssignedUserPickerField` and
  /// the User Management roster stay mounted behind `/settings/**` while the
  /// switch is flipped, so a build-time read with no listener keeps the stale
  /// answer. The picker also feeds it into its `WatchBuilder` cache key, which
  /// is what re-creates the filtered stream.
  final HideUnverifiedUsersController hideUnverifiedUsers;

  /// Which companies' admins have seen the one-time Portal Links notice
  /// (docs/viewing-the-portal-as-a-contact.md).
  final PortalLinksNoticeController portalLinksNotice;

  /// Device-local Tasks layout (list / daily / weekly / calendar / kanban), as
  /// last picked from the Tasks AppBar toggle. Read live via a
  /// `ValueListenableBuilder` in `TaskListScreen` — picking "List" from a
  /// preference-driven board navigates to the *same* bare `/tasks` URL, which
  /// `GoRouterDelegate.setNewRoutePath` short-circuits, so the repaint cannot
  /// depend on the router noticing. See invoiceninja/app#133.
  final TasksViewController tasksView;

  /// How the kanban board is drawn — card fields, lanes, collapsed columns
  /// (`DevicePrefKeys.kanban`).
  final KanbanPrefsController kanbanPrefs;

  /// Device-local "leave dashboard panels with nothing to show off the
  /// dashboard" preference (Settings → Device Settings → Dashboard, and the
  /// dashboard's Customize → Panels tab, invoiceninja/app#161). Null means
  /// automatic — on for a phone, off elsewhere — so read it through
  /// `effectiveFor(isPhone: Breakpoints.isPhone(context))`, never `value`.
  ///
  /// Read live: the dashboard's `HiddenEmptyPanelsBuilder` listens to it,
  /// because the dashboard stays mounted behind `/settings/**` while the
  /// switch is flipped and its view model never notifies for a device
  /// preference.
  final HideEmptyPanelsController hideEmptyPanels;

  /// "After Saving" — whether Save keeps an edit screen open or goes to the
  /// record (Device Settings → Forms, invoiceninja/app#202). Null means
  /// automatic (the editor except on a phone), so read it through
  /// `staysIn(context)` (`ui/core/edit/after_saving.dart`), never `value`.
  final AfterSavingController afterSaving;

  /// "Print After Saving" — whether a plain Save of a billing document also
  /// prints it (Device Settings → Forms, docs/after-saving.md). Read through
  /// its root provider by `EntityEditScaffold`.
  final PrintAfterSavingController printAfterSaving;

  /// Which items tab a billing document opens on when its lines don't decide
  /// (React #3355) — Device Settings → Forms → Items.
  final DefaultItemsTabController defaultItemsTab;

  /// How the Tasks weekly view shows hours, decimal or `H:MM` (React
  /// ui#3422) — the switch in the weekly grid's Total row.
  final HoursFormatController hoursFormat;

  /// Hide the PEPPOL sent / failed icon on the invoice and credit lists
  /// (React ui#3410) — Device Settings → Appearance → Lists, shown to PEPPOL companies.
  final HidePeppolStatusController hidePeppolStatus;

  /// Related-record counts learned this session, for the tab badges on a
  /// record screen. Cleared when the session ends — see `onSessionReset`.
  final RelatedTabCountsCache relatedTabCounts = RelatedTabCountsCache();

  /// The last few billing-document PDF renders, so a record opened again
  /// shows its PDF at once (docs/pdf-preview-refresh.md). Cleared when the
  /// session ends and when the company changes.
  final PdfRenderCache pdfRenders = PdfRenderCache();

  /// Fires when the device comes back online — see [BackOnlineSignal].
  final BackOnlineSignal backOnline = BackOnlineSignal();

  /// Device-local "Phone numbers" preferences — tap-to-call, the optional
  /// in-app confirm, and the outside-business-hours warning window
  /// (invoiceninja/app#109, `docs/tap-to-call.md`). Every phone surface
  /// listens to it: a detail screen mounted behind the settings route must
  /// restyle its numbers when the switch flips, not on the next unrelated
  /// rebuild.
  final PhoneActionsController phoneActions;

  /// Server certificates trusted beyond what the OS does — each one pinned
  /// to a self-hosted host:port — and the ones just refused
  /// (docs/trusting-a-self-hosted-certificate.md). Read by the connection hook
  /// `main.dart` installs, the login screen, the shell's certificate banner
  /// and Device Settings → Trusted certificates.
  final CertificateTrustStore certificateTrust;

  /// Passed Cloudflare checks and the challenges waiting for one, for a
  /// self-hosted server behind a zone that challenges visitors
  /// (docs/cloudflare-challenge.md). Read by the shell banner and the login
  /// screen, through its own provider.
  final CloudflareClearanceStore cloudflare;

  /// Why the last session ended on its own, for the sign-in screen
  /// (`SignOutNotice`). Read there through its root provider.
  final SignOutNotice signOutNotice;

  /// The "get the mobile app" promo's schedule (docs/mobile-app-promo.md).
  /// Read through its root provider, like [signOutNotice].
  final MobileAppPromoController mobileAppPromo;

  /// The "What's new" dialog's schedule (docs/whats-new-dialog.md), armed
  /// only by `main()`. Read through its root provider, like [signOutNotice].
  final WhatsNewController whatsNew;

  /// Teammates' comments and which of them this user has seen
  /// (docs/comments-and-activity.md). Read through its root provider, like
  /// [signOutNotice].
  final CommentsInboxController commentsInbox;

  /// The AI assistant: where it shows, its panel, the active company's
  /// conversation (docs/ai-assistant.md). Widgets read it through its own
  /// provider, as `AssistantController?`.
  final AssistantController assistant;

  /// The help panel (docs/in-app-help.md): its topic, its search, its place
  /// in the end-edge dock it shares with [assistant]. Read through its own
  /// provider, as `HelpPanelController?`.
  final HelpPanelController help;

  /// The first-run experience's schedule (docs/first-run-welcome.md), armed
  /// only by `main()`. Read through its root provider, like [signOutNotice].
  final WelcomeController welcome;

  /// The store-review prompt's schedule (docs/review-prompt.md), asking only
  /// when `main()` arms it. Read through its root provider, like
  /// [signOutNotice].
  final ReviewPromptController reviewPrompt;

  /// Whether line-item fields underline spelling mistakes
  /// (docs/spell-check.md). Read through its root provider, like
  /// [signOutNotice].
  final SpellCheckController spellCheck;

  /// Whether the web build's "other apps" banner was dismissed in this
  /// browser (`WebAppBanner`).
  final WebAppBannerController webAppBanner;

  /// Whether the Tasks surfaces that leave seconds out show them
  /// (docs/tasks-views.md). Read through its root provider, like
  /// [signOutNotice].
  final ShowSecondsController showSeconds;

  /// The Mac's menu bar timer, on or off (docs/menu-bar-timer.md). Held here
  /// because a preference has one owner: a second `DevicePref` on the key
  /// would not hear this one's changes.
  late final DevicePref<bool> menuBarTimer = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.menuBarTimer,
    fallback: true,
  );

  /// Whether its icon moves — Animate the Icon, which the timer outside the
  /// app follows too (docs/timer-everywhere.md).
  late final DevicePref<bool> menuBarAnimations = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.menuBarAnimations,
    fallback: true,
  );

  /// The running timer outside the app — the iPhone's Live Activity, Android's
  /// timer notification (docs/timer-everywhere.md) — on or off.
  late final DevicePref<bool> timerEverywhere = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.timerEverywhere,
    fallback: true,
  );

  /// Show task names on the iPhone's Lock Screen (D2: hidden by default).
  late final DevicePref<bool> timerLockScreenNames = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.timerLockScreenNames,
    fallback: false,
  );

  /// "Ask if a timer is still running after" (`StillOnItAfter.stored`).
  late final DevicePref<String> timerStillOnItAfter = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerStillOnItAfter,
    fallback: StillOnItAfter.fallback.stored,
  );

  /// Each running session's last Keep going (`parseKeepGoing`).
  late final DevicePref<String> timerKeepGoing = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerKeepGoing,
    fallback: '',
  );

  /// The running sessions started on this device (`recordTimerStart`), which
  /// the timer panel and the Lock Screen show even on a teammate's task.
  late final DevicePref<String> timerStartedHere = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerStartedHere,
    fallback: '',
  );

  /// Fingerprints of the receipts this device attached to expenses
  /// (`recordReceiptFingerprints`), for the duplicate check.
  late final DevicePref<String> receiptFingerprints = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.receiptFingerprints,
    fallback: '',
  );

  /// Pairs of expenses kept though they looked like duplicates
  /// (`recordKeptBoth`).
  late final DevicePref<String> expenseDuplicatesKept = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.expenseDuplicatesKept,
    fallback: '',
  );

  /// The review inbox's dismissed cards (`recordReviewDismissal`), read and
  /// written by [reviewInbox].
  late final DevicePref<String> reviewDismissals = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.reviewDismissals,
    fallback: '',
  );

  /// Automatic timesheets' rules and learned choices
  /// (`TimesheetLearningStore`, docs/automatic-timesheets.md).
  late final DevicePref<String> autoTimesheetsLearning = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsLearning,
    fallback: '',
  );

  /// What is being approved of automatic timesheets' drafts, over every view.
  final draftApprovals = DraftApprovalQueue();

  /// The time already approved or marked "Not work" (`HandledTime`).
  late final DevicePref<String> autoTimesheetsHandled = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsHandled,
    fallback: '',
  );

  /// The entries logged on this device ([recordLoggedHere]).
  late final DevicePref<String> autoTimesheetsLoggedHere = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsLoggedHere,
    fallback: '',
  );

  Future<void>? _loggedTurn;

  /// Notes what a save here did to the time of a company's tasks, one save
  /// after another. Only with the consent: without it nothing is drafted.
  Future<void> noteTimeLogged(String companyId, List<LogSaved> saved) =>
      _loggedTurn = (_loggedTurn ?? Future.value()).then((_) async {
        if (!autoTimesheets.consented) return;
        try {
          final realIds = await _realTaskIds([
            for (final e in parseLoggedHere(autoTimesheetsLoggedHere.value))
              e.taskId,
            for (final s in saved) s.taskId,
          ]);
          // Signed out meanwhile.
          if (!autoTimesheets.consented) return;
          final was = autoTimesheetsLoggedHere.value;
          final now = recordLoggedHere(
            was,
            companyId: companyId,
            saved: saved,
            realIds: realIds,
          );
          if (now != was) await autoTimesheetsLoggedHere.set(now);
        } catch (e, st) {
          _servicesLog.warning(
            'noting time logged failed: ${e.runtimeType}',
            null,
            st,
          );
        }
      });

  /// Of those made offline, the ones that have synced.
  Future<Map<String, String>> _realTaskIds(Iterable<String> ids) async => {
    for (final id in {...ids})
      if (id.startsWith('tmp_')) id: await tasks.resolveId(id),
  };

  /// What a company's tasks that aren't the user's own hold of their time
  /// since [since] (docs/automatic-timesheets.md § Time on a task that isn't
  /// yours).
  Future<LoggedOnOthers> loggedOnOthersSince(
    String companyId,
    DateTime since,
  ) async {
    final noted = parseLoggedHere(autoTimesheetsLoggedHere.value);
    // A timer can have been started before the consent.
    final timers = [
      for (final key in parseTimerStarts(timerStartedHere.value))
        if (key.split('|') case [final company, final task, final at])
          if (int.tryParse(at) case final start?)
            (companyId: company, taskId: task, start: start, timed: true),
    ];
    final own = [
      for (final e in [...noted, ...timers])
        if (e.companyId == companyId) e,
    ];
    final realIds = await _realTaskIds([for (final e in own) e.taskId]);
    final here = [
      for (final e in own)
        (
          companyId: companyId,
          taskId: realIds[e.taskId] ?? e.taskId,
          start: e.start,
          timed: e.timed,
        ),
    ];
    return loggedOnOthers(
      await tasks.othersWorkedSince(
        companyId: companyId,
        since: since,
        userId: auth.session.value?.userId ?? '',
        ids: {for (final e in here) e.taskId},
      ),
      here: here,
      now: DateTime.now(),
      rounded: HandledTime.decode(autoTimesheetsHandled.value).roundedUp,
    );
  }

  /// Automatic timesheets' tracking, on or off, and the end of a pause
  /// (docs/automatic-timesheets.md § The Mac recorder).
  late final DevicePref<bool> autoTimesheetsRecording = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsRecording,
    fallback: false,
  );
  late final DevicePref<String> autoTimesheetsPausedUntil = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsPausedUntil,
    fallback: '',
  );

  /// Automatic timesheets' consent record (`AutoTimesheetsConsent`), whether
  /// it reads window titles, the apps it never records, how long it keeps the
  /// record, and the Day view card's "no" (docs/automatic-timesheets.md
  /// § Recording starts only after consent).
  late final DevicePref<String> autoTimesheetsConsent = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsConsent,
    fallback: '',
  );
  late final DevicePref<bool> autoTimesheetsTitles = DevicePref<bool>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsTitles,
    fallback: false,
  );
  late final DevicePref<String> autoTimesheetsExcludedApps = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsExcludedApps,
    fallback: '',
  );
  late final DevicePref<String> autoTimesheetsRetentionDays =
      DevicePref<String>(
        devicePrefs,
        DevicePrefKeys.autoTimesheetsRetentionDays,
        fallback: '',
      );
  late final DevicePref<String> autoTimesheetsDiscoveryHidden =
      DevicePref<String>(
        devicePrefs,
        DevicePrefKeys.autoTimesheetsDiscoveryHidden,
        fallback: '',
      );

  /// The evening reminder's time and the day it last showed
  /// (`TimesheetsReminder`), and what a click on it asks of the Day view.
  late final DevicePref<String> autoTimesheetsReminder = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsReminder,
    fallback: '',
  );
  late final DevicePref<String> autoTimesheetsReminded = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.autoTimesheetsReminded,
    fallback: '',
  );
  late final DraftsReviewRequest draftsReview = DraftsReviewRequest();

  /// The companies automatic timesheets draft for. One without Tasks could
  /// never review a day, so it is not waited for either.
  List<AuthCompany> get autoTimesheetsCompanies => [
    for (final c in auth.session.value?.companies ?? const <AuthCompany>[])
      if (c.moduleEnabled(EntityType.task)) c,
  ];

  /// Deletes what automatic timesheets' retention says is due today, by the
  /// reviews of the companies signed in on this device. Nothing while the
  /// preferences could not be read: the choice would read as 30 days, and a
  /// user who keeps 90 would lose the difference.
  Future<void> pruneRecordedActivity() async {
    if (!devicePrefs.loadSucceeded) return;
    await db.activityRecordsDao.prune(
      today: Date.today(),
      companyIds: {for (final c in autoTimesheetsCompanies) c.id},
      retentionDays: retentionDaysOf(autoTimesheetsRetentionDays.value),
    );
    // The times dealt with on days whose record can no longer exist.
    final handled = autoTimesheetsHandled.value;
    final kept = HandledTime.decode(
      handled,
    ).since(Date.today().addDays(-kHandledTimeKeptDays)).encode();
    if (kept != handled) await autoTimesheetsHandled.set(kept);
    final today = Date.today();
    final logged = autoTimesheetsLoggedHere.value;
    final left = pruneLoggedHere(
      logged,
      DateTime(today.year, today.month, today.day - kHandledTimeKeptDays),
    );
    if (left != logged) await autoTimesheetsLoggedHere.set(left);
  }

  /// Automatic timesheets' recorder: records nothing until tracking is on,
  /// in a build that ships it, on a Mac. `main.dart` attaches it.
  late final ActivityRecorder activityRecorder = ActivityRecorder(
    bridge: ChannelActivityRecorderBridge(),
    write: db.activityRecordsDao.insertAll,
    tracking: autoTimesheetsRecording,
    consent: autoTimesheetsConsent,
    titlesWanted: autoTimesheetsTitles,
    excludedApps: autoTimesheetsExcludedApps,
    prune: pruneRecordedActivity,
    prefsRead: () => devicePrefs.loadSucceeded,
    pausedUntil: autoTimesheetsPausedUntil,
    setPausedUntil: autoTimesheetsPausedUntil.set,
    review: () => timesheetsBacklog.review(),
    session: auth.session,
    owner: () => auth.session.value?.userId ?? '',
    supported: autoTimesheetsPlatformSupported,
  );

  /// Automatic timesheets' unreviewed days, and the pause they bring.
  /// `main.dart` attaches it.
  late final TimesheetsBacklog timesheetsBacklog = TimesheetsBacklog(
    records: db.activityRecordsDao,
    user: () => switch (auth.session.value) {
      final s? when autoTimesheets.consented => [
        s.userId,
        for (final c in s.companies) c.id,
      ].join(','),
      _ => '',
    },
    recording: () => autoTimesheets.consented && autoTimesheetsRecording.value,
    pausedUntil: autoTimesheetsPausedUntil,
    setPausedUntil: autoTimesheetsPausedUntil.set,
    retentionDays: () => autoTimesheets.retention,
    dealtWith: autoTimesheetsDealtWith,
    changes: Listenable.merge([
      autoTimesheetsConsent,
      autoTimesheetsRecording,
      autoTimesheetsHandled,
      autoTimesheetsRetentionDays,
    ]),
    session: auth.session,
  );

  /// The time since [since] that was marked Not work or approved, or logged by
  /// hand in any company. With [fetch] the open company's tasks are read from
  /// the server first, for eight seconds at most: offline it goes by what is
  /// here.
  Future<List<TimeSpan>> autoTimesheetsDealtWith(
    Date since, {
    required bool fetch,
  }) async {
    final session = auth.session.value;
    if (session == null) return const [];
    final from = DateTime(since.year, since.month, since.day);
    if (fetch) {
      try {
        await tasks
            .fetchWorkedSince(companyId: session.currentCompanyId, since: from)
            .timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    final now = DateTime.now();
    final handled = HandledTime.decode(autoTimesheetsHandled.value);
    return [
      ...handled.from(since.addDays(-1)),
      for (final c in session.companies)
        ...loggedSpansOf(
          await tasks
              .watchWorkedSince(
                companyId: c.id,
                since: from,
                userId: session.userId,
              )
              .first,
          now: now,
          rounded: handled.roundedUp,
        ),
      for (final c in session.companies)
        ...(await loggedOnOthersSince(c.id, from)).ours,
    ];
  }

  /// Automatic timesheets' consent and privacy controls: the consent
  /// screen, the Day view's card and Device Settings → Time Tracking.
  late final AutoTimesheetsControls autoTimesheets = AutoTimesheetsControls(
    consent: autoTimesheetsConsent,
    tracking: autoTimesheetsRecording,
    pausedUntil: autoTimesheetsPausedUntil,
    titles: autoTimesheetsTitles,
    excludedApps: autoTimesheetsExcludedApps,
    retentionDays: autoTimesheetsRetentionDays,
    discoveryHidden: autoTimesheetsDiscoveryHidden,
    learning: autoTimesheetsLearning,
    handled: autoTimesheetsHandled,
    reminder: autoTimesheetsReminder,
    notifications: localNotifications,
    recorder: activityRecorder,
    bridge: activityRecorder.bridge,
    disposer: () => auth.localData,
    dao: db.activityRecordsDao,
    prune: pruneRecordedActivity,
    supported: autoTimesheetsPlatformSupported,
    severalCompanies: () => autoTimesheetsCompanies.length > 1,
  );

  /// The timer panel's Stops for companies that aren't active
  /// (`QueuedTimerStop`), waiting for their company to be opened.
  late final DevicePref<String> timerQueuedStops = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerQueuedStops,
    fallback: '',
  );

  /// Every start offered to a watch app (`parseWatchOffers`).
  late final DevicePref<String> timerWatchOffers = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerWatchOffers,
    fallback: '',
  );

  /// The watch commands' results (`parseWatchResults`).
  late final DevicePref<String> timerWatchResults = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timerWatchResults,
    fallback: '',
  );

  /// The phone's running-timer panel and its bar, and the wide shell's pill:
  /// the user's own timers in every company, Just stopped, and the queued
  /// Stops for other companies (docs/mobile-timer-panel.md). Built on first
  /// read — the shell's timer surface — and kept for the app's life.
  late final TimerPanelController timerPanel = _buildTimerPanel();

  /// Whether [timerPanel] has been built: a stop applied before it (a cold
  /// start, the Android notification's `--timer-drain` launch) waits in
  /// [_stopsBeforePanel] instead of building it, since its session hook
  /// applies queued stops, which refresh over the network — and nothing in
  /// the drain refreshes (docs/timer-everywhere.md).
  bool _timerPanelBuilt = false;
  final PendingTimerStops _stopsBeforePanel = PendingTimerStops();
  bool _clearsStopsAtSignOut = false;

  /// The notes, one at a time and in order.
  Future<void> _notes = Future<void>.value();

  /// How many stops wait for the panel; for tests.
  @visibleForTesting
  int get stopsWaitingForPanel => _stopsBeforePanel.length;

  /// A Stop applied from outside the app (`HomeWidgetCommands.onStopped`):
  /// listed under the panel's Just stopped, now or once the panel is built.
  void noteTimerStopped({
    required String companyId,
    required String taskId,
    required DateTime since,
    required DateTime stoppedAt,
  }) {
    final userId = auth.session.value?.userId;
    if (userId == null) return;
    if (!_timerPanelBuilt) {
      // A sign-out forgets them: they are the outgoing user's.
      if (!_clearsStopsAtSignOut) {
        _clearsStopsAtSignOut = true;
        auth.session.addListener(() {
          if (auth.session.value == null) _stopsBeforePanel.clear();
        });
      }
      _stopsBeforePanel.add(
        PendingTimerStop(
          userId: userId,
          companyId: companyId,
          taskId: taskId,
          since: since,
          stoppedAt: stoppedAt,
        ),
      );
      return;
    }
    _note(timerPanel, [
      PendingTimerStop(
        userId: userId,
        companyId: companyId,
        taskId: taskId,
        since: since,
        stoppedAt: stoppedAt,
      ),
    ]);
  }

  void _note(TimerPanelController panel, List<PendingTimerStop> stops) {
    if (stops.isEmpty) return;
    _notes = _notes.then((_) async {
      for (final s in stops) {
        try {
          await panel.noteStopped(
            companyId: s.companyId,
            taskId: s.taskId,
            since: s.since,
            stoppedAt: s.stoppedAt,
          );
        } catch (e, st) {
          // Only the panel's list is lost; the stop itself was applied.
          _servicesLog.warning('Just stopped could not list a stop', e, st);
        }
      }
    });
  }

  TimerPanelController _buildTimerPanel() {
    final panel = _newTimerPanel();
    _timerPanelBuilt = true;
    // Only the signed-in user's, in the order they were applied.
    _note(panel, _stopsBeforePanel.takeFor(auth.session.value?.userId));
    return panel;
  }

  TimerPanelController _newTimerPanel() => TimerPanelController(
    tasks: tasks,
    clients: clients,
    projects: projects,
    session: auth.session,
    startedHere: timerStartedHere,
    queuedStops: timerQueuedStops,
    keepGoing: timerKeepGoing,
    stillOnItAfter: timerStillOnItAfter,
    taskInForm: taskInForm,
    taskChanges: db
        .tableUpdates(TableUpdateQuery.onAllTables([db.tasks]))
        .map((_) {}),
    budgetLoader: (companyId, projectId) =>
        loadProjectBudget(this, companyId: companyId, projectId: projectId),
  );

  /// The active company's task open in its edit form, set by `main.dart` from
  /// the route: the timer outside the app offers Open task instead of Stop
  /// for it, and Stop all leaves it running (D8).
  final ValueNotifier<String?> taskInForm = ValueNotifier<String?>(null);

  /// Device Settings → Security → "Lock after inactivity" (docs/soft-lock.md).
  /// Read by `SoftLockController`; the Security tab reads it through its root
  /// provider, as `LockAfterInactivityController?`.
  final LockAfterInactivityController lockAfterInactivity;

  /// Device Settings → Data → "Show records in Spotlight"
  /// (`DevicePrefKeys.systemSearch`, off when unset; docs/system-search.md).
  final DevicePref<bool> systemSearchEnabled;

  /// Keeps the device's search (Spotlight on iPhone, iPad and Mac) holding the
  /// user's records while that is on, and empties it at every session end,
  /// wipe and App Lock. Null unless the app asked for it
  /// (`Services.build(systemSearch:)`) on a platform that has one.
  final SystemSearchIndexer? systemSearch;

  /// Whether scroll bars stay drawn instead of fading (docs/scrollbars.md).
  /// Read through its root provider by every `InScrollbar`.
  final AlwaysShowScrollbarsController alwaysShowScrollbars;

  /// The private-notes callout's tone, on this device. `main.dart` hands it
  /// down through `PrivateNotesToneScope`.
  final PrivateNotesToneController privateNotesTone;

  /// Whether document lists draw thumbnails (invoiceninja/app#206).
  final DocumentThumbnailsController documentThumbnails;

  /// The folder a desktop download is written to (docs/file-downloads.md).
  /// Read through its root provider, like [signOutNotice].
  final DownloadsFolderController downloadsFolder;

  /// Device Settings → Forms → After Emailing an Invoice: print it and / or
  /// save its PDF once the server has sent it (docs/after-emailing.md).
  final AfterEmailingController afterEmailing;

  /// Acts on [afterEmailing] as each invoice email lands; its failures are
  /// the toasts `AfterEmailingHost` shows. Desktop only.
  late final AfterEmailingRunner afterEmailingRunner;

  /// The one call awaiting a "log this?" offer, parked by `callPhoneNumber`
  /// and consumed by `CallLogPrompter` on the next resume
  /// (invoiceninja/app#120). In-memory — see [PendingCallLog].
  final PendingCallController pendingCall;

  /// Device-local "sync client contacts to this device's address book"
  /// preference plus the single-flight guard around a reconcile pass
  /// (Settings → Device Settings → Contacts). Native mobile only — on every
  /// other platform `deviceContacts.canSync` is false, the settings section
  /// hides itself and nothing here is ever driven.
  final ContactsSyncController contactsSync;

  final SidebarController sidebar;

  /// What each sidebar row's count badge counts (Settings → Device Settings →
  /// Sidebar counters, or a right-click on the row). An account preference:
  /// a sign-out forgets it, in memory too, since the counters describe the
  /// signed-in account's modules.
  final SidebarBadgeModeController sidebarBadgeModes;

  /// Device-local main-menu preference — layout (list / grid), order, and which
  /// rows are shown (Settings → Device Settings → Menu). Read live by
  /// `InSidebar` through a `ListenableBuilder`, because the sidebar stays
  /// mounted behind the `/settings/**` route while the user changes it.
  final SidebarMenuController sidebarMenu;

  /// App-wide single-flight + progress state for the user-initiated "Sync" pass
  /// (see [syncNow]). Driven by the sidebar header's Sync button, Settings →
  /// Device Settings → Data → Sync, and Account Management → Force full sync,
  /// so the three can't start competing passes.
  ///
  /// Not to be confused with [sync], the outbox drain — this one *downloads*
  /// (and pushes first, via [syncNow]).
  ///
  /// A screen that has to refetch once a pass is over listens to
  /// [ResyncController.lastCompletion], not to this notifier going idle — idle
  /// also follows a cancelled pass (invoiceninja/app#162).
  final ResyncController resync;

  /// "Keep all data on this device": runs [resync] on its own so the active
  /// company stays downloaded in full (docs/sync.md § Keeping all data on
  /// the device).
  final FullDownloadScheduler fullDownload;

  /// Recently-viewed entities backing the command palette's "Recent" group.
  /// Company-scoped (clears on company switch / logout).
  final RecentlyViewedController recentlyViewed;

  /// App-wide settings-edit scope. When a user navigates from a client into
  /// `/settings`, this is set to [SettingsLevel.client]; every settings page
  /// reads it (via the global Provider mounted in `main.dart`) to render
  /// override checkboxes and gate company-only sections. Reset on logout
  /// and company-switch.
  final SettingsLevelController settingsLevel;

  /// Latest `x-app-version` header value from the server. Set by [ApiClient]
  /// via `onServerVersion`; the Diagnostics screen shows it for support.
  final ValueNotifier<String?> serverVersion;

  /// Non-null when the server has rejected our client version. The router
  /// redirects to `/too-old` whenever this is set so the user sees a
  /// formatted "please update" screen instead of a raw exception.
  final ValueNotifier<({String minRequired, String current})?> clientTooOld;

  /// Tracks editors with unsaved in-memory edits so navigation entry points
  /// can prompt before discarding them. Editors opt in via
  /// `UnsavedChangesScope` (lib/ui/core/unsaved_changes/).
  final UnsavedChangesGuard unsavedChangesGuard;

  /// Registry of the on-stage token search fields' FocusNodes. The global `/`
  /// shortcut reads its `current` to focus search on the active list screen
  /// without coupling the shell to any specific list. Claimed in
  /// `TokenSearchField.didChangeDependencies` while the field is on-stage,
  /// released when it goes offstage or is disposed; `null` when no list
  /// screen is on stage (e.g. Dashboard, Settings).
  final SearchFocusRegistry searchFocus = SearchFocusRegistry();

  /// App-wide toast queue, rendered by the global `ToastHost` mounted in
  /// `main.dart`. Context-free + always-alive so every `Notify.*` call lands
  /// regardless of where it fired (e.g. from a sheet that then pops). Cleared
  /// on logout. No DI deps, so it's field-initialized like [searchFocus].
  final ToastController toasts = ToastController();

  /// Local notifications: the time-tracking reminders and the budget alert
  /// for a timer that crosses one in the background. Started only once the
  /// user turns a reminder on (`ReminderHost`).
  late final LocalNotifications localNotifications = LocalNotifications();

  /// The owners of the time-tracking preferences (Device Settings → Time
  /// Tracking, and Forms → Items → Task lines). One each, shared: the store
  /// doesn't notify on a write, so a second reader built on the store alone
  /// would go stale. Write through these, never `devicePrefs.write`.
  late final DevicePref<String> trackingRemindersPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.trackingReminders,
    fallback: '',
  );
  late final DevicePref<String> budgetAlertsPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.budgetAlerts,
    fallback: '',
  );
  late final DevicePref<String> timeCheckPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timeCheck,
    fallback: '',
  );
  late final DevicePref<String> timeCheckDismissedPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.timeCheckDismissed,
    fallback: '',
  );

  /// Meetings from the device's calendar (docs/device-meetings.md): the
  /// screens' choices about this device ([DevicePrefKeys.deviceMeetings])
  /// and the meetings hidden and logged ([DevicePrefKeys.deviceMeetingsRecord]).
  late final DevicePref<String> deviceMeetingsPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.deviceMeetings,
    fallback: '',
  );
  late final DevicePref<String> deviceMeetingsRecordPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.deviceMeetingsRecord,
    fallback: '',
  );

  /// The device's own calendar, read for meetings to log. Built on first
  /// use, so nothing reads or asks before a meeting screen does
  /// (docs/device-meetings.md).
  DeviceCalendarSource get deviceCalendar =>
      _deviceCalendar ??= ChannelDeviceCalendar();
  DeviceCalendarSource? _deviceCalendar;

  /// A stand-in for the platform reader.
  @visibleForTesting
  set deviceCalendar(DeviceCalendarSource source) => _deviceCalendar = source;

  late final DevicePref<String> idleMinutesPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.idleMinutes,
    fallback: '',
  );

  /// The pinned timers (docs/pinned-timers.md): one owner, so the timer
  /// panel, Edit pinned timers and the menu bar all hear a change —
  /// `DevicePrefsStore.write` notifies no one.
  late final DevicePref<String> pinnedTimersPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.pinnedTimers,
    fallback: '',
  );
  late final DevicePref<String> invoiceTaskLinesPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.invoiceTaskLines,
    fallback: '',
  );
  late final DevicePref<String> invoiceExpenseLinesPref = DevicePref<String>(
    devicePrefs,
    DevicePrefKeys.invoiceExpenseLines,
    fallback: '',
  );

  /// Where an incoming deep link goes — shared by the OS bridge
  /// (`AppDeepLinks`) and the command palette's paste-a-link path. `late`
  /// because it closes over [auth] and [entityRegistry], and the `GoRouter` it
  /// navigates with only exists once `MaterialApp.router` is built, so the app
  /// state calls `attach(...)` afterwards.
  late final DeepLinkRouter deepLinks = DeepLinkRouter(
    session: auth.session,
    credentials: auth.credentials,
    // Either lock — the cold-launch gate or the soft lock.
    requiresBiometricUnlock: auth.appLocked,
    registry: entityRegistry,
    toasts: toasts,
  );

  /// Tells of a card payment declined while nobody was watching, once the
  /// active company's pending payments have been asked about
  /// (docs/in-person-payments.md). `late` for the same reason as
  /// [deepLinks]: the app state calls `attach(...)` once the router exists.
  late final TerminalDeclineNotices terminalDeclineNotices =
      TerminalDeclineNotices(
        terminal: terminal,
        toasts: toasts,
        session: auth.session,
        credentials: auth.credentials,
        // Either lock — the cold-launch gate or the soft lock.
        requiresBiometricUnlock: auth.appLocked,
      );

  /// The app-owned copies of files shared into the app from other ones, and
  /// the only code that deletes them.
  final SharedIntakeFiles sharedIntakeFiles;

  /// The expense review inbox's one computation
  /// (docs/expense-review-inbox.md § The inbox screen and its controller).
  /// Provided at the root as `ReviewInboxController?` — read it that way,
  /// never through `Services`, so a screen's tests run without one. It
  /// watches Drift only while something listens.
  late final ReviewInboxController reviewInbox = ReviewInboxController(
    session: auth.session,
    source: DriftReviewInboxSource(
      db: db,
      transactions: bankTransactions,
      expenses: expenses,
      vendors: vendors,
      categories: expenseCategories,
      bankAccounts: bankAccounts,
      formatterFor: formatterFor,
      online: () => connectivity.isOnline,
    ),
    dismissals: reviewDismissals,
    saveDismissals: reviewDismissals.set,
    duplicatesKept: expenseDuplicatesKept,
  );

  /// Reads a barcode with the phone's camera, for the line-item picker
  /// (`docs/barcode-scanning.md`). Provided at the root as `BarcodeScanner?`,
  /// like [receiptScanner], so a screen's tests run without one.
  late final BarcodeScanner barcodeScanner = ChannelBarcodeScanner();

  /// Reads a receipt photo or PDF into New Expense's fields, on the device
  /// (`docs/receipt-ocr.md`). Provided at the root as `ReceiptScanner?` —
  /// read it that way, never through `Services`, so a screen's tests run
  /// without one.
  late final ReceiptScanner receiptScanner = ReceiptScanner(
    recognizer: _textRecognizer,
    contextFor: (companyId) async {
      final f = await formatterFor(companyId);
      return ReceiptParseContext(
        today: Date.today(),
        dateOrder: dateOrderOf(f.dateFormats[f.settings.dateFormatId]?.format),
        currencies: f.currencies.values.toList(),
        companyCurrency: f.currencies[f.settings.currencyId],
      );
    },
    vendorsFor: (companyId) =>
        vendors.watchActiveNames(companyId: companyId).first,
    vendorCurrencyFor: (companyId, vendorId) async =>
        (await vendors.watch(companyId: companyId, id: vendorId).first)
            ?.currencyId,
    rasterizePdf: rasterizeReceiptPdf,
  );

  /// The one on-device text engine: receipts and business cards read
  /// through it (`docs/receipt-ocr.md`, `docs/business-card-ocr.md`).
  late final ReceiptTextRecognizer _textRecognizer =
      ChannelReceiptTextRecognizer();

  /// Reads a business card photo or PDF into New Client's fields, on the
  /// device (`docs/business-card-ocr.md`). Provided at the root as
  /// `BusinessCardScanner?` — read it that way, never through `Services`,
  /// so a screen's tests run without one.
  late final BusinessCardScanner businessCardScanner = BusinessCardScanner(
    recognizer: _textRecognizer,
    contextFor: () async => BusinessCardParseContext(
      countries: {
        for (final c in statics.countries.values) ...{
          if (c.name.trim().isNotEmpty) foldSearchText(c.name.trim()): c.iso2,
          if (c.iso2.trim().isNotEmpty)
            foldSearchText(c.iso2.trim()): c.iso2.trim().toUpperCase(),
          if (c.iso3.trim().isNotEmpty)
            foldSearchText(c.iso3.trim()): c.iso2.trim().toUpperCase(),
        },
      },
    ),
    rasterizePdf: (pdf) => rasterizeReceiptPdf(pdf, maxPages: 1),
    findExisting:
        (companyId, {required email, required name, required website}) async =>
            findCardClient(
              email: email,
              name: name,
              website: website,
              names: [
                for (final n
                    in await clients
                        .watchActiveNames(companyId: companyId)
                        .first)
                  (id: n.id, name: n.name),
              ],
              emailsAt: (domains) => clients.contactEmailsAtDomains(
                companyId: companyId,
                domains: domains,
              ),
            ),
  );

  /// The per-currency totals line on every money list (docs/entity-lists.md
  /// § A money list's totals line): the dashboard's outstanding row for
  /// Clients and Invoices, `charts/entity_totals` — or a Drift sum where the
  /// server lacks it — for the rest. `late` so it shares [dashboard] and
  /// [apiClient] without a constructor parameter; its session memory is
  /// dropped in `onSessionReset`.
  late final ListTotalsRepository listTotals = ListTotalsRepository(
    db: db,
    api: EntityTotalsApi(apiClient),
    dashboard: dashboard,
  )..activeCompanyId = () => auth.credentials.value?.companyId;

  /// Whether a number an edit form holds is already another record's —
  /// Drift first, then the server — so a save the server would refuse with
  /// "already taken" is caught on the form (docs/form-fields.md § A number
  /// the server holds unique is checked before the save). `late` so it
  /// shares [db], [apiClient] and [connectivity] without a constructor
  /// parameter.
  late final NumberAvailabilityRepository numberAvailability =
      NumberAvailabilityRepository(
        db: db,
        api: apiClient,
        connectivity: connectivity,
      );

  /// Open editors' unsaved changes, kept on the device so a crash or a
  /// force-quit does not lose them (docs/unsaved-edit-drafts.md). `late` so
  /// it shares [db] without a constructor parameter; its owner tokens are of
  /// this launch.
  late final EditDraftRepository editDrafts = EditDraftRepository(db);

  /// A hosted Free plan account's client count against its cap, for the
  /// clients list's usage line, the Plan screen and the New-client gate
  /// (docs/free-plan-limits.md). The total is the server's — every client,
  /// archived and deleted included, as `CanStoreClientsRule` counts them —
  /// and it asks nothing for a session without the cap. `late` so it shares
  /// [auth] and [clients] without a constructor parameter; provided at the
  /// root by `main.dart`, so widgets read it as `ClientUsage?`.
  late final ClientUsage clientUsage = ClientUsage(
    session: auth.session,
    // Only with that company's own token: a total asked with another
    // company's is that company's count.
    fetchCount: (companyId) async =>
        auth.credentials.value?.companyId != companyId
        ? null
        : clients.api.count(
            filters: const {'status': 'active,archived,deleted'},
          ),
    watchQueued: (companyId) => db.outboxDao.watchQueuedCountChanges(
      companyId: companyId,
      entityType: 'client',
    ),
  );

  /// What a file shared into the app from another one does: open New Expense
  /// with it attached (invoiceninja/app#173). Fed by `AppShareIntake`;
  /// `late` for the same reason as [deepLinks] — the app state calls
  /// `attach(...)` once the router exists.
  late final SharedFileIntake sharedFiles = SharedFileIntake(
    session: auth.session,
    credentials: auth.credentials,
    // Either lock — the cold-launch gate or the soft lock.
    requiresBiometricUnlock: auth.appLocked,
    isSetupRequired: isCompanySetupRequired,
    // The dashboard's create gate (create route, module, `create_expense`),
    // so the share sheet and the `+` can't disagree about who may start one.
    canCreateExpense: () {
      final me = auth.session.value?.currentCompany;
      return quickCreateEntities(
        hasCreateRoute: (t) => entityRegistry[t]?.newRoute != null,
        moduleOn: (t) => me?.moduleEnabled(t) ?? false,
        can: (p) => me?.can(p) ?? false,
      ).contains(EntityType.expense);
    },
    expenseModuleOn: () =>
        auth.session.value?.currentCompany?.moduleEnabled(EntityType.expense) ??
        false,
    canAttachDocuments: () => auth.session.value?.canAttachDocuments ?? true,
    currentCompanyId: () => auth.session.value?.currentCompanyId,
    confirmLeave: unsavedChangesGuard.confirmIfDirty,
    // No files (a plan without attachments) is an ordinary blank New Expense;
    // a staged draft would open as prefilled — dirty before a keystroke.
    stageExpense: (attachments) => stageCreateDraft(
      '/expenses',
      attachments.isEmpty ? null : emptyExpense(),
      attachments: attachments,
    ),
    deleteFiles: sharedIntakeFiles.delete,
    ownsFile: sharedIntakeFiles.owns,
    toasts: toasts,
  );

  /// Registry + visibility for the hold-modifier shortcut hint bar, rendered
  /// by the global `ShortcutHintOverlay` in `main.dart`. Context-free +
  /// always-alive like [toasts]; `reset()` on logout.
  final ShortcutHintController shortcutHints = ShortcutHintController();

  /// Debug Panel screenshot tools: window sizing to App Store / Play Store
  /// pixel dimensions + hiding the native window buttons. Lives on `Services`
  /// (not panel state) so the chosen size / hidden buttons survive closing
  /// the panel for the actual capture. In-memory only — resets every launch,
  /// and the traffic lights default back to visible on each boot.
  final ScreenshotWindowController screenshotWindow =
      ScreenshotWindowController();

  /// Debug Panel "Force right-to-left": lays the whole app out RTL while
  /// keeping the active language's strings, so a layout can be checked in
  /// RTL without reading Arabic. In-memory, resets every launch.
  final ValueNotifier<bool> forceRtl = ValueNotifier<bool>(false);

  /// Debug Panel "Simulate fold": lays a half-open vertical fold down the
  /// middle of the window (`FoldSimulator`), so the book-posture layout can be
  /// reviewed on a device that reports none — iOS until Flutter reports the
  /// iPhone Duo's hinge, iPad, desktop, web (docs/foldables.md). In-memory,
  /// resets every launch.
  final ValueNotifier<bool> simulateFold = ValueNotifier<bool>(false);

  /// Debug Panel: show the AI assistant on a self-hosted server, which it
  /// is hidden on until phase 4. In memory, so every launch starts off.
  final ValueNotifier<bool> assistantSelfHosted;

  /// Debug Panel: the AI assistant proposes changes (phase 2) in new chats.
  final ValueNotifier<bool> assistantWrites;

  /// Whether `ScaffoldWithNav` is on screen. Written only by the shell's
  /// initState/dispose; read by `WindowFrame`, which paints the frameless
  /// Windows/Linux title bar from ABOVE the router and so cannot see the shell
  /// itself. In-memory only — it describes what is mounted right now, not a
  /// preference. See [ShellMountedNotifier] for why its notification is
  /// frame-deferred.
  final ShellMountedNotifier shellMounted = ShellMountedNotifier();

  /// Debug-only Claude-readable log of uncaught errors + WARNING/SEVERE
  /// Logger records, plus on-demand outbox snapshots. `null` in release
  /// builds and in unit-test wiring; see [DiagnosticsLog] for the format.
  final DiagnosticsLog? diagnosticsLog;

  /// In-memory capture of recent HTTP requests + errors. Off by default and
  /// reset on every app launch — used by the hidden Debug Panel surfaced via
  /// the About dialog's "Debug Panel" button. Lives in release builds so
  /// users can self-diagnose in prod.
  final DebugCaptureStore debugCaptureStore;

  /// Whether the hidden Debug Panel band is currently visible at the bottom
  /// of the authenticated app shell. Flipped on by the About dialog's
  /// "Debug Panel" button; flipped off by the Hide button in the panel
  /// toolbar. Lives on `Services` (not local screen state) so the panel
  /// survives navigation between routes.
  final ValueNotifier<bool> debugPanelRevealed;

  // -- Cross-branch create seed -------------------------------------------

  /// A clientId staged by a Client's "New X" action so the next create screen
  /// at that basePath opens pre-scoped to the client.
  ///
  /// go_router drops both `extra:` and query params on the cross-
  /// `StatefulShellRoute`-branch jump from `/clients` to a create route, AND
  /// reuses an already-mounted create screen without re-running its `buildVm`
  /// (verified at runtime). So the seed rides on this singleton — which the
  /// branch switch can't touch — and [seedGenTick]/[seedGenFor] drive a
  /// generation-keyed `KeyedSubtree` on the `/new` route so the screen is
  /// recreated (and re-reads the seed) on every stage.
  Object? _stagedDraft;
  String? _stagedDraftBasePath;
  bool _stagedDraftIsClone = false;
  List<UploadSource> _stagedAttachments = const [];
  List<UploadSource> _stagedLaterReceipts = const [];
  final Map<String, int> _seedGen = {};

  /// Bumps whenever a create draft is staged. The `/new` route watches this so
  /// a stage recreates the create screen's State even when it was already
  /// mounted (go_router would otherwise reuse it and skip `buildVm`).
  final ValueNotifier<int> seedGenTick = ValueNotifier(0);

  /// Stage [draft] (a seed entity, e.g. an `Invoice`) to pre-fill the next
  /// create screen at [basePath] (e.g. `/invoices`), bumping that route's
  /// generation so the screen is recreated and its `buildVm` re-reads the seed.
  /// go_router drops route `extra:`/query on the cross-branch jump and reuses
  /// an already-mounted create screen, so the seed rides on this singleton
  /// instead. Pass null for a blank create (still bumps, clearing a stale seed).
  ///
  /// [isClone]: the draft is a copy of an existing record rather than a
  /// prefilled new one ("New expense" from a vendor). A create screen that
  /// seeds company defaults skips them for a clone, which copies its source —
  /// read it back through [takeCreateSeed].
  ///
  /// [attachments]: files to queue as documents of the record once it is
  /// saved — a receipt shared into the app from another one
  /// (`SharedFileIntake`). Only a create screen that reads
  /// [takeCreateSeed]'s `attachments` honours them (New Expense).
  ///
  /// [laterReceipts]: New Expense only — files each for an expense of its own,
  /// after this one ([takeLaterReceipts]).
  void stageCreateDraft(
    String basePath,
    Object? draft, {
    bool isClone = false,
    List<UploadSource> attachments = const [],
    List<UploadSource> laterReceipts = const [],
  }) {
    _stagedDraft = draft;
    _stagedDraftBasePath = draft == null ? null : basePath;
    _stagedDraftIsClone = draft != null && isClone;
    _stagedAttachments = draft == null
        ? const []
        : List.unmodifiable(attachments);
    _stagedLaterReceipts = draft == null
        ? const []
        : List.unmodifiable(laterReceipts);
    _seedGen[basePath] = (_seedGen[basePath] ?? 0) + 1;
    seedGenTick.value++;
    // A hook belongs to the draft staged with it: a new stage drops it.
    _stagedEditorHook = null;
    _stagedEditorHookPath = null;
  }

  void Function(Object editor, BuildContext context)? _stagedEditorHook;
  String? _stagedEditorHookPath;

  /// Hands the create screen [stageCreateDraft]'s draft opens to [hook], once,
  /// as it builds its view model: how the one who staged the draft reaches the
  /// unsaved record afterwards (One-click Invoice task's Change,
  /// docs/invoice-task-lines.md). Call right after the stage.
  void stageCreateEditorHook(
    String basePath,
    void Function(Object editor, BuildContext context) hook,
  ) {
    _stagedEditorHook = hook;
    _stagedEditorHookPath = basePath;
  }

  /// One-shot read of [stageCreateEditorHook]'s hook for [basePath].
  void Function(Object editor, BuildContext context)? takeCreateEditorHook(
    String basePath,
  ) {
    if (_stagedEditorHookPath != basePath) return null;
    final hook = _stagedEditorHook;
    _stagedEditorHook = null;
    _stagedEditorHookPath = null;
    return hook;
  }

  /// Monotonic stage counter for [basePath] — the `/new` route keys its
  /// content on this so a fresh stage forces a fresh create State.
  int seedGenFor(String basePath) => _seedGen[basePath] ?? 0;

  /// One-shot read of the staged draft for [basePath] as [T], clearing it.
  /// Null when nothing is staged or it was staged for a different route / type.
  T? takeCreateDraft<T>(String basePath) => takeCreateSeed<T>(basePath)?.draft;

  /// One-shot read of [stageCreateDraft]'s `laterReceipts`.
  List<UploadSource> takeLaterReceipts() {
    final later = _stagedLaterReceipts;
    _stagedLaterReceipts = const [];
    return later;
  }

  /// [takeCreateDraft] plus whether the draft was staged as a clone
  /// ([stageCreateDraft]'s `isClone`) and the files staged with it.
  ({T draft, bool isClone, List<UploadSource> attachments})? takeCreateSeed<T>(
    String basePath,
  ) {
    final draft = _stagedDraft;
    if (_stagedDraftBasePath != basePath || draft is! T) return null;
    final isClone = _stagedDraftIsClone;
    final attachments = _stagedAttachments;
    _stagedDraft = null;
    _stagedDraftBasePath = null;
    _stagedDraftIsClone = false;
    _stagedAttachments = const [];
    return (draft: draft, isClone: isClone, attachments: attachments);
  }

  // -- Cross-branch edit hand-off -----------------------------------------

  /// The "Add to invoice" draft: an EXISTING record with unsaved additions,
  /// handed to its edit screen for review (invoiceninja/app#207).
  ///
  /// The same two go_router behaviours as the create seed above, and they
  /// bite harder here: the jump from `/tasks` (or `/expenses`, `/projects`) to
  /// `/invoices/:id/edit` is cross-branch, so a route `extra:` can be dropped,
  /// and the Invoices branch keeps its stack — an editor already open on that
  /// invoice is reused without re-running `buildVm`, so the appended lines
  /// never reach the form. The draft rides here instead, and
  /// [editSeedGenFor] bumps the edit route's key so the screen is recreated
  /// and takes it.
  Object? _stagedEditDraft;
  String? _stagedEditKey;

  /// Stage [draft] for the edit screen of record [id] at [basePath], and bump
  /// that route's generation (via [seedGenTick]) so a mounted editor for the
  /// same record is recreated rather than reused.
  void stageEditDraft(String basePath, String id, Object draft) {
    final key = '$basePath/$id';
    _stagedEditDraft = draft;
    _stagedEditKey = key;
    _seedGen[key] = (_seedGen[key] ?? 0) + 1;
    seedGenTick.value++;
  }

  /// Monotonic hand-off counter for the edit route of [id] at [basePath] —
  /// the `/:id/edit` route keys its content on it.
  int editSeedGenFor(String basePath, String id) =>
      _seedGen['$basePath/$id'] ?? 0;

  /// Whether a draft [stageEditDraft] left for [id] at [basePath] is still
  /// waiting, without taking it — so an editor can decline to build a
  /// throwaway first-frame form that would consume it.
  bool hasEditDraft(String basePath, String id) =>
      _stagedEditDraft != null && _stagedEditKey == '$basePath/$id';

  /// One-shot read of the draft [stageEditDraft] left for [id] at
  /// [basePath], clearing it. Null when nothing is staged for that record.
  T? takeEditDraft<T>(String basePath, String id) {
    final draft = _stagedEditDraft;
    if (_stagedEditKey != '$basePath/$id' || draft is! T) return null;
    _stagedEditDraft = null;
    _stagedEditKey = null;
    return draft;
  }

  /// Forget a staged draft no create screen took, on a company switch: it was
  /// the last one's. Files shared into the app are no company's, and their
  /// form is about to open (`SharedFileIntake`): those stay.
  void dropStagedCreateDraft() {
    if (_stagedAttachments.isEmpty) clearStagedCreateDraft();
  }

  /// Forget a staged draft no create screen took — on sign-out, so the next
  /// account's New Expense can't open on the last one's shared receipt — and
  /// hand back its files' copies.
  void clearStagedCreateDraft() {
    final attachments = [..._stagedAttachments, ..._stagedLaterReceipts];
    _stagedEditDraft = null;
    _stagedEditKey = null;
    _stagedDraft = null;
    _stagedDraftBasePath = null;
    _stagedDraftIsClone = false;
    _stagedAttachments = const [];
    _stagedLaterReceipts = const [];
    final paths = attachments.map(SharedIntakeFiles.localPathOf).nonNulls;
    if (paths.isNotEmpty) unawaited(sharedIntakeFiles.delete(paths));
  }

  // -- SidebarBadgeContext -------------------------------------------------

  @override
  Stream<int> watchEntityCount(
    EntityType type,
    String companyId, {
    String modeId = kBadgeModeTotal,
  }) {
    // Built once at construction (in `Services.build`) from the wired
    // entities' typed `watchBadgeCount` methods. Sidebar-visible entities are
    // present; settings-only / bundled-only / disabled ones return zero so
    // unwired sidebar rows degrade gracefully (the row just shows no badge).
    final watcher = _countWatchers[type];
    if (watcher == null) return Stream.value(0);
    // The `assigned_to_me` mode is the only one that needs a value from
    // outside the row, and `Services` is where the session lives — so resolve
    // it here rather than making every call site pass it. An empty id (no
    // session) counts nothing, never everything.
    return watcher(companyId, modeId, auth.session.value?.userId ?? '');
  }

  @override
  Stream<int> watchOutboxPending(String companyId) =>
      db.outboxDao.watchPendingCount(companyId: companyId);

  @override
  Stream<int> watchOutboxAttention(String companyId) =>
      db.outboxDao.watchAttentionCount(companyId: companyId);

  /// Changes still queued or being sent. A **drop** means one has left the
  /// queue — see `OutboxDao.watchActiveCount`. The dashboard refetches on it.
  Stream<int> watchOutboxActive(String companyId) =>
      db.outboxDao.watchActiveCount(companyId: companyId);

  /// Sidebar count streams keyed by entity type. Populated once in
  /// [Services.build] from [WiredEntities.countWatchers] and read by
  /// [watchEntityCount]. Keyed by entity type; each entry takes
  /// `(companyId, modeId, currentUserId)`.
  final Map<EntityType, SidebarCountWatcher> _countWatchers;

  /// First-page prefetch callbacks keyed by entity type. Fired in parallel
  /// from [prefetchSidebarEntities] on every active-company change so the
  /// sidebar count badges populate before the user opens each list.
  final Map<EntityType, Future<bool> Function(String companyId)>
  _firstPagePrefetchers;

  /// Pull the first page of every workspace-sidebar entity for [companyId].
  /// Fired fire-and-forget on every login / refresh / company-switch /
  /// restore (via the `onActiveCompanyChanged` chain in [Services.build]).
  /// Each entity is dispatched in parallel; individual failures are caught +
  /// logged so a single 401 / network blip can't take down login. Cursor
  /// short-circuiting keeps subsequent fires cheap — only the first time a
  /// company is seen does this hit the network for every entity.
  Future<void> prefetchSidebarEntities(String companyId) =>
      _runSidebarPrefetch(_firstPagePrefetchers, companyId);

  /// Browsable-entity `/refresh` DELTA appliers keyed by entity type, run from
  /// the `auth.onPersistBundles` fan-out in [Services.build].
  final Map<EntityType, BundleApplier> _refreshDeltaAppliers;

  /// EntityTypes topped up from a `/refresh` delta. Derived from
  /// [_refreshDeltaAppliers] so the wiring and the coverage set can't drift —
  /// same reason [resyncEntityTypes] exists. `refresh_delta_coverage_test`
  /// asserts this covers every workspace-sidebar list entity; without it a new
  /// list entity ships stale-forever inside a long session and nothing fails.
  Set<EntityType> get refreshDeltaEntityTypes =>
      _refreshDeltaAppliers.keys.toSet();

  /// Re-download every user-browsable ("own route") entity for [companyId] in a
  /// single user-initiated pass — the download half of the "Sync" / "Force full
  /// sync" action. Runs a full [AuthRepository.refresh] first (re-bundles the
  /// `first_load` reference data and advances the company `lastSyncAt` cursor),
  /// then a forced `refreshAll(full: true)` per entity.
  ///
  /// Skips entities whose module the company has switched off (Settings →
  /// Account Management → Enabled Modules) — they aren't browsable in the nav,
  /// so there's nothing to cache for offline use. The mask is read *after* the
  /// refresh so a just-changed module setting is honored. The covered set is the
  /// workspace-sidebar list entities (see [_resyncSteps] / [resyncEntityTypes]).
  ///
  /// Sequential by design: a large account's full pull shouldn't open dozens of
  /// parallel connections, and it keeps the load gentle on the server. Per-entity
  /// failures are caught and collected so one bad entity can't abort the rest —
  /// the returned list names the entities that failed (empty == all clean). A
  /// failing auth refresh throws (the pass is meaningless without it).
  ///
  /// Non-destructive: each `refreshAll` writes pages through
  /// `upsertAllPreservingDirty`, so unsynced offline edits (`is_dirty` rows) and
  /// their queued outbox payloads survive the refresh. Bundled/settings entities
  /// (task statuses, gateways, designs, payment terms, …) are intentionally
  /// omitted — `auth.refresh(fullSync: true)` already re-bundles those.
  ///
  /// [onProgress] reports `(completed, total)` over the module-filtered plan —
  /// `(0, n)` once the plan is known, then after each entity. [isCancelled] is
  /// polled at each entity boundary. Both are driven by [ResyncController];
  /// direct callers can omit them.
  Future<List<String>> resyncAllEntities({
    required String companyId,
    void Function(int completed, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    await auth.refresh(fullSync: true);
    // The full refresh re-locked the Account-Management gate. Pull the
    // canonical company back so it re-opens — otherwise the Overview toggles
    // stay disabled until the user navigates away and back. (This also used to
    // be how the ~29 envelope-omitted columns got restored; the envelope now
    // carries them, so it's the gate alone.) Best-effort: `company.refresh`
    // swallows errors.
    await company.refresh(companyId);
    final enabledModules =
        (await db.companiesDao.byId(companyId))?.enabledModules ?? 0;
    // Materialize the module-filtered plan up front so the reported step total
    // is exact — counting steps that are then skipped would misreport how far
    // along the pass is on a company with modules switched off.
    final planned = [
      for (final step in _resyncSteps(companyId))
        if (isEntityModuleEnabledForCompany(step.$1, enabledModules)) step,
    ];
    onProgress?.call(0, planned.length);
    final failed = <String>[];
    for (var i = 0; i < planned.length; i++) {
      // Cooperative cancellation (logout): that wipes every Drift table, and
      // the rest of this loop would keep writing rows into the wiped database.
      // Entity granularity only — `refreshAll` pages internally and can't be
      // interrupted, so the entity already in flight still completes.
      if (isCancelled?.call() ?? false) break;
      final (type, run) = planned[i];
      try {
        await run();
      } catch (e, st) {
        if (e is CompanySwitchedException) {
          // Raised BY DESIGN when a switch lands mid-sweep, as in the
          // prefetch: still a step that did not finish, but an expected
          // condition stays out of the WARNING+ diagnostics log.
          _servicesLog.fine('resyncAllEntities: "${type.name}" abandoned: $e');
        } else {
          _servicesLog.warning(
            'resyncAllEntities: "${type.name}" failed',
            e,
            st,
          );
        }
        failed.add(type.name);
      }
      onProgress?.call(i + 1, planned.length);
    }
    return failed;
  }

  /// One-tap "Sync": push any queued offline edits, then re-download everything
  /// ([resyncAllEntities]). Backs the sidebar header's Sync button and both
  /// Settings entry points, funnelled through [resync] so they single-flight.
  ///
  /// Push-before-pull is the meaningful order — the server sees the user's
  /// local edits before we re-download over them. The push is best-effort: a
  /// failed drain must not block the download, since the queued rows stay
  /// queued and retry on their own schedule (and conflicts / 412s raised by the
  /// drain surface through `SyncEventListener` as usual).
  ///
  /// The tail is the **cache** half, and its absence was invoiceninja/app
  /// #160: [resyncAllEntities] walks the fifteen browsable entity tables and
  /// nothing else, while three caches hang off exactly the rows it rewrites.
  /// The `/activity` screen and the dashboard's Activity card share one
  /// `dashboard_cache` row; the per-record Activity / Comments tabs seed from
  /// an in-memory cache on [activities]; and the memoized [Formatter] plus the
  /// settings cascade are derived from the `companies` row the pass just
  /// re-downloaded. Neither activity screen re-runs its constructor (the shell
  /// is a `StatefulShellRoute.indexedStack`, so it stays mounted all session),
  /// so the AppBar refresh button was the only way to see a row the sync had
  /// already earned. See `docs/sync.md` § A Sync pass re-downloads the entity
  /// tables and nothing else.
  ///
  /// Every tail step is **best-effort and cannot fail the pass.** The returned
  /// list names *entity* downloads that failed and drives the `sync_failed`
  /// toast; a 500 from one dashboard card endpoint must not report the whole
  /// sync as failed, so it is logged and swallowed instead.
  Future<List<String>> syncNow({
    required String companyId,
    void Function(int completed, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    try {
      await sync.flushNow(companyId: companyId);
    } catch (e, st) {
      _servicesLog.warning('syncNow: outbox flush failed', e, st);
    }
    if (isCancelled?.call() ?? false) return const <String>[];
    final failed = await resyncAllEntities(
      companyId: companyId,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    // Skipped when cancelled: cancellation means logout (the Drift wipe is
    // imminent, and these writes would land in the wiped database) or a company
    // switch (the next request goes out under a different token yet would still
    // be filed under `companyId`).
    if (isCancelled?.call() ?? false) return failed;
    // Synchronous and unable to throw, so this goes before the network call: a
    // failure below must not leave a per-record Activity / Comments tab seeding
    // from a `peekForEntity` hit that predates the sync. The peek is a
    // first-frame seed, so a stale hit paints old rows for the moment before
    // the fetch lands — and its TTL is 2 minutes, shorter than a large pass.
    activities.clearCache();
    // Same staleness argument: a version list is a snapshot of the server's
    // activity rows, and a pass that re-downloads every entity table can
    // leave the next History tab seeding from a peek taken before it.
    documentVersions.clearCache();
    // [invalidateFormatter]'s own contract is "call after writing the company's
    // settings or after a statics refresh". This pass does both: the forced
    // `auth.refresh` sends `include_static=true` and rewrites the companies
    // row, and `company.refresh` rewrites it again — and neither fires
    // `CompanyRepository.onSettingsWritten`, which only runs on a local *save*.
    // The company-activation warm-up hooks don't cover it either: they're gated
    // on an actual company *change*. Without these two lines a date format or
    // currency changed on another device downloads but never renders until
    // logout or a company switch.
    invalidateFormatter(companyId);
    settings.clearResolvedCache();
    try {
      final errors = await dashboard.refreshListCards(companyId);
      if (errors.isNotEmpty) {
        _servicesLog.warning(
          'syncNow: dashboard list cards failed: ${errors.keys.join(', ')}',
        );
      }
    } catch (e, st) {
      // `refreshListCards` folds per-kind failures into its result rather than
      // throwing; this keeps that contract from ever becoming the pass's
      // problem if it changes.
      _servicesLog.warning(
        'syncNow: dashboard list card refresh failed',
        e,
        st,
      );
    }
    return failed;
  }

  /// The own-route entities a Sync pass re-pulls, each paired with the
  /// repo call that loads it — the single source of truth for
  /// [resyncAllEntities] and [resyncEntityTypes]. Covers exactly the
  /// workspace-sidebar ([SidebarSection.top]) list entities; the bank-feature
  /// config (`bankAccount`, `transactionRule`) is reached via Settings, not a
  /// browsable list, so it's excluded. `resync_coverage_test` guards this set
  /// against drift. Clients first so client-referencing entities resolve.
  List<(EntityType, Future<void> Function())> _resyncSteps(
    String companyId,
  ) => [
    (
      EntityType.client,
      () => clients.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.product,
      () => products.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.invoice,
      () => invoices.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.recurringInvoice,
      () => recurringInvoices.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.quote,
      () => quotes.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.credit,
      () => credits.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.payment,
      () => payments.refreshAll(companyId: companyId, full: true),
    ),
    (EntityType.task, () => tasks.refreshAll(companyId: companyId, full: true)),
    (
      EntityType.project,
      () => projects.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.expense,
      () => expenses.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.recurringExpense,
      () => recurringExpenses.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.vendor,
      () => vendors.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.purchaseOrder,
      () => purchaseOrders.refreshAll(companyId: companyId, full: true),
    ),
    (
      EntityType.transaction,
      () => bankTransactions.refreshAll(companyId: companyId, full: true),
    ),
    // Last: its full sweep ends by linking files to their records from the
    // `documents` arrays the steps above just re-downloaded.
    (
      EntityType.document,
      () => documents.refreshAll(companyId: companyId, full: true),
    ),
  ];

  /// EntityTypes covered by [resyncAllEntities] (module-gating aside), derived
  /// from [_resyncSteps] so the list and the coverage set can't drift. The empty
  /// [companyId] is irrelevant here — only the types are read; the thunks are
  /// never invoked. `resync_coverage_test` asserts this set covers every
  /// workspace-sidebar list entity.
  Set<EntityType> get resyncEntityTypes => {
    for (final (type, _) in _resyncSteps('')) type,
  };

  /// Build a [Formatter] bound to the given company. Awaits
  /// `statics.ensureLoaded()` (idempotent — a no-op once warm) and reads the
  /// company's settings JSON from Drift.
  ///
  /// Memoized per-company: a detail screen that calls this once per money
  /// field doesn't hit Drift N times. Call [invalidateFormatter] when a
  /// company's settings are updated (e.g. SettingsRepository writes) so the
  /// next read rebuilds.
  ///
  /// Falls back to [CompanyFormatSettings.fallback] when the company row is
  /// missing — keeps the UI working on a stale/empty cache instead of
  /// throwing.
  Future<Formatter> formatterFor(String companyId) {
    final cached = _formatterCache[companyId];
    if (cached != null) return cached;
    final future = _buildFormatter(companyId);
    _formatterCache[companyId] = future;
    // Mirror the resolved [Formatter] into a sync map so callers in
    // initState / cell-commit paths can read it without awaiting. Only while
    // [future] is still the cached one: a build that [invalidateFormatter] or
    // [invalidateAllFormatters] has since replaced or dropped must not land
    // its older read over the newer one (or over a sign-out).
    // `then<void>` with block bodies: the old `onError: (_) =>
    // _formatterCache.remove(companyId)` returned the failed future itself,
    // which re-raised the error on a future nobody listens to.
    future.then<void>(
      (f) {
        if (identical(_formatterCache[companyId], future)) {
          _formatterReady[companyId] = f;
        }
      },
      onError: (Object _) {
        if (identical(_formatterCache[companyId], future)) {
          _formatterCache.remove(companyId);
        }
      },
    );
    return future;
  }

  final Map<String, Formatter> _formatterReady = {};

  /// Sync accessor for an already-resolved [Formatter]. Returns null if
  /// [formatterFor] hasn't been called yet (or its first build is still in
  /// flight). While an [invalidateFormatter] rebuild is in flight it is the
  /// previous one.
  /// Used by inline-edit widgets that need locale-aware parsing on
  /// the very first keystroke (e.g. comma-decimal users typing into
  /// the line-item table) without paying for an async fetch each
  /// build.
  Formatter? formatterIfReady(String companyId) => _formatterReady[companyId];

  Future<Formatter> _buildFormatter(String companyId) async {
    await statics.ensureLoaded();
    final row = await db.companiesDao.byId(companyId);
    var settings = row == null
        ? CompanyFormatSettings.fallback
        : CompanyFormatSettings.fromCompanyJson(
            row.settings.isEmpty
                ? const {}
                : jsonDecode(row.settings) as Map<String, dynamic>,
            languages: statics.languages,
          );
    if (row != null) {
      // first_month_of_year / first_day_of_week / use_comma_as_decimal_place
      // are top-level company columns, not part of the `settings` JSON blob —
      // overlay them from the row so the Formatter (and everything that reaches
      // date_ranges.dart through it) sees the persisted fiscal-year / week-start
      // / decimal-separator values.
      settings = settings.withCompanyColumns(
        firstMonthOfYear: int.tryParse(row.firstMonthOfYear) ?? 1,
        // Deliberately NOT `?? 0`: the server leaves this column blank until
        // the user picks a value, and collapsing that onto 0 makes "never
        // configured" indistinguishable from "explicitly Sunday" — which killed
        // the date-range calendar's locale fallback. See
        // `CompanyFormatSettings.configuredFirstDayOfWeek`; date MATH still
        // reads the non-null `.firstDayOfWeek` getter and gets 0.
        firstDayOfWeek: int.tryParse(row.firstDayOfWeek),
        useCommaAsDecimalPlace: row.useCommaAsDecimalPlace,
      );
    }
    return Formatter(
      settings: settings,
      currencies: statics.currencies,
      countries: statics.countries,
      dateFormats: statics.dateFormats,
    );
  }

  /// Rebuild the cached [Formatter] for [companyId] against fresh state. Call
  /// after writing the company's settings or after a statics refresh. A no-op
  /// for a company no formatter has been built for.
  ///
  /// Rebuilds rather than only dropping, and [formatterIfReady] keeps the
  /// previous formatter until the new one lands (invoiceninja/app#251). Edit
  /// screens read [formatterIfReady] on every build, so emptying it left every
  /// date field in the app with no formatter — shown and parsed as ISO
  /// `yyyy-MM-dd` — until something else happened to call [formatterFor],
  /// which for a user staying on screens already open was never.
  void invalidateFormatter(String companyId) {
    final built =
        _formatterCache.remove(companyId) != null ||
        _formatterReady.containsKey(companyId);
    if (built) unawaited(formatterFor(companyId));
  }

  /// Drop every cached [Formatter]. Called on logout (via [Services.build]'s
  /// teardown path) so a subsequent login can't observe the previous user's
  /// company-currency settings.
  void invalidateAllFormatters() {
    _formatterCache.clear();
    _formatterReady.clear();
  }

  final Map<String, Future<Formatter>> _formatterCache = {};

  /// Give back what can be rebuilt on demand — every entity repository's
  /// decoded records (`BaseEntityRepository.clearDecodedRows`). Called when
  /// the OS reports memory pressure (`MemoryPressureObserver`, `main.dart`):
  /// the lists decode their rows again from Drift as they next read them.
  void releaseMemory() => _releaseMemory?.call();

  /// Set by [build], where the repositories are in reach.
  void Function()? _releaseMemory;

  /// Construct the full graph. The DB is passed in so `main.dart` can pick
  /// the open-with-recovery code path and surface a banner if needed.
  static Services build({
    required AppDatabase db,
    TokenStorage? tokenStorage,
    BiometricService? biometricService,
    DeviceContactsService? deviceContactsService,
    ConnectivityWatcher? connectivityWatcher,
    http.Client? httpClient,
    // Off unless the app asks: a test or harness that builds the graph must
    // never open a socket to the hosted server (docs/realtime-updates.md).
    bool realtimeUpdates = false,
    // Likewise only `main.dart`: a change that could not be sent would leave
    // the retry timer pending in every other build of the graph.
    bool timedRetries = false,
    // Off unless the app asks, for the same reason: a harness must never
    // overwrite the widgets on the machine it runs on, nor reach a channel
    // `flutter_test` has not registered (docs/home-screen-widgets.md).
    bool homeWidgets = false,
    // Off unless the app asks, for the same reason: a harness must never get
    // the mobile-app promo over the screen it is driving, nor its sidebar card.
    bool mobileAppPromote = false,
    // Off unless the app asks, for the same reason: a harness must never get
    // a review sheet or card over the screen it is driving
    // (docs/review-prompt.md).
    bool reviewPromptAutoAsk = false,
    // Off unless the app asks: a harness must never reach the store SDK,
    // whose purchase stream throws on desktop and web and whose channels
    // `flutter_test` has not registered.
    bool storePurchases = false,
    // The web page's referral code and campaign tags, read once at boot
    // (`main.dart`) and sent with a sign-up (docs/signup-attribution.md).
    SignupAttribution signupAttribution = SignupAttribution.none,
    DiagnosticsLog? diagnosticsLog,
    DebugCaptureStore? debugCaptureStore,
    // Only `main.dart`, on a launch for the timer notification's drain
    // (docs/timer-everywhere.md): each company activation's foreground work
    // and the realtime socket wait for the app to be opened.
    bool backgroundLaunch = false,
    // A test's stand-in for the platform bridge: home widgets on, with a
    // bridge that answers like a phone's (docs/home-screen-widgets.md).
    @visibleForTesting HomeWidgetBridge? homeWidgetBridge,
    // Off unless the app asks: a harness must never write the device's
    // search index on the machine it runs on (docs/system-search.md).
    bool systemSearch = false,
    @visibleForTesting SystemSearchBridge? systemSearchBridge,
  }) {
    final foregroundGate = ForegroundGate(background: backgroundLaunch);
    final passwordCache = PasswordCache();
    final tokenStore = tokenStorage ?? defaultTokenStorage();
    // Built at the end of this factory and returned directly, so the closures
    // below capture it via `late final` — they only run at runtime, long after
    // assignment (mirrors the "instance doesn't exist yet in build" handling
    // documented at the top of this file).
    late final Services services;
    // Built before everything that reads a preference, and handed to the
    // disposer so a data wipe forgets the account preferences in memory too.
    final devicePrefs = DevicePrefsStore(db);
    // Before the first HTTP client: both of the app's own clients consult it
    // when a handshake fails.
    final certificateTrust = CertificateTrustStore(prefs: devicePrefs);
    // Every request goes through it: a self-hosted server behind a
    // Cloudflare zone that challenges visitors answers with "Verify you are
    // human" instead of JSON (docs/cloudflare-challenge.md). On the web it
    // only recognises the challenge — the browser holds the clearance, so
    // nothing is ever replayed there. Not around a client a test hands in.
    final cloudflare = CloudflareClearanceStore();
    final authTransport =
        httpClient ?? CloudflareClearanceClient(http.Client(), cloudflare);
    final apiTransport =
        httpClient ??
        CloudflareClearanceClient(createDefaultHttpClient(), cloudflare);
    final authService = AuthService(
      httpClient: authTransport,
      certificateTrust: certificateTrust,
      attribution: signupAttribution,
      installChannel: resolveInstallChannel,
    );
    // Never deletes a copy an outbox upload still names.
    final sharedIntakeFiles = SharedIntakeFiles(
      referencedPaths: db.outboxDao.referencedLocalPaths,
    );
    final auth = AuthRepository(
      db: db,
      authService: authService,
      tokenStorage: tokenStore,
      passwordCache: passwordCache,
      disposer: LocalDataDisposer(
        db,
        prefs: devicePrefs,
        // A wipe also takes the copies of files shared into the app — except
        // a share still waiting for the sign-in that triggered the wipe.
        onWipeAll: () async {
          await sharedIntakeFiles.purgeAll(
            except: services.sharedFiles.heldPaths,
          );
          // The widgets' copy of the figures goes with the data it came from,
          // and so do the Stops queued against it.
          await services.homeWidgets?.signOut(dropCommands: true);
          // And the device's search index (docs/system-search.md).
          await services.systemSearch?.purge();
        },
        // A company purged from this device leaves the device's search now.
        onWipeCompany: (companyId) async =>
            services.systemSearch?.forgetCompany(companyId),
      ),
    );
    // Read at the moment a credential is needed, so a company switch or a
    // flipped "Require password with social login" applies to the next ask.
    passwordCache.subject = () => auth.session.value?.passwordSubject;
    final serverVersion = ValueNotifier<String?>(null);
    final clientTooOld = ValueNotifier<({String minRequired, String current})?>(
      null,
    );
    final debugStore = debugCaptureStore ?? DebugCaptureStore();
    final debugPanelRevealed = ValueNotifier<bool>(false);
    // Why the session ended, for the sign-in screen — written by the 401
    // closure below and by the web's idle timeout.
    final signOutNotice = SignOutNotice(
      prefs: devicePrefs,
      credentials: auth.credentials,
    );
    final whatsNew = WhatsNewController(
      prefs: devicePrefs,
      // A note limited to hosted or to self-hosted servers reaches only that
      // kind of session (docs/whats-new-dialog.md).
      isHosted: () => auth.session.value?.isHosted,
    );
    final spellCheck = SpellCheckController(prefs: devicePrefs);
    final webAppBanner = WebAppBannerController(prefs: devicePrefs);
    final showSeconds = ShowSecondsController(prefs: devicePrefs);
    final lockAfterInactivity = LockAfterInactivityController(
      prefs: devicePrefs,
    );
    final alwaysShowScrollbars = AlwaysShowScrollbarsController(
      prefs: devicePrefs,
    );
    final privateNotesTone = PrivateNotesToneController(prefs: devicePrefs);
    final documentThumbnails = DocumentThumbnailsController(prefs: devicePrefs);
    final downloadsFolder = DownloadsFolderController(prefs: devicePrefs);
    final afterEmailing = AfterEmailingController(prefs: devicePrefs);
    final mobileAppPromo = MobileAppPromoController(
      prefs: devicePrefs,
      promote: mobileAppPromote,
      whatsNew: whatsNew,
      // A phone runs the reverse promo, the desktop app, on the same
      // schedule under a key of its own (docs/desktop-app-promo.md).
      prefKey: Env.isMobile
          ? DevicePrefKeys.desktopAppPromo
          : DevicePrefKeys.mobileAppPromo,
    );
    // The repo that tells the server a user was welcomed is built further
    // down; the closure only runs once a Welcome has been seen.
    late final UserSettingsRepository welcomeUserSettings;
    final welcome = WelcomeController(
      prefs: devicePrefs,
      currentUserKey: () {
        final s = auth.session.value;
        if (s == null || s.userId.isEmpty) return null;
        return welcomeUserKey(s.baseUrl, s.userId);
      },
      onWelcomed: () async {
        final companyId = auth.session.value?.currentCompanyId ?? '';
        if (companyId.isEmpty) return;
        await welcomeUserSettings.patchSettings(
          companyId: companyId,
          patch: {
            kWelcomeSettingsKey: {
              'v': 1,
              'at': DateTime.now().millisecondsSinceEpoch,
            },
          },
        );
      },
      onSeen: whatsNew.markSeen,
    );
    final reviewPrompt = ReviewPromptController(
      prefs: devicePrefs,
      autoAsk: reviewPromptAutoAsk,
      whatsNew: whatsNew,
      // Despite the name, any prompt that showed recently: the promo, or the
      // first-run Welcome (docs/first-run-welcome.md).
      promoShownRecently: (t) =>
          mobileAppPromo.holdsBackPromptsAt(t) || welcome.holdsBackPromptsAt(t),
    );
    mobileAppPromo.heldBackBy = (t) =>
        reviewPrompt.holdsBackPromptsAt(t) || welcome.holdsBackPromptsAt(t);
    // Assigned a few lines below; the `onUnauthorized` closure captures the
    // variable (not its value) and only ever runs once a request has come
    // back 401 — long after construction completes.
    late final SyncRepository sync;
    // `late` so that closure can name the request that ended the session.
    late final ApiClient apiClient;
    apiClient = ApiClient(
      credentials: auth.credentials,
      passwordCache: passwordCache,
      // A 401 ends the session involuntarily (token revoked, "end all
      // sessions" on another device, removed from the company). The default
      // `logout()` is DESTRUCTIVE — it wipes the whole Drift database, and
      // `outbox` is one of the tables — so handing `auth.logout` straight to
      // ApiClient silently destroyed every queued offline edit.
      //
      // Always preserve on this path. An involuntary 401 is the same user,
      // who will almost certainly sign straight back in; destroying their
      // local data over a server-side token change is not a trade worth
      // making, and it used to happen whenever `hasUnsyncedWork()` said false.
      // The cross-user-leak protection does NOT depend on the wipe:
      // `onSessionReset` and `onBeforeLogout` (which carries the
      // `clearPeekCache` / `invalidateAllFormatters` fan-out below) both run
      // on the preserve path too. Only `onBeforeDataWipe` is
      // destructive-path-only — contacts sync and the recently-viewed list,
      // which should survive a re-lock and which a DIFFERENT user's sign-in
      // still clears through `_wipeIfIdentityChanged` — and so is forgetting
      // the account preferences (menu, Tasks layout, hide-empty-panels),
      // which only the wipe does.
      // `logout()` still writes the re-lock gate, so re-entry requires
      // re-auth.
      onUnauthorized: () => endRejectedSession(
        deadToken: () => apiClient.lastSessionRejectionWasDeadToken,
        detail: () => apiClient.lastSessionRejection,
        record: signOutNotice.record,
        logout: auth.logout,
      ),
      // Consulted first: a 401 under a company token the user *just* switched
      // into fails the switch (roll back + heal) instead of the session.
      onUnauthorizedCandidate: auth.handleUnauthorized,
      onAuthenticatedResponse: auth.markCredentialProven,
      onServerVersion: (v) => serverVersion.value = v,
      onClientTooOld: (info) => clientTooOld.value = info,
      httpClient: apiTransport,
      debugCaptureStore: debugStore,
      certificateTrust: certificateTrust,
    );
    // Close the construction cycle: auth.addCompany uses apiClient to POST
    // /companies + GET /refresh; apiClient already reads auth.credentials.
    auth.apiClient = apiClient;
    // Empty mutable shell — populated below once entity repos exist. The
    // sync engine can be built without a registry filled in yet because
    // dispatch only fires inside [drainOnce], which won't run until after
    // construction completes.
    final registry = EntityRegistry({});
    sync = SyncRepository(db: db, registry: registry)
      ..timedRetries = timedRetries;
    // Wired into every BaseEntityRepository's onEnqueued so a mutation
    // drains as soon as it lands in the outbox (instead of sitting until
    // the next user-driven trigger). Fire-and-forget — drainOnce returns a
    // Future the caller intentionally drops; failures are surfaced via the
    // SyncEvent stream the UI shell already listens to.
    void kickDrain(String companyId) {
      sync.drainOnce(companyId: companyId);
    }

    // Per-entity dispatcher registry — populated by [wireEntities] below and
    // by the non-entity blocks (company, user) further down.
    final dispatchers = <EntityType, SyncDispatcher>{};

    final activitiesApi = ActivitiesApi(apiClient);
    final documentVersionsApi = DocumentVersionsApi(apiClient);
    final emailsApi = EmailsApi(apiClient);
    final searchApi = SearchApi(apiClient);
    final documentsApi = DocumentsApi(apiClient);
    // Once an upload is sent, the app-owned copy behind it (a share, or a
    // photo taken or picked on a phone) has done its job.
    Future<void> onDocumentUploaded(UploadSource source) async {
      final path = SharedIntakeFiles.localPathOf(source);
      if (path != null) await sharedIntakeFiles.deleteUploaded(path);
    }

    // Build every CRUD-list entity (api + repository + sync dispatcher
    // registration). One block per entity lives in services_entity_wiring.dart
    // — see the file header for the rationale. Adding a new entity touches
    // that file plus kWiredEntityModules; services.dart stays untouched.
    final entities = wireEntities(
      EntityWiringContext(
        apiClient: apiClient,
        db: db,
        activitiesApi: activitiesApi,
        documentsApi: documentsApi,
        emailsApi: emailsApi,
        kickDrain: kickDrain,
        dispatchers: dispatchers,
        onDocumentUploaded: onDocumentUploaded,
        resolveDocumentSource: sharedIntakeFiles.resolve,
        // Bound late: `services` is assigned once built below.
        reviewCount: (companyId) =>
            reviewInboxCount(services.reviewInbox, companyId),
      ),
    );
    // Bind every repo to the live active company. `ApiClient` resolves
    // credentials from a notifier at request-build time and takes no company
    // parameter, so a page fetched for company A can come back after a switch
    // to B — under B's token — and be stamped `company_id = A`. This closure is
    // the one thing that ties the two together; see
    // `BaseEntityRepository.companyStillActive`. Set post-construction rather
    // than threaded through ~30 constructors.
    String? liveCompanyId() => auth.credentials.value?.companyId;
    for (final repo in entities.repos.values) {
      repo.activeCompanyId = liveCompanyId;
    }
    // A design this app saved before 2026-10-08 carries `blocks: []`, which
    // the server prints as a blank page. The repository re-saves one it sees,
    // behind the server's own gate for the PUT: edit permission and a paid or
    // trialing plan, in the active company only.
    entities.designs.mayHealDesigns = (companyId) {
      final s = auth.session.value;
      if (s == null || s.currentCompanyId != companyId) return false;
      return s.hasProAccess && (s.currentCompany?.can('edit_design') ?? false);
    };
    // Same binding for the drain: a pass that outlives a company switch would
    // otherwise dispatch the old company's mutations under the new token.
    sync.activeCompanyId = liveCompanyId;
    final companiesApi = CompaniesApi(apiClient);
    final companyRepo = CompanyRepository(
      db: db,
      api: companiesApi,
      onEnqueued: kickDrain,
      // Drop the memoized per-company Formatter after a settings write so a
      // Date Format / currency / decimal-separator change takes effect
      // without a logout/restart. Also recompute the app locale so a
      // Localization → Language change re-localizes the app on save (React
      // parity) without waiting for the next login/refresh.
      onSettingsWritten: (companyId) {
        services.invalidateFormatter(companyId);
        services.appLocale.onSettingsWritten();
        // Re-WARM, not invalidate: the settings mirror is a first-frame seed,
        // so clearing it would guarantee the layout jump it exists to prevent.
        // This fires after the `updateCompany` transaction commits, so the
        // re-read sees the new blob. Covers the likeliest way `lock_invoices`
        // ever changes — the user changing it in this app.
        unawaited(services.settings.resolved(companyId: companyId));
      },
    );
    // Re-fetches after a write whose reply was lost, and for the Outbox's
    // Check on a change that may have been sent (`SyncRepository.recheck`).
    // Neither the company nor a user is an entity repo: the company is
    // fetched whole (`applyEchoTemplate` keeps a queued settings save), and
    // users arrive with the roster in the `/refresh` envelope — `GET
    // /users/{id}` is 412-gated. Both used to be no-ops, so Check fetched
    // nothing for them.
    sync.refreshRecord = (companyId, type, id) async => switch (type) {
      EntityType.company => companyRepo.refresh(companyId),
      EntityType.user => auth.refresh(),
      _ => entities.repos[type]?.refreshByIds(companyId: companyId, ids: [id]),
    };
    sync.refreshNewest = (companyId, type) async => switch (type) {
      EntityType.user => auth.refresh(),
      _ => entities.firstPagePrefetchers[type]?.call(companyId),
    };
    final quickbooksRepo = QuickbooksRepository(
      apiClient: apiClient,
      auth: auth,
      refreshInvoice: (companyId, id) =>
          entities.invoices.refreshByIds(companyId: companyId, ids: [id]),
    );
    final calendarConnectionRepo = CalendarConnectionRepository(
      apiClient: apiClient,
      auth: auth,
    );
    final terminal = TerminalController(
      repository: TerminalRepository(
        apiClient: apiClient,
        refreshInvoice: (companyId, id) =>
            entities.invoices.refreshByIds(companyId: companyId, ids: [id]),
        refreshClients: (companyId, ids) =>
            entities.clients.refreshByIds(companyId: companyId, ids: ids),
        refreshPayment: (companyId, id) =>
            entities.payments.refreshByIds(companyId: companyId, ids: [id]),
      ),
      platform: const StoreTerminalPlatform(),
      auth: auth,
      prefs: devicePrefs,
    );
    final dashboardApi = DashboardApi(apiClient);
    final dashboardRepo = DashboardRepository(db: db, api: dashboardApi);
    final projectChartsApi = ProjectChartsApi(apiClient);
    final reportsApi = ReportsApi(apiClient);
    final reportsRepo = ReportsRepository(
      api: reportsApi,
      cache: ReportCacheStore(db: db),
    );
    final statics = StaticsRepository(
      db: db,
      service: StaticsService(apiClient),
    );
    final systemApi = SystemApi(apiClient);
    final systemLogs = SystemLogRepository(
      db: db,
      api: SystemLogsApi(apiClient),
    );
    final settings = SettingsRepository(db: db);
    final userSettingsApi = UserSettingsApi(apiClient);
    final userSettingsRepo = UserSettingsRepository(
      db: db,
      onEnqueued: kickDrain,
    );
    welcomeUserSettings = userSettingsRepo;
    final usersApi = UsersApi(apiClient);
    final userRepo = UserRepository(
      db: db,
      api: usersApi,
      onEnqueued: kickDrain,
    );
    // Built standalone, so they miss the `entities.repos` loop above.
    userRepo.activeCompanyId = liveCompanyId;
    companyRepo.activeCompanyId = liveCompanyId;
    // Which repository holds a parent's embedded `documents` column, so a
    // change made from the Documents list reaches the record's own tab. Bound
    // here because the company — the one parent built outside
    // `wireEntities` — only exists from this point.
    entities.documents.ownerFor = (type) {
      if (type == EntityType.company) return companyRepo;
      return switch (entities.repos[type]) {
        final EmbeddedDocumentsOwner owner => owner,
        _ => null,
      };
    };
    // Stricter there: a null answer (signed out) blocks the write too — see
    // `DashboardRepository._ensureStillActive`.
    dashboardRepo.activeCompanyId = liveCompanyId;
    reportsRepo.activeCompanyId = liveCompanyId;
    final savedViewsRepo = SavedViewsRepository(
      db: db,
      userSettings: userSettingsRepo,
    );
    final twoFactorApi = TwoFactorApi(apiClient);
    final twoFactorRepo = TwoFactorRepository(api: twoFactorApi, auth: auth);
    final passkeyRepo = PasskeyRepository(api: PasskeyApi(apiClient));
    final passkeyReadiness = PasskeyReadiness();
    final docuNinjaLoginApi = DocuNinjaLoginApi(apiClient);
    final docuNinjaSession = DocuNinjaSession(
      loginApi: docuNinjaLoginApi,
      auth: auth.session,
      companyKeyOf: (companyId) async =>
          (await db.companiesDao.byId(companyId))?.companyKey,
    );
    final docuNinjaClient = DocuNinjaClient(tokens: docuNinjaSession);
    final docuNinjaApi = DocuNinjaApi(docuNinjaClient);
    final gallery = GalleryRepository(GalleryClient());
    final supportApi = SupportApi(apiClient);
    final portalAccessApi = PortalAccessApi(
      apiClient,
      credentials: auth.credentials,
    );
    final smtpApi = SmtpApi(apiClient);
    final templatesApi = TemplatesApi(apiClient);

    // Assemble the registry from the static module specs. Wired modules
    // pick up the dispatcher [wireEntity] registered above. A disabled module
    // keeps its real dispatcher when it has one — `disabled` hides the
    // sidebar / route chrome, not the sync: Designs and Tax Rates are edited
    // from Settings while their specs stay disabled, and the stub turned
    // every save of theirs into a dead outbox row. Only a module with no
    // wiring at all gets the stub that throws if invoked.
    final handlers = <EntityType, EntityHandlers>{};
    for (final spec in kWiredEntityModules) {
      final dispatcher = dispatchers[spec.type];
      assert(
        dispatcher != null,
        'Wired entity ${spec.type} has no dispatcher in services.dart',
      );
      handlers[spec.type] = spec.toHandlers(dispatcher!);
    }
    for (final spec in kDisabledEntityModules) {
      handlers[spec.type] = spec.toHandlers(
        dispatchers[spec.type] ?? DisabledEntityDispatcher(spec.type),
      );
    }
    // Non-entity registrations that exist only for sync (no list/detail UI,
    // not in the sidebar). These don't fit the EntityModuleSpec mould.
    handlers[EntityType.company] = EntityHandlers(
      type: EntityType.company,
      wireName: 'company',
      apiPath: '/api/v1/companies',
      routePath: '/settings/company_details',
      icon: Icons.business,
      sidebarSection: SidebarSection.none,
      dispatcher: CompanySyncDispatcher(
        api: companiesApi,
        repo: companyRepo,
        documentsApi: documentsApi,
        documentMirror: entities.documents,
        onDocumentUploaded: onDocumentUploaded,
        resolveDocumentSource: sharedIntakeFiles.resolve,
      ),
    );
    handlers[EntityType.user] = EntityHandlers(
      type: EntityType.user,
      wireName: kUserSettingsWireName,
      // `'user'` rows (full-user PUTs from Settings > User Details) flow
      // through the same composite dispatcher; see [CompositeUserDispatcher].
      extraWireNames: const [kUserWireName, kUserPreferencesWireName],
      apiPath: '/api/v1/company_users',
      routePath: '/settings/account',
      icon: Icons.person,
      sidebarSection: SidebarSection.none,
      dispatcher: CompositeUserDispatcher(
        userSettings: UserSettingsSyncDispatcher(
          api: userSettingsApi,
          repo: userSettingsRepo,
        ),
        user: UserSyncDispatcher(
          api: usersApi,
          repo: userRepo,
          auth: auth,
          userSettings: userSettingsRepo,
        ),
        outbox: db.outboxDao,
      ),
    );
    registry.replaceAll(handlers, branchOrder: kBranchOrder);

    // Close the second construction cycle: logout needs to halt in-flight
    // sync before wiping Drift; SyncRepository itself reads from Drift only,
    // so it can be built without AuthRepository.
    auth.onBeforeLogout = sync.cancel;
    // Activating a company (login / restore / switch) is the resume point for
    // the sync engine — `cancel()` latches until here, and `logout()` re-arms
    // `_lastActivatedCompanyId` so a re-login always fires this.
    auth.onActiveCompanyChanged = (companyId) {
      sync.resume();
      kickDrain(companyId);
    };
    // Clear app-lifetime per-session repo state on logout so a second user on
    // the same install never inherits it (e.g. the previous user's connected
    // calendar email — cross-user leak).
    auth.onSessionReset = () {
      calendarConnectionRepo.resetSessionState();
      // The DocuNinja token belongs to the user who just left.
      docuNinjaSession.reset();
      // So does what the embedded builder's web view stored (React keeps
      // the DocuNinja token in localStorage); the screen clears it on close,
      // and this covers an app killed with it open.
      unawaited(clearDocuNinjaWebStorage());
      // A deliberate sign-out: a share held at the gate, and a create draft
      // staged but never opened, belonged to the account that just left.
      // (The identity-change wipe doesn't run this — see `endSession`.)
      services.sharedFiles.dropHeld();
      services.clearStagedCreateDraft();
      // How many records the last user could see is not the next user's.
      services.relatedTabCounts.clear();
      // Which server lacks `charts/entity_totals` is the last session's.
      services.listTotals.resetSessionState();
    };
    // The calendar connection lives on `company_user.settings`, i.e. per
    // (user, company) — so it is stale after a company switch too, not just
    // after a logout. `connectionState` is an app-lifetime ValueNotifier and
    // `loadStatus()`'s `??=` is deliberately non-clobbering, so a failed status
    // read on the new company left company A's connected account on screen
    // indefinitely, with a Disconnect button that acted on company B.
    final priorOnActiveCompanyChangedForCalendar = auth.onActiveCompanyChanged;
    auth.onActiveCompanyChanged = (companyId) {
      calendarConnectionRepo.resetSessionState();
      // Another company's documents: nothing to reopen, and bytes to free.
      services.pdfRenders.clear();
      // Nor a draft staged for a form that never opened: the new company's
      // would open on it.
      services.dropStagedCreateDraft();
      // Each Invoice Ninja company pairs with its own DocuNinja company and
      // token, picked by company_key.
      docuNinjaSession.reset();
      // A card reader is connected under one company's Stripe account. On an
      // iPhone, Tap to Pay on iPhone is then warmed up for the company, once
      // the frame after the switch has drawn (App Review 1.5).
      // A card declined while nobody was watching (the app closed
      // mid-charge) is told once, after the same reset: never while a charge
      // is being answered.
      unawaited(
        terminal.reset().then((_) {
          unawaited(services.terminalDeclineNotices.sweep(companyId));
          return terminal.warmUpAfterFirstFrame(companyId);
        }),
      );
      priorOnActiveCompanyChangedForCalendar?.call(companyId);
    };
    // Fan-out the bundled per-entity arrays the /refresh envelope carries
    // alongside the company. Each [wireEntities] block contributes its own
    // applier to [entities.bundleAppliers]; this loop runs them in order.
    auth.onPersistBundles =
        ({required companyId, required company, required fullSync}) async {
          // A full sync re-writes the companies row from the envelope. Re-lock
          // the Account-Management gate so it matches the fresh-session state
          // (nothing canonically fetched yet) — conservative rather than
          // load-bearing now that the envelope carries every top-level column
          // and the re-seed prunes instead of wiping (issue #29).
          if (fullSync) companyRepo.markCanonicalStale(companyId);
          // Seed the full company roster so assigned-user ids resolve to names
          // in list tables / detail / pickers. Upsert-only, cursor-neutral —
          // the User Management list keeps its own paginated GET /users sync.
          await userRepo.applyBundle(
            companyId: companyId,
            bundle: company.users,
          );
          for (final apply in entities.bundleAppliers) {
            await apply(
              companyId: companyId,
              company: company,
              fullSync: fullSync,
            );
          }
          // Then the browsable tables' DELTA top-up. Same transaction, so a
          // refresh that actually changed something is still one commit and
          // one watch-fire wave; the entity tables are untouched on a quiet
          // tick, because every applier short-circuits on an empty array. Each
          // is wrapped in `_deltaOnly`, so this whole loop is a no-op on a full
          // sync. invoiceninja/app#170.
          //
          // Isolated per entity, unlike the reference bundles above. The whole
          // hook runs inside ONE `_db.transaction` whose only try/catch sits
          // OUTSIDE it (`_persistAndActivate`), so an uncaught throw here would
          // roll back the reference bundles and the user roster too — settings
          // silently stop updating because one entity's payload was malformed.
          // `applyBundleUpsertOnly` opens a nested transaction (a SAVEPOINT),
          // so catching here rolls back exactly the failing entity. Mirrors
          // `resyncAllEntities`, which collects per-entity failures rather than
          // aborting the pass, and names the entity for the same reason.
          //
          // A failure is reported back (`false`), so the auth layer keeps the
          // company's watermark and the next refresh asks for this window again
          // — the lost rows are not lost for good (invoiceninja/app#208).
          return runRefreshDeltaAppliers(
            entities.refreshDeltaAppliers,
            companyId: companyId,
            company: company,
            fullSync: fullSync,
            log: _servicesLog,
          );
        };
    // Seed the static catalog from the /refresh envelope's `static` blob
    // instead of a separate GET /api/v1/statics. No-op on the empty map a
    // login response or a delta refresh carries; the 7-day TTL keeps the
    // cold-start network fallback in `statics.ensureLoaded()` intact.
    auth.onApplyStatic = statics.applyStatic;
    // Auto-drain on connectivity transitions to online — the offline edits
    // that piled up will all flush as soon as the radio comes back.
    final connectivity =
        connectivityWatcher ??
        // A capture build can be held offline for the user guide's
        // screenshots (`GuideShotFlags`, constant-false in every other
        // build).
        (GuideShotFlags.enabled
            ? GuideShotConnectivity(
                ConnectivityWatcher.live(),
                GuideShotFlags.stayOffline,
              )
            : ConnectivityWatcher.live());
    // Web only: that is the one place `ApiClient` reads the answer (its body
    // probe is blind there — see `offlineMeansUnsent`). Natively the probe
    // cost every drained row a platform call, up to 5 s each when the D-Bus
    // call stalls under Snap, for an answer nothing uses.
    if (kIsWeb) sync.isOnline = () => connectivity.isOnline;
    connectivity.onOnline.listen((_) {
      final companyId = auth.session.value?.currentCompanyId;
      if (companyId == null || companyId.isEmpty) return;
      // Not a plain drain: what failed while offline is waiting out its retry
      // delay, which the network coming back ends.
      unawaited(sync.retryNotSentRows(companyId: companyId));
      // Screens that asked something while offline ask again.
      services.backOnline.fire();
    });
    final theme = ThemeController(prefs: devicePrefs);
    // The theme follows the user across devices (invoiceninja/app#199). Lives
    // for the app's lifetime, held by its listeners on the session and theme.
    AppearanceSyncController(
      session: auth.session,
      userSettings: userSettingsRepo,
      theme: theme,
      prefs: devicePrefs,
    );
    final accentColor = AccentColorController(auth: auth, users: userRepo);
    final locale = LocaleController(prefs: devicePrefs);
    final textScale = TextScaleController(prefs: devicePrefs);
    final listDensity = ListDensityController(prefs: devicePrefs);
    final listColumnWidths = ListColumnWidthsController(prefs: devicePrefs);
    final lineItemHiddenColumns = LineItemHiddenColumnsController(
      prefs: devicePrefs,
    );
    final keyboardShortcuts = KeyboardShortcutsController(prefs: devicePrefs);
    // Resolves the UI locale: device override → active company's
    // settings.language_id → English. Listens to the override + auth.session,
    // and is recomputed on settings save via the onSettingsWritten hook above.
    final appLocale = AppLocaleResolver(
      override: locale,
      auth: auth,
      statics: statics,
      db: db,
    );
    final companyLabels = CompanyLabelOverrides(
      auth: auth,
      company: companyRepo,
      appLocale: appLocale,
      statics: statics,
    );
    final confirmActions = ConfirmActionsController(prefs: devicePrefs);
    final statusTabs = StatusTabsController(prefs: devicePrefs);
    final hideUnverifiedUsers = HideUnverifiedUsersController(
      prefs: devicePrefs,
    );
    final portalLinksNotice = PortalLinksNoticeController(prefs: devicePrefs);
    final tasksView = TasksViewController(prefs: devicePrefs);
    final kanbanPrefs = KanbanPrefsController(prefs: devicePrefs);
    final hideEmptyPanels = HideEmptyPanelsController(prefs: devicePrefs);
    final afterSaving = AfterSavingController(prefs: devicePrefs);
    final printAfterSaving = PrintAfterSavingController(prefs: devicePrefs);
    final defaultItemsTab = DefaultItemsTabController(prefs: devicePrefs);
    final hoursFormat = HoursFormatController(prefs: devicePrefs);
    final hidePeppolStatus = HidePeppolStatusController(prefs: devicePrefs);
    final phoneActions = PhoneActionsController(prefs: devicePrefs);
    final pendingCall = PendingCallController();
    // One instance, shared by the picker (`services.deviceContacts`) and the
    // sync engine below — the native impl caches the device's contacts account,
    // and two of them would probe for it twice.
    final deviceContacts =
        deviceContactsService ?? defaultDeviceContactsService();
    // `late` so the engine can capture the controller that owns it: the
    // controller is the engine's `ContactsSyncGroupStore` (it holds the
    // device-local blob the group ids live in), which makes the reference a
    // cycle. Same deferred-capture shape as the `resync` runner below; the
    // getter only runs during a sync pass, long after this assignment.
    late final ContactsSyncController contactsSync;
    contactsSync = ContactsSyncController(
      prefs: devicePrefs,
      engine: ContactsSyncService(
        device: deviceContacts,
        clients: entities.clients,
        db: db,
        // Read lazily — the statics bundle can land after this point, and a
        // country name missing from an early card would stick until the next
        // time that contact was edited.
        countries: () => statics.countries,
        currentUserId: () => auth.session.value?.userId ?? '',
        groupStore: () => contactsSync,
      ),
    );
    final sidebar = SidebarController(prefs: devicePrefs);
    final sidebarBadgeModes = SidebarBadgeModeController(prefs: devicePrefs);
    final sidebarMenu = SidebarMenuController(prefs: devicePrefs);
    // Captures the deferred `late final Services services` declared above —
    // same pattern as `companyRepo.onSettingsWritten`. The runner only fires on
    // a user action, long after the assignment below.
    final resync = ResyncController(
      runner: ({required companyId, onProgress, isCancelled}) async {
        final failed = await services.syncNow(
          companyId: companyId,
          onProgress: onProgress,
          isCancelled: isCancelled,
        );
        // Freshen the device address book off the back of the pass that just
        // refreshed the data it reads. This is the single choke point for all
        // three Sync surfaces (sidebar button, Device Settings → Data, Account
        // Management → Force full sync), so hooking it here covers them at
        // once. Awaited, not fire-and-forget, so the Sync spinner still
        // reflects work in progress — but its result can't fail the pass.
        if (contactsSync.enabled && !(isCancelled?.call() ?? false)) {
          // `refreshClients: false` — `syncNow` above already re-downloaded
          // every client. Letting the reconcile refresh again would page the
          // whole client list a second time, back to back, with the Sync
          // spinner up throughout.
          await contactsSync.run(companyId, refreshClients: false);
        }
        return failed;
      },
    );
    final fullDownload = FullDownloadScheduler(
      prefs: devicePrefs,
      resync: resync,
      activeCompanyId: () => auth.session.value?.currentCompanyId,
    );
    // Company-scoped — clears itself off `auth.session` changes, same as the
    // nav history. No `onActiveCompanyChanged` hook needed here.
    final recentlyViewed = RecentlyViewedController(
      db: db,
      session: auth.session,
    );
    final settingsLevel = SettingsLevelController();
    // Reset the settings scope whenever the user logs out or switches
    // company — otherwise the next login would inherit a stale clientId
    // from the previous session and the settings shell would render the
    // banner against a missing target.
    // Foreground delta-refresh pump. Stop it before logout (no ticks while
    // signed out); (re)start it whenever a company becomes active (login,
    // restore, switch). The periodic timer is also paused/resumed on
    // app background/foreground by `SyncLifecycleObserver`.
    final refreshScheduler = RefreshScheduler(
      auth: auth,
      // Each tick, also drain the active company's outbox so rows parked on
      // backoff after a transient failure retry while the app stays
      // continuously online + foregrounded.
      onTick: () {
        final companyId = auth.session.value?.currentCompanyId;
        if (companyId != null && companyId.isNotEmpty) kickDrain(companyId);
      },
    );
    // Follows `auth.credentials` on its own (login, switch, rollback, logout);
    // the lifecycle observer pauses it in the background.
    final realtime = RealtimeService(
      auth: auth,
      api: apiClient,
      scheduler: refreshScheduler,
      companyKeys: (companyId) =>
          companyRepo.watchCompany(companyId).map((c) => c?.companyKey ?? ''),
      enabled: realtimeUpdates,
    );
    connectivity.onOnline.listen((_) => realtime.onOnline());
    // A launch for the timer's drain opens no socket until the app is opened.
    if (!foregroundGate.isOpen) {
      realtime.pause();
      foregroundGate.whenOpen(realtime.resume);
    }
    // DocuNinja's own socket (docs/docuninja.md § Live updates), on the same
    // opt-in: it follows the DocuNinja session and lives as long as the app.
    if (realtimeUpdates) {
      final docuNinjaRealtime = DocuNinjaRealtime(
        session: docuNinjaSession,
        client: docuNinjaClient,
      );
      connectivity.onOnline.listen((_) => docuNinjaRealtime.onOnline());
    }
    final priorOnBeforeLogout = auth.onBeforeLogout;
    auth.onBeforeLogout = () async {
      // Logout wipes every Drift table, and the remaining entities of an
      // in-flight download would keep writing rows into it behind the login
      // screen. Synchronous and cooperative — see `ResyncController.cancel`:
      // this stops the *next* entity, not the one already paging, so it
      // narrows the window rather than closing it.
      resync.cancel();
      // And no new full download may start while the logout drains the
      // outbox: the session is still set then, so a scheduled check would see
      // the same company and an idle controller.
      fullDownload.stop();
      // Same cooperative stop for a reconcile in flight — it writes to the
      // link table, which is about to be wiped.
      contactsSync.cancel();
      settingsLevel.reset();
      refreshScheduler.stop();
      sync.stopRetries();
      services.toasts.clearAll();
      services.shortcutHints.reset();
      // Recently-viewed is NOT reset here but in `onBeforeDataWipe` below:
      // this hook also runs on the 401 / idle re-lock path, where the same
      // user comes straight back and their recents (still in the kept
      // nav_state) should be there when they do.
      // A deep link held at the signed-out / locked gate belongs to the
      // account that was signed in when it arrived. Replaying it into the next
      // session would navigate the new user by the old one's ids.
      services.deepLinks.reset();
      // A declined card payment found but not yet told belongs to them too;
      // it is still pending, and found again when they are back.
      services.terminalDeclineNotices.reset();
      // Abort a share being handled. One HELD at the gate survives: it was
      // shared while signed out, so it belongs to whoever signs in next — and
      // this hook also runs when a different identity signs in and the local
      // data is wiped. A deliberate sign-out drops it in `onSessionReset`.
      services.sharedFiles.endSession();
      // Per-record activity feeds are cached in memory on the ActivitiesApi
      // singleton, which outlives a logout. Those rows carry comment bodies,
      // author names and IP addresses — strictly more than the display names
      // the peek caches below hold — so a second user on this install must not
      // inherit them. `clearCache` also bumps a generation, so a request still
      // on the wire can't write the outgoing user's rows back afterwards.
      activitiesApi.clearCache();
      // Same cross-user argument: these rows carry document totals and the
      // ids of whoever made each change.
      documentVersionsApi.clearCache();
      // And how many records the outgoing user could see under each record.
      // Here as well as in `onSessionReset`: this hook is the one every
      // session end passes through, the identity-change wipe included.
      services.relatedTabCounts.clear();
      // And the documents themselves, as rendered PDFs.
      services.pdfRenders.clear();
      // Same argument for a call parked mid-dial: it names a record in the
      // outgoing user's company, and offering to log it after a different user
      // signs in would file a note against ids they never saw.
      services.pendingCall.clear();
      // Device preferences are NOT reset here: this hook also runs on the idle
      // re-lock / 401 path, which keeps local data. The account ones (the main
      // menu, the Tasks layout, "Hide empty panels", …) are forgotten by the
      // data wipe itself — `LocalDataDisposer.wipeAll` → `devicePrefs` — and
      // every controller follows the store back to its default.
      // Drop every repo's first-frame seed cache. Those hold display names —
      // user data — and a second user signing in on the same install must not
      // inherit the previous one's. Also `invalidateAllFormatters`, whose doc
      // has always claimed it was called here but which had no caller at all.
      for (final repo in entities.repos.values) {
        repo.clearPeekCache();
      }
      userRepo.clearPeekCache();
      // Built standalone, so it isn't in `entities.repos` above.
      companyRepo.clearPeekCache();
      services.invalidateAllFormatters();
      // Client-level setting overrides are user data.
      services.settings.clearResolvedCache();
      // Every session end — a 401 and an idle re-lock included — leaves the
      // home-screen widgets saying "Sign in". It keeps a Stop queued for the
      // outgoing user, who is the one coming back after a 401; a data wipe
      // drops it (`onWipeAll` above). Cancels a pending write first, so a
      // late one can't put the figures back. After the in-memory clears: it
      // waits on the native side (bounded), and nothing above should wait
      // behind it.
      await services.homeWidgets?.signOut();
      // Every session end empties the device's search index, the 401 path
      // included: while the app waits for the user to sign back in, their
      // records must not stay searchable outside it. A pass in flight is
      // stopped first, and nothing is indexed until a session starts
      // (docs/system-search.md § Privacy).
      await services.systemSearch?.endSession();
      // The card reader's session belongs to the outgoing user's company.
      // Waits (bounded) for a card charge in flight to be answered first.
      await terminal.reset();
      if (priorOnBeforeLogout != null) await priorOnBeforeLogout();
    };
    // Only on the destructive paths (a destroy logout, a different identity's
    // wipe at sign-in) — an idle-timeout re-lock keeps the database (and
    // therefore the link table and the recents), so the user's synced cards
    // should survive it rather than being deleted and rebuilt on re-entry.
    auth.onBeforeDataWipe = () async {
      // First, and unconditionally: App-lifetime recents survive a logout
      // otherwise — the map is only ever cleared inside `restore()` (boot), and
      // it is keyed by company, which makes cross-company isolation structural
      // but does nothing for the cross-user case, where the company id is the
      // same. Without this, the next user's command palette lists the previous
      // user's records and re-persists them into the just-wiped nav_state.
      // Here rather than in `onBeforeLogout` because this hook runs exactly
      // when the data goes — a destructive sign-out, or a different identity
      // signing in over kept data — and not on a 401 re-login by the same
      // user, which used to lose their recents for nothing.
      services.recentlyViewed.reset();
      // Needs the link table, which the wipe is about to destroy. (The account
      // preferences — the main menu, the Tasks layout, … — need no hook: the
      // wipe forgets them in the store, and each controller follows it.)
      await contactsSync.removeAllCompanies();
    };
    final priorOnActiveCompanyChanged = auth.onActiveCompanyChanged;
    auth.onActiveCompanyChanged = (companyId) {
      settingsLevel.reset();
      services.toasts.forgetUndos();
      refreshScheduler.start();
      sync.startRetries();
      priorOnActiveCompanyChanged?.call(companyId);
      // Fire-and-forget: pull the first page of every workspace-sidebar
      // entity so the count badges populate before the user opens each
      // list. Errors are caught + logged per entity so a 401 / network
      // blip can't take down login.
      // Cancel a Sync pass that is mid-sweep: `resyncAllEntities` walks ~20
      // entities sequentially with `companyId` bound at call time, but each
      // request picks up whatever token is live when it is *sent* — so a pass
      // that survives a switch fetches the new company's records and files them
      // under the old company's id. `ResyncController` used to say a pass
      // "deliberately survives a company switch (its writes are all company_id
      // scoped)"; being company_id-scoped is exactly what made the corruption
      // silent.
      resync.cancel();
      // "Keep all data on this device": the company just activated is
      // downloaded in full once launch's own fetches have gone out.
      fullDownload.companyActivated(companyId);
      // Likewise abandon a prefetch sweep for the company we just left. The
      // 401-rollback path makes this reachable with no user action at all:
      // switching A→B starts sweep B, B's token 401s, the rollback re-activates
      // A and starts sweep A — leaving sweep B's queued jobs to run under A's
      // token, writing into `company_id = B`.
      unawaited(
        _prefetchSidebarOnCompanyChange(
          entities,
          companyId,
          isStale: () => auth.credentials.value?.companyId != companyId,
          // The first sweep is the last of launch's network work, so its end
          // is when the deferred script fonts may relayout the app.
        ).whenComplete(ScriptFonts.launchSettled),
      );
      // Warm the per-company Formatter cache so `formatterIfReady` is reliably
      // non-null on every screen (product edit, tax-rate edit, …) instead of
      // silently falling back to dot-decimal / default formats while the
      // future resolves. Memoized + non-blocking; the company row and statics
      // are already loaded by the time this hook fires.
      unawaited(services.formatterFor(companyId));
      // Warm the settings cascade for the same reason, so
      // `SettingsRepository.resolvedIfReady` can answer on the FIRST invoice
      // opened in a session rather than the second. Without it the invoice
      // lock banner resolves two Drift reads after mount and pushes the whole
      // detail header down. Memoized layers + non-blocking; the company row is
      // already loaded by the time this hook fires.
      unawaited(services.settings.resolved(companyId: companyId));
      // Rows stored before v16 have no `contact_search` yet.
      unawaited(_fillContactSearch(db, companyId));
      // Tags aren't bundled into the login envelope, so refresh them per
      // company here (both entity types). Fire-and-forget; the picker +
      // Settings → Tags read from the resulting `tags` Drift table. The
      // `_lastActivatedCompanyId` guard fires this once per actual change.
      // Guard the failure: a fire-and-forget refresh that throws (offline,
      // or the fail-fast test client) must not surface as an unhandled async
      // error — it's retried on the next company activate.
      unawaited(
        entities.tags
            .refreshAll(companyId: companyId)
            .catchError(
              (Object e, StackTrace s) => _servicesLog.fine(
                'tag prefetch failed (non-fatal; retried on next activate)',
                e,
                s,
              ),
            ),
      );
    };
    // A launch for the timer's drain (docs/timer-everywhere.md): the restore's
    // activation only lets the outbox send — the drain's own rows — and the
    // rest of it (the refresh pump, the prefetches, the full download, …)
    // runs once the app is opened, for the company active then.
    if (!foregroundGate.isOpen) {
      auth.onActiveCompanyChanged = activationAfter(
        foregroundGate,
        whenForeground: auth.onActiveCompanyChanged,
        meanwhile: sync.resume,
        current: () => auth.session.value?.currentCompanyId,
      );
    }
    // Follows the session from here on: StoreKit hands over its pending
    // transactions only to a listener, and Play refunds a purchase nobody
    // acknowledges within three days.
    final purchases = storePurchases
        ? (PurchaseDelivery(apiClient: apiClient, auth: auth)..start())
        : null;
    // The device's search (Spotlight), opt-in (docs/system-search.md). The
    // switch exists everywhere, so a sign-out forgets it on every platform;
    // the indexer only where there is a device search and the app asked.
    final systemSearchEnabled = DevicePref<bool>(
      devicePrefs,
      DevicePrefKeys.systemSearch,
      fallback: false,
    );
    final searchBridge =
        systemSearchBridge ?? (systemSearch ? SystemSearchBridge() : null);
    SystemSearchIndexer? systemSearchIndexer;
    if (searchBridge != null && searchBridge.supported) {
      final reads = SystemSearchReads(db);
      systemSearchIndexer = SystemSearchIndexer(
        bridge: searchBridge,
        enabled: systemSearchEnabled,
        session: auth.session,
        lockMinutes: lockAfterInactivity,
        readPage: reads.page,
        // The custom-scheme record link: what the item is called and what a
        // tap opens, through `DeepLinkRouter` like any other link.
        linkFor: (kind, companyId, id) => buildEntityDeepLink(
          handlers: registry[_systemSearchEntityType(kind)],
          entityId: id,
          companyId: companyId,
        ),
        dateFormatterFor: (companyId) async {
          final formatter = await services.formatterFor(companyId);
          return (String iso) => formatter.date(iso);
        },
        syncProgress: resync,
        syncRunning: () => resync.isRunning,
        syncFinished: resync.lastCompletion,
        dataChanges: db
            .tableUpdates(TableUpdateQuery.onAllTables(reads.tables))
            .map((_) {}),
      );
    }
    // Home-screen widgets: built before `Services` so the closures above can
    // reach them through it.
    final widgetBridge =
        homeWidgetBridge ?? (homeWidgets ? HomeWidgetBridge() : null);
    HomeWidgetPublisher? homeWidgetPublisher;
    HomeWidgetCommands? homeWidgetCommands;
    if (widgetBridge != null && widgetBridge.supported) {
      final fetchRequests = StreamController<void>.broadcast();
      // The same signals the dashboard refetches on. A row it has just fetched
      // is skipped (`maxAge`), so nothing is asked for twice.
      resync.lastCompletion.addListener(() => fetchRequests.add(null));
      realtime.lastRefresh.addListener(() => fetchRequests.add(null));
      final publisher = HomeWidgetPublisher(
        bridge: widgetBridge,
        session: auth.session,
        reader: HomeWidgetReader(
          dashboard: dashboardRepo,
          tasks: entities.tasks,
          clients: entities.clients,
          projects: entities.projects,
          navFilters: () async => (await db.navStateDao.current())?.filtersJson,
          formatterFor: (companyId) => services.formatterFor(companyId),
          startedHere: () =>
              parseTimerStarts(services.timerStartedHere.value).toSet(),
          readPins: () => PinnedTimers.decode(services.pinnedTimersPref.value),
          statusColors: (companyId) async => {
            for (final s
                in await entities.taskStatuses
                    .watchAll(companyId: companyId)
                    .first)
              s.id: s.color,
          },
        ),
        dataChanges: db
            .tableUpdates(
              TableUpdateQuery.onAllTables([db.dashboardCache, db.tasks]),
            )
            .map((_) {}),
        fetchRequests: fetchRequests.stream,
        // Read when the publisher starts, after `services` exists.
        timer: TimerSurfaceSettings(
          enabled: _LateListenable(() => services.timerEverywhere),
          lockScreenNames: _LateListenable(() => services.timerLockScreenNames),
          animate: _LateListenable(() => services.menuBarAnimations),
          stillOnItAfter: _LateListenable(() => services.timerStillOnItAfter),
          keepGoing: _LateListenable(() => services.timerKeepGoing),
          inForm: _LateListenable(() => services.taskInForm),
          pins: _LateListenable(() => services.pinnedTimersPref),
        ),
        // The watch apps' projection (docs/watch-apps.md).
        watch: WatchStateSources(
          results: _LateListenable(() => services.timerWatchResults),
          recordOffers: (block) async {
            final was = services.timerWatchOffers.value;
            final next = recordWatchOffers(
              parseWatchOffers(was),
              block,
              DateTime.now(),
            );
            // Most rebuilds offer what was offered: no write then.
            if (next != was) await services.timerWatchOffers.set(next);
          },
          unsentTaskKeys: () async {
            final companyId = auth.session.value?.currentCompanyId;
            if (companyId == null) return const <String>{};
            return {
              for (final r in await db.outboxDao.pendingRowsForCompany(
                companyId,
              ))
                if (r.entityType == 'task') '$companyId|${r.entityId}',
            };
          },
        ),
      );
      homeWidgetPublisher = publisher;
      widgetBridge.onWatchLook = publisher.watchLook;
      // A deferred stop is announced once per run, not on every resume.
      final toldDeferred = <String>{};
      homeWidgetCommands = HomeWidgetCommands(
        bridge: widgetBridge,
        session: auth.session,
        // A stop from Siri, the Control, the Live Activity, a widget or the
        // watch shows under the panel's Just stopped, with Undo Stop and
        // Resume (docs/mobile-timer-panel.md).
        onStopped:
            ({
              required companyId,
              required taskId,
              required since,
              required stoppedAt,
            }) => services.noteTimerStopped(
              companyId: companyId,
              taskId: taskId,
              since: since,
              stoppedAt: stoppedAt,
            ),
        stopTimer:
            ({
              required companyId,
              required taskId,
              required stopAt,
              required runningSince,
              required only,
              required stillCurrent,
            }) async {
              // The server's copy first: the `runningSince` guard is only as
              // good as what it compares against, and at a cold start the
              // local row can predate a stop-and-restart made on another
              // device — saving the whole time log over it would drop that
              // newer entry. Bounded, and skipped offline: then the local copy
              // is all there is, and the outbox sends the stop when it can.
              // A timer on a task created offline carries its `tmp_` id; its
              // create may have synced since, swapping in the server's id.
              final id = await entities.tasks.resolveId(taskId);
              try {
                await entities.tasks
                    .refreshByIds(companyId: companyId, ids: [id])
                    .timeout(const Duration(seconds: 8));
              } catch (_) {}
              // A sign-out or a company switch during that wait must not have
              // the stop saved — after a wipe it would queue an outbox row for
              // the outgoing user. Kept for the next session instead.
              if (!stillCurrent()) throw const WidgetSessionEndedException();
              return entities.tasks.stopRunningTimer(
                companyId: companyId,
                taskId: id,
                stopAt: stopAt,
                runningSince: runningSince,
                only: only,
              );
            },
        // A quick start from outside the app: the menu bar's own start, at the
        // tap's time. Read first so a second tap, or a start made in the app
        // since, is no news.
        quickStart:
            ({
              required companyId,
              required taskId,
              required startAt,
              required stillCurrent,
              required pin,
            }) async {
              final id = await entities.tasks.resolveId(taskId);
              // A pinned timer's start: its description and Billable, from the
              // device's own pin store (docs/pinned-timers.md).
              final pinned = PinnedTimers.decode(
                services.pinnedTimersPref.value,
              ).named(pin, companyId: companyId, taskId: taskId);
              final before = await entities.tasks
                  .watch(companyId: companyId, id: id)
                  .first;
              if (before?.isRunning ?? false) return QuickStartResult.running;
              if (!stillCurrent()) throw const WidgetSessionEndedException();
              final started = await TaskActions.startInBackground(
                services,
                companyId: companyId,
                taskId: id,
                at: startAt,
                description: pinned?.description,
                billable: pinned?.billable,
                tr: (key) => publisher.translate(key) ?? key,
              );
              return started
                  ? QuickStartResult.started
                  : QuickStartResult.refused;
            },
        reopenTimer:
            ({
              required companyId,
              required taskId,
              required runningSince,
              required only,
            }) async => entities.tasks.reopenStoppedTimer(
              companyId: companyId,
              taskId: await entities.tasks.resolveId(taskId),
              runningSince: runningSince,
              only: only,
            ),
        keepGoing: (command) => services.timerKeepGoing.set(
          recordKeepGoing(
            parseKeepGoing(services.timerKeepGoing.value),
            keepGoingKey(
              command.companyId,
              command.taskId,
              command.runningSince!,
            ),
            command.at,
          ),
        ),
        inForm: () => services.taskInForm.value,
        syncOutbox: (companyId) => sync.flushNow(companyId: companyId),
        unsentFor: (companyId, taskIds) async =>
            (await db.outboxDao.pendingRowsForCompany(companyId))
                .where(
                  (r) => r.entityType == 'task' && taskIds.contains(r.entityId),
                )
                .length,
        onHandled: publisher.reloadTimer,
        // The watch apps (docs/watch-apps.md): a booked answer, a Cancel, and
        // what the phone offered and did, kept for the watch to read.
        answerStart:
            ({
              required companyId,
              required taskId,
              required startAt,
              required answer,
              required bookedStart,
              required stillCurrent,
            }) async {
              final id = await entities.tasks.resolveId(taskId);
              final before = await entities.tasks
                  .watch(companyId: companyId, id: id)
                  .first;
              if (before?.isRunning ?? false) return QuickStartResult.running;
              if (!stillCurrent()) throw const WidgetSessionEndedException();
              final started = await TaskActions.startInBackground(
                services,
                companyId: companyId,
                taskId: id,
                at: startAt,
                answer: TaskClaimFrom.values
                    .where((a) => a.name == answer)
                    .firstOrNull,
                bookedStart: bookedStart,
                tr: (key) => publisher.translate(key) ?? key,
              );
              return started
                  ? QuickStartResult.started
                  : QuickStartResult.refused;
            },
        cancelStart:
            ({
              required companyId,
              required taskId,
              required runningSince,
              bookedStart,
              bookedEnd,
              startedAt,
              restoreStop,
              required only,
            }) async => entities.tasks.cancelStartedTimer(
              companyId: companyId,
              taskId: await entities.tasks.resolveId(taskId),
              runningSince: runningSince,
              bookedStart: bookedStart,
              bookedEnd: bookedEnd,
              startedAt: startedAt,
              restoreStop: restoreStop,
              only: only,
            ),
        lastEntry: (companyId, taskId) async {
          final task = await entities.tasks
              .watch(
                companyId: companyId,
                id: await entities.tasks.resolveId(taskId),
              )
              .first;
          final last = task == null
              ? null
              : sortTimeLog(task.timeLog).lastOrNull;
          return last == null ? null : (start: last.start, stop: last.stop);
        },
        watchOffers: () => parseWatchOffers(services.timerWatchOffers.value),
        watchResults: () => parseWatchResults(services.timerWatchResults.value),
        recordWatchResults: (results) => services.timerWatchResults.set(
          recordWatchResults(
            parseWatchResults(services.timerWatchResults.value),
            results,
            DateTime.now(),
          ),
        ),
        onOutcome: (command, outcome) {
          // A watch's command is the watch's to report (D11, one owner per
          // notification): its result goes back to it, and the phone says
          // nothing of its own.
          if (command.fromWatch) return;
          // Said aloud only where the widget's "syncs when you open Invoice
          // Ninja" did not come true: the timer was changed elsewhere, the
          // stop waits for another company, or it came too late to apply.
          // A Start promised nothing: the app opened on the task, which shows
          // whether it runs. A quick start or an Undo Stop that couldn't be
          // applied did promise: the Lock Screen showed the timer running.
          if (outcome == WidgetCommandOutcome.changedElsewhere ||
              (outcome == WidgetCommandOutcome.expired &&
                  command.kind == WidgetCommandKind.quickStart)) {
            final key = switch (command.kind) {
              WidgetCommandKind.quickStart => 'timer_start_not_applied',
              WidgetCommandKind.undoStop => 'timer_undo_not_applied',
              _ => null,
            };
            final message = key == null ? null : publisher.translate(key);
            if (message != null) {
              services.toasts.info(message);
              return;
            }
          }
          if (command.kind != WidgetCommandKind.stop &&
              command.kind != WidgetCommandKind.stopAll) {
            return;
          }
          final String? message;
          switch (outcome) {
            case WidgetCommandOutcome.changedElsewhere:
              message = publisher.translate('widget_stop_not_applied');
            case WidgetCommandOutcome.expired:
              message = publisher.translate('widget_stop_expired');
            case WidgetCommandOutcome.deferred:
              if (toldDeferred.contains(command.id)) return;
              final waitsFor = command.kind == WidgetCommandKind.stopAll
                  ? command.timers
                        .map((t) => t.companyId)
                        .where(
                          (id) => id != auth.session.value?.currentCompanyId,
                        )
                        .firstOrNull
                  : command.companyId;
              final company = auth.session.value?.companies
                  .where((c) => c.id == waitsFor)
                  .firstOrNull;
              message = publisher.translate('widget_switch_company_to_stop', {
                'company': company?.displayName ?? '',
              });
              // Told once — but only once it could be said: a launch for the
              // notification's drain has no strings yet, and the app opened
              // on the same engine says it then.
              if (message != null) toldDeferred.add(command.id);
            case WidgetCommandOutcome.applied ||
                WidgetCommandOutcome.skipped ||
                WidgetCommandOutcome.discarded ||
                WidgetCommandOutcome.failed ||
                WidgetCommandOutcome.refused:
              return;
          }
          if (message != null) services.toasts.info(message);
        },
      );
    }

    // Rides the delta refresh's own cadence (tick, resume, push) rather than
    // a clock of its own, and reads the activity row the dashboard shares.
    final commentsInbox = CommentsInboxController(
      prefs: devicePrefs,
      session: auth.session,
      watchFeed: dashboardRepo.watchActivities,
      watchFeedFetchedAt: dashboardRepo.watchActivitiesFetchedAt,
      refreshFeed: dashboardRepo.refreshActivities,
      refreshCycles: refreshScheduler.completedRefreshes,
    );

    // A setting's on and off, as any version of the server stores them.
    bool settingOn(Object? value) => switch (value) {
      true || 1 || '1' || 'true' => true,
      _ => false,
    };
    final assistantSelfHosted = ValueNotifier<bool>(false);
    final assistantWrites = ValueNotifier<bool>(false);
    final assistantRecords = AssistantDeviceRecords(
      db,
      // In the conversation's company's scope: after a switch, nothing is
      // fetched under the other company's token.
      refresh: (companyId, type, ids) async {
        final bring = switch (type) {
          'invoice' => entities.invoices.refreshByIds,
          'quote' => entities.quotes.refreshByIds,
          'client' => entities.clients.refreshByIds,
          'recurring_invoice' => entities.recurringInvoices.refreshByIds,
          'payment' => entities.payments.refreshByIds,
          'product' => entities.products.refreshByIds,
          'vendor' => entities.vendors.refreshByIds,
          'expense' => entities.expenses.refreshByIds,
          'project' => entities.projects.refreshByIds,
          'task' => entities.tasks.refreshByIds,
          _ => null,
        };
        if (bring == null || !await connectivity.isOnline) return;
        await RequestScope(
          companyId,
        ).run(() => bring(companyId: companyId, ids: ids));
      },
    );
    final assistant = AssistantController(
      session: auth.session,
      prefs: devicePrefs,
      api: apiClient,
      loadClients: (companyId, ids) async {
        // A client's currency follows the cascade: its own, its group's,
        // the company's. A group this device doesn't hold leaves it
        // unknown, so its rows are never totalled with another currency.
        final groups = <String, GroupSetting?>{};
        final out = <String, AssistantClientInfo>{};
        for (final client in await entities.clients.getByIds(
          companyId: companyId,
          ids: ids,
        )) {
          final groupId = client.groupSettingsId;
          final group = groupId.isEmpty
              ? null
              : groups.containsKey(groupId)
              ? groups[groupId]
              : groups[groupId] = await entities.groupSettings
                    .watchByRealId(companyId: companyId, id: groupId)
                    .first;
          out[client.id] = AssistantClientInfo.resolve(
            // The client's own name, never its display name, which falls
            // back to a contact's name or email (projected to the model).
            name: client.name,
            displayName: client.displayName,
            currencyId: client.currencyId,
            groupId: groupId,
            groupOnDevice: groupId.isEmpty || group != null,
            groupCurrencyId: group?.currencyId,
          );
        }
        return out;
      },
      saveAvailability: db.companiesDao.setAssistantJson,
      companyCurrencyId: (companyId) =>
          services.formatterIfReady(companyId)?.settings.currencyId,
      companyCurrencyCode: (companyId) =>
          services.formatterIfReady(companyId)?.currencyCodeFor(),
      locale: appLocale,
      selfHostedEnabled: assistantSelfHosted,
      writesEnabled: assistantWrites,
      online: connectivity.isOnlineStream,
      turnSocket: realtime,
      currencyPrecision: (companyId, currencyId) =>
          services
              .formatterIfReady(companyId)
              ?.precisionFor(currencyId: currencyId) ??
          2,
      surchargeLabels: (companyId) async {
        final fields = (await companyRepo.get(companyId))?.customFields;
        return [
          for (final slot in const [1, 2, 3, 4])
            surchargeLabel(fields?['surcharge$slot']),
        ];
      },
      loadRecords: assistantRecords.load,
      loadOverdue: assistantRecords.overdue,
      loadIsNew: (companyId) async {
        final me = auth.session.value?.currentCompany;
        if (me == null ||
            me.id != companyId ||
            !me.moduleEnabled(EntityType.invoice) ||
            !me.mayBrowse(EntityType.invoice)) {
          return false;
        }
        return assistantRecords.hasNoInvoices(
          companyId,
          () => RequestScope(companyId).run(
            () => entities.invoices.api
                .count(filters: const {'status': 'active,archived,deleted'})
                .timeout(const Duration(seconds: 8)),
          ),
        );
      },
      deviceTools: (companyId) => AssistantDeviceTools(
        companyId: companyId,
        isActive: () => auth.session.value?.currentCompanyId == companyId,
        handlers: assistantDeviceHandlers(
          () => services.assistant.contextOf?.call(),
        ),
      ),
      refreshClients: (companyId, ids) async {
        if (ids.isEmpty) return;
        try {
          await RequestScope(companyId).run(
            () => entities.clients.refreshByIds(companyId: companyId, ids: ids),
          );
        } catch (_) {
          // The card falls back to what this device holds.
        }
      },
      createDefaults: (companyId, clientId) async {
        final client = (await entities.clients.getByIds(
          companyId: companyId,
          ids: {clientId},
        )).firstOrNull;
        // Not on this device even after the refresh (which failed): the
        // card says it couldn't load and offers Retry, rather than showing
        // the company's defaults as if they were the client's.
        if (client == null) throw const AssistantReadFailed();
        final resolved = await services.settings.resolved(
          companyId: companyId,
          clientId: clientId,
        );
        final company = await companyRepo.get(companyId);
        final exempt = client.isTaxExempt;
        final reminds = settingOn(resolved['send_reminders'] ?? true);
        final clientCurrency = '${resolved['currency_id'] ?? ''}';
        final companyCurrency = company?.settings.currencyId ?? '';
        return AssistantCreateDefaults(
          // The card is the user's own screen: a client with no name of its
          // own shows by its display name.
          clientName: client.name.isNotEmpty ? client.name : client.displayName,
          clientCurrencyId: clientCurrency.isEmpty ? null : clientCurrency,
          inclusiveTaxes: inclusiveTaxesSetting(resolved),
          rappenRounding: rappenRoundingSetting(resolved),
          clientNotes: client.publicNotes,
          // By slot, blank ones included: tier 2 stays tier 2.
          taxTiers: [
            for (final tier in defaultTaxTiers(
              resolved,
              enabledTaxRates: company?.enabledTaxRates ?? 0,
              clientTaxExempt: exempt,
            ).values)
              (tier.name, tier.rate.toString()),
          ],
          taxExempt: exempt,
          autoTaxes: company?.calculateTaxes ?? false,
          updatesProducts: company?.updateProducts ?? false,
          tracksStock: company?.trackInventory ?? false,
          foreignCurrency:
              clientCurrency.isNotEmpty && clientCurrency != companyCurrency,
          unconvertedPrices:
              (company?.convertProducts ?? false) &&
              clientCurrency.isNotEmpty &&
              clientCurrency != companyCurrency,
          numberWhenSent: resolved['counter_number_applied'] == 'when_sent',
          validDays: switch (int.tryParse('${resolved['valid_until'] ?? ''}')) {
            final days? when days >= 0 => days,
            _ => null,
          },
          archivesQuotes: settingOn(resolved['auto_archive_quote']),
          archivesInvoices: settingOn(resolved['auto_archive_invoice']),
          clientDeleted: client.isDeleted,
          invoiceReminders:
              reminds &&
              const [
                'enable_reminder1',
                'enable_reminder2',
                'enable_reminder3',
                'enable_reminder_endless',
              ].any((key) => settingOn(resolved[key])),
          quoteReminders:
              reminds && settingOn(resolved['enable_quote_reminder1']),
          // Only the unbilled ones have no invoice to link.
          portalTasks:
              settingOn(resolved['enable_client_portal_tasks']) &&
              resolved['show_all_tasks_client_portal'] != 'uninvoiced',
          emailsRecurring: settingOn(resolved['auto_email_invoice'] ?? true),
          autoBill: '${resolved['auto_bill'] ?? 'off'}',
          waitsUntilPaid: company?.stopOnUnpaidRecurring ?? false,
          emailSkipped:
              settingOn(resolved['skip_automatic_email_with_peppol']) &&
              resolved['e_invoice_type'] == 'PEPPOL' &&
              (company?.legalEntityId ?? 0) != 0,
          sendShift: assistantSendShift(
            resolved['entity_send_time'],
            switch (statics.timezone('${resolved['timezone_id'] ?? ''}')) {
              null => null,
              final zone => contactClock(zone).offset,
            },
          ),
        );
      },
      markPaidReceipts: (companyId, clientIds) async => {
        for (final id in clientIds)
          // Not known: it may, which the card says.
          if (await assistantClientSetting(
                services,
                companyId: companyId,
                clientId: id,
                key: 'send_email_on_mark_paid',
              ) ??
              true)
            id,
      },
      automaticReminders: (companyId) async {
        final session = services.auth.session.value;
        final company = await services.company.get(companyId);
        return session == null || company == null
            ? null
            : assistantRemindersOn(company, session);
      },
      receiptsToAll: (companyId, clientIds) async => {
        for (final id in clientIds)
          // Not known: the card would name too few, so it offers Retry.
          if (await assistantClientSetting(
                services,
                companyId: companyId,
                clientId: id,
                key: 'payment_email_all_contacts',
              ) ??
              (throw const AssistantReadFailed()))
            id,
      },
      paymentTypes: () => AssistantPaymentTypes(
        paymentTypeNames(statics.paymentTypes.values, companyLabels.value),
      ),
      codes: () => AssistantCodes(
        currencies: {for (final c in statics.currencies.values) c.code: c.id},
        countries: {
          for (final c in statics.countries.values) ...{
            c.iso2: c.id,
            c.iso3: c.id,
          },
        },
      ),
      recordDefaults: (companyId, doc) async {
        final company = await companyRepo.get(companyId);
        final settings = company?.settings;
        final typeId = settings?.defaultExpensePaymentTypeId ?? '';
        return AssistantRecordDefaults(
          currencyId: settings?.currencyId ?? '',
          countryId: settings?.countryId ?? '',
          currencies: {
            for (final c in statics.currencies.values)
              c.id: (name: c.name, decimals: c.precision),
          },
          countries: {for (final c in statics.countries.values) c.id: c.name},
          categoryNames: doc == AssistantDoc.expense
              ? await db.expenseCategoryDao.namesOf(companyId: companyId)
              : const {},
          paymentTypeNames: {
            for (final type in statics.paymentTypes.values) type.id: type.name,
          },
          inclusiveTaxes: company?.expenseInclusiveTaxes ?? false,
          billable: company?.markExpensesInvoiceable ?? false,
          invoicesDocuments: company?.invoiceExpenseDocuments ?? false,
          marksPaid: company?.markExpensesPaid ?? false,
          // The server's "none" is '0'.
          paymentTypeId: typeId == '0' ? '' : typeId,
          emailsPaidVendors: company?.notifyVendorWhenPaid ?? false,
          unsent: await assistantRecords.unsent(companyId, doc),
        );
      },
      taskDefaults: (companyId, clientId) => assistantTaskDefaults(
        services,
        companyId: companyId,
        clientId: clientId,
      ),
      projectLines: (companyId) =>
          (project, tasks, expenses) => assistantProjectLines(
            services,
            companyId: companyId,
            project: project,
            tasks: tasks,
            expenses: expenses,
            context: services.assistant.contextOf?.call(),
          ),
      undoArchive: (companyId, doc, ids, {required restore, required keep}) =>
          undoAssistantArchive(
            services,
            assistantRecords,
            companyId: companyId,
            doc: doc,
            ids: ids,
            restore: restore,
            keep: keep,
          ),
      paymentDefaults: (companyId, clientId, date) async {
        final client = (await entities.clients.getByIds(
          companyId: companyId,
          ids: {clientId},
        )).firstOrNull;
        // The currency would be a guess: the card says so and offers Retry.
        if (client == null) throw const AssistantReadFailed();
        final resolved = await services.settings.resolved(
          companyId: companyId,
          clientId: clientId,
        );
        final company = await companyRepo.get(companyId);
        final formatter = await services.formatterFor(companyId);
        // A client with none of its own bills in its group's, which only the
        // group can say.
        final groupId = client.currencyId.isEmpty ? client.groupSettingsId : '';
        final currencyKnown =
            groupId.isEmpty ||
            await entities.groupSettings
                    .watchByRealId(companyId: companyId, id: groupId)
                    .first !=
                null;
        final typeId = '${resolved['payment_type_id'] ?? ''}';
        return AssistantPaymentDefaults(
          currencyCode: currencyKnown
              ? formatter.currencyCodeFor(
                  currencyId: '${resolved['currency_id'] ?? ''}',
                )
              : null,
          decimals: currencyKnown
              ? formatter.precisionFor(
                  currencyId: '${resolved['currency_id'] ?? ''}',
                )
              : null,
          typeId:
              typeId != kCreditPaymentTypeId &&
                  statics.paymentTypes.containsKey(typeId)
              ? typeId
              : '',
          typeNames: {
            for (final type in statics.paymentTypes.values) type.id: type.name,
          },
          allowsUnapplied: company?.enableApplyingPayments ?? false,
          receiptToAll: await assistantClientSetting(
            services,
            companyId: companyId,
            clientId: clientId,
            key: 'payment_email_all_contacts',
          ),
          archivesInvoices: settingOn(resolved['auto_archive_invoice']),
          queuedAmounts: [
            for (final amount in await db.paymentDao.unsentAmounts(
              companyId: companyId,
              clientId: clientId,
              date: date.toIso(),
            ))
              ?Decimal.tryParse(amount),
          ],
        );
      },
      deviceChecks: (companyId, doc, ids) async {
        final company = await companyRepo.get(companyId);
        final type = company?.settings.eInvoiceType ?? '';
        final userId = services.auth.session.value?.userId ?? '';
        final drafts = services.editDrafts;
        final orphans = userId.isEmpty
            ? const <String>{}
            : {
                for (final row in await drafts.orphans(
                  companyId: companyId,
                  userId: userId,
                  entityType: doc.type,
                ))
                  row.recordId,
              };
        return AssistantDeviceChecks(
          // Over-approximated from the company: VeriFactu, or a Peppol
          // sender (a bound legal entity); sending files the invoice.
          filesEInvoices:
              type == 'VERIFACTU' ||
              type == 'PEPPOL' ||
              (company?.legalEntityId ?? 0) != 0,
          isVerifactu: type == 'VERIFACTU',
          unsynced: await db.outboxDao.unsyncedIdsAmong(
            companyId: companyId,
            entityType: doc.type,
            ids: ids,
          ),
          openInEditor: {
            for (final id in ids)
              if (orphans.contains(id) ||
                  drafts.hasOpenEditor(
                    companyId: companyId,
                    entityType: doc.type,
                    recordId: id,
                  ))
                id,
          },
        );
      },
      requestRefresh: () => unawaited(refreshScheduler.requestSoon()),
      saveSwitch: (companyId, {required on, required fetchFirst}) =>
          saveAssistantSwitch(
            company: companyRepo,
            sync: sync,
            companyId: companyId,
            on: on,
            fetchFirst: fetchFirst,
          ),
      refreshAfterWrite: (companyId, doc, outcome) async {
        if (outcome.recordIds.isNotEmpty) {
          // In the change's company's scope: after a switch, nothing is
          // fetched under the other company's token.
          await RequestScope(companyId).run(() async {
            switch (doc) {
              case AssistantDoc.invoice:
                final clientIds = await entities.invoices.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
                if (clientIds.isNotEmpty) {
                  await entities.clients.refreshByIds(
                    companyId: companyId,
                    ids: clientIds,
                  );
                }
              case AssistantDoc.payment:
                await entities.payments.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
                if (outcome.invoiceIds.isNotEmpty) {
                  await entities.clients.refreshByIds(
                    companyId: companyId,
                    ids: await entities.invoices.refreshByIds(
                      companyId: companyId,
                      ids: outcome.invoiceIds,
                    ),
                  );
                }
              case AssistantDoc.client:
                await entities.clients.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              case AssistantDoc.product:
                await entities.products.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              case AssistantDoc.vendor:
                await entities.vendors.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              case AssistantDoc.expense:
                await entities.expenses.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              case AssistantDoc.task:
                await entities.tasks.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              case AssistantDoc.project:
                await entities.projects.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              // A draft changes nothing about its client.
              case AssistantDoc.recurringInvoice:
                await entities.recurringInvoices.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
              // A quote changes nothing about its client, nor does the
              // draft invoice it became.
              case AssistantDoc.quote:
                await entities.quotes.refreshByIds(
                  companyId: companyId,
                  ids: outcome.recordIds,
                );
                final invoices = [
                  for (final made in outcome.created.values)
                    if (made.doc == AssistantDoc.invoice) made.id,
                ];
                if (invoices.isNotEmpty) {
                  await entities.invoices.refreshByIds(
                    companyId: companyId,
                    ids: invoices,
                  );
                }
            }
            // The tasks and expenses a project was billed with, and the
            // project its hours are counted in.
            for (final MapEntry(key: other, value: ids)
                in outcome.touched.entries) {
              final bring = switch (other) {
                AssistantDoc.task => entities.tasks.refreshByIds,
                AssistantDoc.expense => entities.expenses.refreshByIds,
                AssistantDoc.project => entities.projects.refreshByIds,
                _ => null,
              };
              final list = switch (other) {
                AssistantDoc.task => entities.tasks.ensurePageLoaded,
                AssistantDoc.expense => entities.expenses.ensurePageLoaded,
                _ => null,
              };
              final project = outcome.touched[AssistantDoc.project];
              if (bring != null) {
                await assistantRefresh(
                  ids,
                  byId: (ids) => bring(companyId: companyId, ids: ids),
                  // What was billed, the latest first.
                  page: list == null || project == null || project.isEmpty
                      ? null
                      : (page) => list(
                          companyId: companyId,
                          page: page,
                          extraFilters: {
                            'project_id': {project.first},
                            'client_status': {'invoiced'},
                            'sort': {'updated_at|desc'},
                          },
                        ),
                );
              }
            }
          });
        }
        // Payments a mark paid recorded, sent statuses, balances: the
        // delta brings the rest.
        unawaited(refreshScheduler.requestSoon());
      },
      // Raw, never through the Debug Panel's request capture: a report holds
      // what the user asked and what the assistant read.
      sendReport: (message) => supportApi.sendMessageRaw(
        message: message,
        appVersion: AppVersion.supportVersionLabel(
          serverVersion: serverVersion.value,
        ),
      ),
    );
    // The help panel reads the new user guide (docs/in-app-help.md), a
    // public site that is sent nothing about the user.
    final helpClient = HelpGuideClient(
      baseUrl: () => guideBaseUrl,
      httpClient: createDefaultHttpClient(),
    );
    final help = HelpPanelController(
      repository: HelpRepository(
        helpClient,
        // The guide's offline copy, kept in Drift (`help_bundles`).
        offline: HelpBundleStore(
          dao: db.helpBundlesDao,
          client: helpClient,
          baseUrl: () => guideBaseUrl,
        ),
      ),
      app: () => (Env.isMobile ? GuideApp.mobile : GuideApp.desktop).name,
      assistant: assistant,
    );

    services = Services._(
      db: db,
      auth: auth,
      clients: entities.clients,
      products: entities.products,
      tasks: entities.tasks,
      taskStatuses: entities.taskStatuses,
      tags: entities.tags,
      projects: entities.projects,
      vendors: entities.vendors,
      expenses: entities.expenses,
      recurringExpenses: entities.recurringExpenses,
      expenseCategories: entities.expenseCategories,
      companyGateways: entities.companyGateways,
      paymentTerms: entities.paymentTerms,
      taxRates: entities.taxRates,
      designs: entities.designs,
      groupSettings: entities.groupSettings,
      paymentLinks: entities.paymentLinks,
      schedules: entities.schedules,
      invoices: entities.invoices,
      quotes: entities.quotes,
      credits: entities.credits,
      purchaseOrders: entities.purchaseOrders,
      recurringInvoices: entities.recurringInvoices,
      bankAccounts: entities.bankAccounts,
      bankTransactions: entities.bankTransactions,
      transactionRules: entities.transactionRules,
      payments: entities.payments,
      webhooks: entities.webhooks,
      tokens: entities.tokens,
      company: companyRepo,
      companies: companiesApi,
      quickbooks: quickbooksRepo,
      terminal: terminal,
      calendarConnection: calendarConnectionRepo,
      dashboard: dashboardRepo,
      projectCharts: projectChartsApi,
      reports: reportsRepo,
      statics: statics,
      system: systemApi,
      systemLogs: systemLogs,
      settings: settings,
      userSettings: userSettingsRepo,
      user: userRepo,
      savedViews: savedViewsRepo,
      twoFactor: twoFactorRepo,
      passkeys: passkeyRepo,
      passkeyReadiness: passkeyReadiness,
      docuNinja: docuNinjaSession,
      docuNinjaApi: docuNinjaApi,
      gallery: gallery,
      docuNinjaLoginApi: docuNinjaLoginApi,
      support: supportApi,
      portalAccess: portalAccessApi,
      smtp: smtpApi,
      templates: templatesApi,
      runTemplate: RunTemplateApi(apiClient),
      activities: activitiesApi,
      documentVersions: documentVersionsApi,
      emails: emailsApi,
      search: searchApi,
      documentsApi: documentsApi,
      documents: entities.documents,
      sync: sync,
      refreshScheduler: refreshScheduler,
      realtime: realtime,
      homeWidgets: homeWidgetPublisher,
      homeWidgetCommands: homeWidgetCommands,
      focusFilter:
          widgetBridge != null &&
              widgetBridge.supported &&
              focusFilterSupported()
          ? FocusFilterController(
              bridge: widgetBridge,
              prefs: devicePrefs,
              session: auth.session,
            )
          : null,
      foregroundGate: foregroundGate,
      // Off unless the app asked for the widgets, as their own bridge: a
      // harness must never reach a channel `flutter_test` hasn't registered.
      timerNotifications: TimerNotificationBridge(
        supported: homeWidgets ? null : false,
      ),
      purchases: purchases,
      entityRegistry: registry,
      connectivity: connectivity,
      passwordCache: passwordCache,
      apiClient: apiClient,
      biometric:
          biometricService ??
          (kIsWeb ? const WebBiometricService() : LocalAuthBiometricService()),
      deviceContacts: deviceContacts,
      devicePrefs: devicePrefs,
      theme: theme,
      accentColor: accentColor,
      locale: locale,
      textScale: textScale,
      listDensity: listDensity,
      listColumnWidths: listColumnWidths,
      lineItemHiddenColumns: lineItemHiddenColumns,
      keyboardShortcuts: keyboardShortcuts,
      appLocale: appLocale,
      companyLabels: companyLabels,
      confirmActions: confirmActions,
      statusTabs: statusTabs,
      hideUnverifiedUsers: hideUnverifiedUsers,
      portalLinksNotice: portalLinksNotice,
      tasksView: tasksView,
      kanbanPrefs: kanbanPrefs,
      hideEmptyPanels: hideEmptyPanels,
      afterSaving: afterSaving,
      printAfterSaving: printAfterSaving,
      defaultItemsTab: defaultItemsTab,
      hoursFormat: hoursFormat,
      hidePeppolStatus: hidePeppolStatus,
      phoneActions: phoneActions,
      certificateTrust: certificateTrust,
      cloudflare: cloudflare,
      signOutNotice: signOutNotice,
      mobileAppPromo: mobileAppPromo,
      whatsNew: whatsNew,
      commentsInbox: commentsInbox,
      assistant: assistant,
      help: help,
      assistantSelfHosted: assistantSelfHosted,
      assistantWrites: assistantWrites,
      welcome: welcome,
      reviewPrompt: reviewPrompt,
      spellCheck: spellCheck,
      webAppBanner: webAppBanner,
      showSeconds: showSeconds,
      lockAfterInactivity: lockAfterInactivity,
      systemSearchEnabled: systemSearchEnabled,
      systemSearch: systemSearchIndexer,
      alwaysShowScrollbars: alwaysShowScrollbars,
      privateNotesTone: privateNotesTone,
      documentThumbnails: documentThumbnails,
      downloadsFolder: downloadsFolder,
      afterEmailing: afterEmailing,
      pendingCall: pendingCall,
      contactsSync: contactsSync,
      sidebar: sidebar,
      sidebarBadgeModes: sidebarBadgeModes,
      sidebarMenu: sidebarMenu,
      resync: resync,
      fullDownload: fullDownload,
      recentlyViewed: recentlyViewed,
      settingsLevel: settingsLevel,
      serverVersion: serverVersion,
      clientTooOld: clientTooOld,
      unsavedChangesGuard: UnsavedChangesGuard(),
      debugCaptureStore: debugStore,
      debugPanelRevealed: debugPanelRevealed,
      sharedIntakeFiles: sharedIntakeFiles,
      diagnosticsLog: diagnosticsLog,
      countWatchers: entities.countWatchers,
      firstPagePrefetchers: entities.firstPagePrefetchers,
      refreshDeltaAppliers: entities.refreshDeltaAppliers,
    );
    // Every session this device starts, for the timer panel's "started here"
    // rule (docs/mobile-timer-panel.md).
    entities.tasks.onTimerStartedHere = (companyId, taskId, since) => unawaited(
      services.timerStartedHere.set(
        recordTimerStart(
          services.timerStartedHere.value,
          timerStartKey(companyId, taskId, since),
        ),
      ),
    );
    // Every entry logged here, for automatic timesheets.
    entities.tasks.onTimeLogged = (companyId, saved) =>
        unawaited(services.noteTimeLogged(companyId, saved));
    // Print / save an invoice once the server has emailed it, on the desktop
    // that sent it (docs/after-emailing.md). The PDF is the one Download PDF
    // fetches, under the sending company's token.
    services.afterEmailingRunner = AfterEmailingRunner(
      landed: sync.landed,
      prefs: () => afterEmailing.prefs,
      supported: Env.isDesktop,
      pdfSource: sentInvoicePdfSource(entities.invoices),
      printer: const PrintingAfterEmailingPrinter(),
      folder: const IoAfterEmailingFolder(),
      onBookmarkRefreshed: (bookmark) => afterEmailing.update(
        afterEmailing.prefs.copyWith(folderBookmark: bookmark),
      ),
    );
    services._releaseMemory = () {
      for (final repo in entities.repos.values) {
        repo.clearDecodedRows();
      }
    };
    return services;
  }
}

/// Whether [key] is on for a client by the server's cascade (client → group →
/// company); null where this device doesn't hold the client, or its group, to
/// tell.
@visibleForTesting
Future<bool?> assistantClientSetting(
  Services services, {
  required String companyId,
  required String clientId,
  required String key,
}) async {
  final client = (await services.clients.getByIds(
    companyId: companyId,
    ids: {clientId},
  )).firstOrNull;
  if (client == null) return null;
  final groupId = client.groupSettingsId;
  if (groupId.isNotEmpty &&
      await services.groupSettings
              .watchByRealId(companyId: companyId, id: groupId)
              .first ==
          null) {
    // The session brings every group but the archived ones, which the server
    // passes over too.
    try {
      final group = await RequestScope(
        companyId,
      ).run(() => services.groupSettings.api.get(groupId));
      if (group.data.archivedAt == 0 && !group.data.isDeleted) return null;
    } catch (_) {
      return null;
    }
  }
  final resolved = await services.settings.resolved(
    companyId: companyId,
    clientId: clientId,
  );
  return assistantIsOn(resolved[key]);
}

/// A [ValueListenable] whose source is read on first use: the home-widget
/// publisher is built before `Services`, which owns the preferences it
/// follows (docs/timer-everywhere.md).
class _LateListenable<T> implements ValueListenable<T> {
  _LateListenable(this._of);

  final ValueListenable<T> Function() _of;
  late final ValueListenable<T> _source = _of();

  @override
  T get value => _source.value;

  @override
  void addListener(VoidCallback listener) => _source.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _source.removeListener(listener);
}

/// The registry entity behind each indexed type, for its record link.
EntityType _systemSearchEntityType(SystemSearchKind kind) => switch (kind) {
  SystemSearchKind.client => EntityType.client,
  SystemSearchKind.vendor => EntityType.vendor,
  SystemSearchKind.invoice => EntityType.invoice,
  SystemSearchKind.quote => EntityType.quote,
  SystemSearchKind.credit => EntityType.credit,
  SystemSearchKind.purchaseOrder => EntityType.purchaseOrder,
  SystemSearchKind.project => EntityType.project,
};
