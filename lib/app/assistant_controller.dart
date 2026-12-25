import 'dart:async';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;

import 'package:admin/app/assistant_switch.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_ports.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/data/services/request_scope.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_payment.dart';
import 'package:admin/domain/assistant/assistant_project_invoice.dart';
import 'package:admin/domain/assistant/assistant_record.dart';
import 'package:admin/domain/assistant/assistant_suggestions.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/domain/quick_create.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';

/// The AI assistant for the signed-in user (docs/ai-assistant.md): whether
/// it shows anywhere ([entry], from the availability the server sends with
/// each company), whether its panel is open, and the conversation for the
/// active company.
///
/// One for the app, like `CommentsInboxController`: it follows the session,
/// and a company switch or a sign-out stops and drops the conversation —
/// nothing from one company is ever sent under another's token.
class AssistantController extends ChangeNotifier {
  AssistantController({
    required ValueListenable<AuthSession?> session,
    required DevicePrefsStore prefs,
    required ApiClient api,
    required Future<Map<String, AssistantClientInfo>> Function(
      String companyId,
      Set<String> clientIds,
    )
    loadClients,
    required Future<void> Function(String companyId, String availabilityJson)
    saveAvailability,
    required String? Function(String companyId) companyCurrencyId,
    required String? Function(String companyId) companyCurrencyCode,
    required ValueListenable<Locale?> locale,
    ValueListenable<bool>? selfHostedEnabled,
    DateTime Function()? now,
    Future<void> Function(String message)? sendReport,
    Future<AssistantDeviceChecks> Function(
      String companyId,
      AssistantDoc doc,
      List<String> ids,
    )?
    deviceChecks,
    Future<void> Function(
      String companyId,
      AssistantDoc doc,
      AssistantWriteOutcome outcome,
    )?
    refreshAfterWrite,
    void Function()? requestRefresh,
    Future<AssistantSwitchResult> Function(
      String companyId, {
      required bool on,
      required bool fetchFirst,
    })?
    saveSwitch,
    ValueListenable<bool>? writesEnabled,
    Future<AssistantCreateDefaults> Function(String companyId, String clientId)?
    createDefaults,
    Future<void> Function(String companyId, Set<String> clientIds)?
    refreshClients,
    Future<Set<String>> Function(String companyId, Set<String> clientIds)?
    markPaidReceipts,
    Future<bool?> Function(String companyId)? automaticReminders,
    Future<Set<String>> Function(String companyId, Set<String> clientIds)?
    receiptsToAll,
    Future<AssistantPaymentDefaults> Function(
      String companyId,
      String clientId,
      Date date,
    )?
    paymentDefaults,
    AssistantPaymentTypes Function()? paymentTypes,
    Future<AssistantRecordDefaults> Function(
      String companyId,
      AssistantDoc doc,
    )?
    recordDefaults,
    Future<AssistantTaskDefaults> Function(String companyId, String clientId)?
    taskDefaults,
    AssistantProjectLines Function(String companyId)? projectLines,
    Future<AssistantUndone> Function(
      String companyId,
      AssistantDoc doc,
      List<String> ids, {
      required bool restore,
      required Set<String> keep,
    })?
    undoArchive,
    AssistantCodes Function()? codes,
    Stream<bool>? online,
    AssistantTurnSocket? turnSocket,
    Future<Map<String, AssistantRecordInfo>> Function(
      String companyId,
      Set<AssistantRecordRef> refs, {
      bool fetchMissing,
    })?
    loadRecords,
    Future<List<AssistantOverdueTotal>> Function(String companyId)? loadOverdue,
    Future<bool> Function(String companyId)? loadIsNew,
    AssistantDevicePort Function(String companyId)? deviceTools,
    int Function(String companyId, String? currencyId)? currencyPrecision,
    Future<List<String>> Function(String companyId)? surchargeLabels,
  }) : _session = session,
       _currencyPrecision = currencyPrecision,
       _surchargeLabels = surchargeLabels,
       _deviceTools = deviceTools,
       _loadRecords = loadRecords,
       _loadOverdue = loadOverdue,
       _loadIsNew = loadIsNew,
       _turnSocket = turnSocket,
       _createDefaults = createDefaults,
       _refreshClients = refreshClients,
       _markPaidReceipts = markPaidReceipts,
       _automaticReminders = automaticReminders,
       _receiptsToAll = receiptsToAll,
       _paymentDefaults = paymentDefaults,
       _paymentTypes = paymentTypes,
       _recordDefaults = recordDefaults,
       _taskDefaults = taskDefaults,
       _projectLines = projectLines,
       _undoArchive = undoArchive,
       _codes = codes,
       _deviceChecks = deviceChecks,
       _refreshAfterWrite = refreshAfterWrite,
       _requestRefresh = requestRefresh,
       _saveSwitch = saveSwitch,
       _writesEnabled = writesEnabled,
       _sendReport = sendReport,
       _prefs = prefs,
       _api = api,
       _loadClients = loadClients,
       _saveAvailability = saveAvailability,
       _companyCurrencyId = companyCurrencyId,
       _companyCurrencyCode = companyCurrencyCode,
       _locale = locale,
       _selfHosted = selfHostedEnabled,
       _now = now ?? DateTime.now {
    _session.addListener(_onSession);
    // The per-install consent is read from the store, which may finish
    // loading after the session is restored.
    _prefs.addListener(_onPrefs);
    _onlineSub = online?.listen((value) {
      if (value == _online) return;
      _online = value;
      notifyListeners();
    });
    _selfHosted?.addListener(_onSession);
    _writesEnabled?.addListener(_onWritesToggled);
    _onSession();
  }

  final ValueListenable<AuthSession?> _session;

  /// Where a turn's messages arrive (the user's socket channel); without
  /// one, every turn is polled.
  final AssistantTurnSocket? _turnSocket;
  final DevicePrefsStore _prefs;
  final ApiClient _api;
  final Future<Map<String, AssistantClientInfo>> Function(String, Set<String>)
  _loadClients;
  final Future<void> Function(String, String) _saveAvailability;
  final String? Function(String) _companyCurrencyId;
  final String? Function(String) _companyCurrencyCode;
  final ValueListenable<Locale?> _locale;
  final ValueListenable<bool>? _selfHosted;
  final DateTime Function() _now;
  final Future<void> Function(String message)? _sendReport;
  final Future<AssistantDeviceChecks> Function(
    String,
    AssistantDoc,
    List<String>,
  )?
  _deviceChecks;
  final Future<void> Function(String, AssistantDoc, AssistantWriteOutcome)?
  _refreshAfterWrite;

  /// Phase 2: the assistant proposes changes (Debug Panel until launch).
  final ValueListenable<bool>? _writesEnabled;
  final Future<AssistantCreateDefaults> Function(String, String)?
  _createDefaults;
  final Future<void> Function(String, Set<String>)? _refreshClients;

  /// Asks for the session's `/refresh` soon — after the server said the
  /// tools changed, so the next conversation pins the new set.
  final void Function()? _requestRefresh;

  /// Saves the company's own switch ([saveAssistantSwitch]).
  final Future<AssistantSwitchResult> Function(
    String companyId, {
    required bool on,
    required bool fetchFirst,
  })?
  _saveSwitch;
  final Future<Set<String>> Function(String, Set<String>)? _markPaidReceipts;

  /// Whether the company sends reminders by itself; null where unknown.
  final Future<bool?> Function(String companyId)? _automaticReminders;
  final Future<Set<String>> Function(String, Set<String>)? _receiptsToAll;

  /// What recording a client's payment needs from this device, and the ways
  /// one is made.
  final Future<AssistantPaymentDefaults> Function(String, String, Date)?
  _paymentDefaults;
  final AssistantPaymentTypes Function()? _paymentTypes;

  /// What adding a record of a kind needs from this device, and the currencies
  /// and countries by their codes.
  final Future<AssistantRecordDefaults> Function(String, AssistantDoc)?
  _recordDefaults;
  final AssistantCodes Function()? _codes;

  /// What adding a task for a client needs, the lines billing a project makes,
  /// and the way back from an archive.
  final Future<AssistantTaskDefaults> Function(String, String)? _taskDefaults;
  final AssistantProjectLines Function(String companyId)? _projectLines;
  final Future<AssistantUndone> Function(
    String,
    AssistantDoc,
    List<String>, {
    required bool restore,
    required Set<String> keep,
  })?
  _undoArchive;

  /// Records as this device holds them, to name the ones a reply links.
  final Future<Map<String, AssistantRecordInfo>> Function(
    String,
    Set<AssistantRecordRef>, {
    bool fetchMissing,
  })?
  _loadRecords;

  /// What is past due on this device, for the empty chat's money starter.
  final Future<List<AssistantOverdueTotal>> Function(String)? _loadOverdue;

  /// Whether the account has no invoices at all.
  final Future<bool> Function(String)? _loadIsNew;

  /// Runs the tools the app answers itself, for one company.
  final AssistantDevicePort Function(String companyId)? _deviceTools;

  /// A currency's decimals, and what the company calls its surcharges, for
  /// explaining a total.
  final int Function(String companyId, String? currencyId)? _currencyPrecision;
  final Future<List<String>> Function(String companyId)? _surchargeLabels;

  /// The root navigator's context, which the tools that answer in the app's
  /// own words read; `main.dart` sets it, and it is null before the first
  /// frame.
  BuildContext? Function()? contextOf;

  /// The toggle starts a new conversation, unless a change is being made:
  /// whether a conversation makes changes is decided once, when it starts.
  void _onWritesToggled() {
    final current = _conversation;
    if (current == null || current.isWriting) return;
    current.dispose();
    _conversation = null;
    notifyListeners();
  }

  bool get _writes =>
      (_writesEnabled?.value ?? false) &&
      _deviceChecks != null &&
      _refreshAfterWrite != null;

  StreamSubscription<bool>? _onlineSub;
  bool _online = true;

  /// Whether the device is online: offline, nothing can be sent or
  /// approved, though the transcript stays readable.
  bool get isOnline => _online;

  /// The active company's name, shown under the panel's title for a user
  /// with more than one company (a conversation is one company's).
  String? get companyLabel {
    final s = _session.value;
    if (s == null || s.companies.length < 2) return null;
    final name = s.currentCompany?.displayName ?? '';
    return name.isEmpty ? null : name;
  }

  /// The active company, and its name.
  String get companyId => _companyId;
  String get companyName => _session.value?.currentCompany?.displayName ?? '';

  /// Whether this server has the assistant at all, offered to this user or
  /// not: an older one says nothing about it.
  bool get serverKnowsAssistant =>
      _availability.available || _availability.reason != null;

  /// Why the assistant is unavailable here, when it is.
  AssistantUnavailableReason? get unavailableReason => _availability.reason;

  /// Whether a reply can be reported from here.
  bool get canReport => _sendReport != null;

  /// Sends a reply, and the question it answered, to support for review.
  Future<void> report({required String question, required String reply}) =>
      _sendReport!(
        'AI assistant reply reported from the app.\n\n'
        'Question:\n$question\n\nReply:\n$reply\n\n'
        'Tools: ${_conversation?.toolsHash ?? _availability.toolsHash}',
      );

  String _userId = '';
  String _companyId = '';
  AssistantEntry _entry = AssistantEntry.hidden;
  AssistantAvailability _availability = AssistantAvailability.missing;
  AssistantViewModel? _conversation;
  bool _open = false;
  bool _consentBusy = false;

  /// Where the assistant's entry points lead for this user and company.
  AssistantEntry get entry => _entry;

  /// Whether the panel (dock, sheet or page) is open.
  bool get isOpen => _open && _entry.showsEntry;

  /// Whether its entry still shows the "new" dot.
  bool get isNew =>
      _entry.isOffered && !(_prefs.read(DevicePrefKeys.assistantSeen) ?? false);

  /// The consent text version to show and send.
  int get consentVersion => _availability.consentVersion;

  bool get isConsentBusy => _consentBusy;

  /// Ends a reply's lookups as Interrupted (the app went to the background on
  /// a phone); a reply being written and a change being made carry on.
  void interruptReply() => _conversation?.interrupt();

  /// The active company's conversation; created on first use.
  AssistantViewModel get conversation =>
      _conversation ??= _newConversation(_companyId)
        ..addListener(_onConversation)
        ..changesHeld = (() => sessionChanging);

  AssistantViewModel _newConversation(String companyId) {
    final writes = _writes ? _writeService(companyId) : null;
    return AssistantViewModel(
      // Every loop of this conversation, New chat's included, has the phase
      // its runner was made for.
      newLoop: () => _newLoop(writes: writes != null),
      contextBlock: _contextBlock,
      onRefused: _onRefused,
      runWrite: writes?.run,
      readEmail: writes == null
          ? null
          : (plan, record) => RequestScope(companyId).run(
              // Blank: the template saved for the record's client.
              () => TemplatesApi(_api).render(
                template: plan.previewTemplate!,
                subject: '',
                body: '',
                entity: plan.doc.type,
                entityId: record.id,
              ),
            ),
      loadRecords: _loadRecords == null
          ? null
          : (refs, {fetchMissing = false}) =>
                _loadRecords(companyId, refs, fetchMissing: fetchMissing),
      loadCard: writes == null
          ? null
          : (write) async {
              final plan = await writes.planFor(write);
              // A copy is a new invoice for the client of the one it
              // copies: the card shows that client's defaults too.
              final clone = await writes.clonePlanFor(write);
              final recurring = await writes.recurringPlanFor(write);
              final payment = await writes.paymentPlanFor(write);
              final record = await writes.recordPlanFor(write);
              final project = await writes.projectPlanFor(write);
              final createFor = clone != null
                  ? clone.source.clientId
                  : recurring?.source != null
                  ? recurring!.source!.clientId
                  : project != null
                  ? project.clientId
                  : plan == null && payment == null && record == null
                  ? '${write.call.data['client_id'] ?? ''}'
                  : '';
              final clientIds = {
                for (final r in plan?.rows ?? const <AssistantPlanRow>[])
                  // A client's own currency is what its balance is in.
                  plan!.doc == AssistantDoc.client
                      ? r.record.id
                      : r.record.clientId,
                createFor,
                ?payment?.clientId,
              }..remove('');
              // The card shows the clients as the server has them now: this
              // device may hold a stale copy, or none (large accounts load
              // page by page).
              await _refreshClients?.call(companyId, clientIds);
              final AssistantCreateDefaults? defaults;
              try {
                defaults = createFor.isEmpty || _createDefaults == null
                    ? null
                    : await _createDefaults(companyId, createFor);
              } on AssistantReadFailed {
                if (!await writes.clientMissing(createFor)) rethrow;
                return const AssistantCardData(
                  blockedKey: 'assistant_client_missing',
                );
              }
              final markPaid = write.call.data['action'] == 'mark_paid';
              bool? reminders;
              if (plan?.kind == AssistantBulkKind.remind) {
                try {
                  reminders = await _automaticReminders?.call(companyId);
                } catch (_) {
                  // Unknown: nothing is said of it.
                }
              }
              return AssistantCardData(
                remindersOff: reminders == false,
                plan: plan,
                clients: await _loadClients(companyId, clientIds),
                defaults:
                    plan != null &&
                        (plan.doc == AssistantDoc.quote ||
                            plan.kind == AssistantBulkKind.markSent ||
                            plan.kind == AssistantBulkKind.markPaid)
                    ? await _sentDefaults(companyId, plan)
                    : const {},
                create: defaults,
                clone: clone,
                recurring: recurring,
                payment: payment,
                record: record,
                project: project,
                date: createFor.isEmpty ? null : Date.today(),
                blockedKey: writes.blockedKey(write) ?? recurring?.blockedKey,
                receiptClientIds: markPaid && _markPaidReceipts != null
                    ? await _markPaidReceipts(companyId, clientIds)
                    : const {},
              );
            },
    );
  }

  /// What the server applies when it sends or marks paid [plan]'s records, or
  /// makes invoices of them, by client. An invoice is never made on a guess, so a
  /// conversion's card fails to load without it; sending one only says less.
  Future<Map<String, AssistantCreateDefaults>> _sentDefaults(
    String companyId,
    AssistantBulkPlan plan,
  ) async {
    final load = _createDefaults;
    final out = <String, AssistantCreateDefaults>{};
    for (final id in {
      for (final r in plan.rows)
        if (r.isSent) r.record.clientId,
    }) {
      try {
        if (load != null) out[id] = await load(companyId, id);
      } on AssistantReadFailed {
        if (plan.kind == AssistantBulkKind.convert) rethrow;
      }
    }
    return out;
  }

  /// Runs the changes the user approves, for [companyId] only.
  AssistantWriteService _writeService(String companyId) {
    final mcp = McpClient(_api);
    return AssistantWriteService(
      reads: McpToolPort(mcp, companyId: companyId),
      writes: McpWritePort(mcp, companyId: companyId),
      log: AssistantApiWriteLog(_apiFor(), companyId: companyId),
      gates: () {
        final company = _session.value?.currentCompany;
        return AssistantWriteGates(
          cannotCreate: {
            for (final doc in AssistantDoc.values)
              if (!(company?.moduleEnabled(doc.entity) ?? false))
                doc: 'assistant_module_off'
              else if (!company!.can(createPermissionFor(doc.entity)))
                doc: doc.noCreateKey,
          },
          modulesOff: {
            for (final doc in AssistantDoc.values)
              if (!(company?.moduleEnabled(doc.entity) ?? false)) doc,
          },
          ownOnly: assistantOwnOnly((p) => company?.can(p) ?? false),
          canCreatePayment: company?.can('create_payment') ?? false,
          maySendEmails: company?.maySendEmails ?? false,
          userId: _session.value?.userId,
        );
      },
      markPaidReceipts: _markPaidReceipts == null
          ? null
          : (ids) async {
              await _refreshClients?.call(companyId, ids);
              return _markPaidReceipts(companyId, ids);
            },
      receiptsToAll: _receiptsToAll == null
          ? null
          : (ids) async {
              await _refreshClients?.call(companyId, ids);
              return _receiptsToAll(companyId, ids);
            },
      recordDefaults: _recordDefaults == null
          ? null
          : (doc) => _recordDefaults(companyId, doc),
      paymentDefaults: _paymentDefaults == null
          ? null
          : (clientId, date) async {
              // As the server has the client now: its currency decides what
              // the payment is recorded in.
              await _refreshClients?.call(companyId, {clientId});
              return _paymentDefaults(companyId, clientId, date);
            },
      taskDefaults: _taskDefaults == null
          ? null
          : (clientId) async {
              // Its rate and its rounding are the client's, as the server has
              // it now.
              if (clientId.isNotEmpty) {
                await _refreshClients?.call(companyId, {clientId});
              }
              return _taskDefaults(companyId, clientId);
            },
      projectLines: _projectLines == null
          ? null
          : (project, tasks, expenses) async {
              await _refreshClients?.call(companyId, {
                '${project['client_id'] ?? ''}',
              });
              return _projectLines(companyId)(project, tasks, expenses);
            },
      checks: (doc, records) async {
        final device = await _deviceChecks!(companyId, doc, [
          for (final r in records) r.id,
        ]);
        final session = _session.value;
        return AssistantPlanChecks(
          mayEdit: (r) =>
              session?.canEditRecord(
                doc.type,
                createdBy: r.userId,
                assignedTo: r.assignedUserId,
                recordId: r.id,
              ) ??
              false,
          filesEInvoices: device.filesEInvoices,
          isVerifactu: device.isVerifactu,
          unsynced: device.unsynced,
          openInEditor: device.openInEditor,
        );
      },
      refresh: (doc, outcome) => _refreshAfterWrite!(companyId, doc, outcome),
    );
  }

  /// Whether the app may suggest what [tool] does: the server offers it, this
  /// build runs it, and this user may use it.
  bool offers(String tool) =>
      assistantTool(tool) != null && _availability.offers(tool) && _may(tool);

  bool _may(String tool) {
    final session = _session.value;
    final me = session?.currentCompany;
    if (session == null || me == null) return false;
    return switch (tool) {
      'get_settings' => me.isAdmin || me.isOwner,
      'build_report' => me.can('view_reports') && session.hasProAccess,
      'cashflow_outlook' || 'late_payers' => me.can('view_dashboard'),
      'explain_invoice' => me.mayBrowse(EntityType.invoice),
      'find_quotes' =>
        me.moduleEnabled(EntityType.quote) && me.mayBrowse(EntityType.quote),
      'find_tasks' =>
        me.moduleEnabled(EntityType.task) && me.mayBrowse(EntityType.task),
      'explain_quote' =>
        me.moduleEnabled(EntityType.quote) && me.mayBrowse(EntityType.quote),
      _ => true,
    };
  }

  /// Whether conversations here propose changes, without starting one.
  bool get offersChanges => _conversation?.proposesChanges ?? _writes;

  /// What this user may have the assistant do here: what the starters and
  /// the follow-ups offer.
  AssistantAbilities get abilities {
    final company = _session.value?.currentCompany;
    bool can(String permission) => company?.can(permission) ?? false;
    bool uses(AssistantDoc doc) => company?.moduleEnabled(doc.entity) ?? false;
    return AssistantAbilities(
      changes: offersChanges,
      createInvoices: can('create_invoice'),
      createRecurring:
          can('create_recurring_invoice') &&
          uses(AssistantDoc.recurringInvoice),
      createExpenses: can('create_expense') && uses(AssistantDoc.expense),
      createTasks: can('create_task') && uses(AssistantDoc.task),
      editTasks: can('edit_task') && uses(AssistantDoc.task),
      billProjects:
          can('create_invoice') &&
          uses(AssistantDoc.invoice) &&
          uses(AssistantDoc.project),
      editInvoices: can('edit_invoice'),
      editQuotes: can('edit_quote') && uses(AssistantDoc.quote),
      convertQuotes: uses(AssistantDoc.invoice),
      createPayments: can('create_payment') && uses(AssistantDoc.payment),
      editPayments: can('edit_payment') && uses(AssistantDoc.payment),
      sendEmails: company?.maySendEmails ?? false,
      // Until it is read: better to offer less than what is then refused.
      filesEInvoices: _filesEInvoices ?? _deviceChecks != null,
    );
  }

  /// Takes back the archive, or the restore, [card] made, of the records it
  /// can be (queued); null where it can't be at all. Restoring never charges a
  /// client's card here either.
  Future<AssistantUndone?> undoArchive(AssistantWriteCard card) async {
    final undo = _undoArchive;
    final outcome = card.outcome;
    final kind = kAssistantArchiveTools[card.write.name];
    if (undo == null || outcome == null || kind == null) return null;
    final companyId = _companyId;
    final restore = kind == AssistantBulkKind.archive;
    final keep = restore
        ? await _writeService(companyId).mayCharge(card.doc, outcome.recordIds)
        : const <String>{};
    // The user left meanwhile.
    if (_disposed || sessionChanging || companyId != _companyId) return null;
    return undo(
      companyId,
      card.doc,
      outcome.recordIds,
      restore: restore,
      keep: keep,
    );
  }

  /// Whether the company files e-invoices, as last read for the suggestions;
  /// null until it is.
  bool? _filesEInvoices;

  /// What is past due on this device, as last read for the starters; null
  /// until it is.
  List<AssistantOverdueTotal>? get overdue => _overdue;
  List<AssistantOverdueTotal>? _overdue;

  /// The account has no invoices yet, as last read for the starters.
  bool get isNewAccount => _isNewAccount;
  bool _isNewAccount = false;

  /// Reads what this conversation's suggestions need: what is past due, for
  /// the empty chat's starters, and whether the company files e-invoices. The
  /// empty chat calls it each time it appears; until it lands the starters
  /// are the fixed ones.
  Future<void> refreshStarters() async {
    final companyId = _companyId;
    if (companyId.isEmpty) return;
    Future<void> read<T>(Future<T>? value, void Function(T value) keep) async {
      if (value == null) return;
      try {
        final result = await value;
        if (_disposed || companyId != _companyId) return;
        keep(result);
        notifyListeners();
      } catch (_) {
        // As it was: the fixed starters, the fewer suggestions.
      }
    }

    // At once, so that the starters change once.
    Future<(List<AssistantOverdueTotal>, bool)> figures(
      Future<List<AssistantOverdueTotal>> Function(String) load,
    ) async {
      final overdue = await load(companyId);
      if (overdue.isNotEmpty) return (overdue, false);
      var isNew = false;
      try {
        isNew = await _loadIsNew?.call(companyId) ?? false;
      } catch (_) {
        // As for any other account.
      }
      return (overdue, isNew);
    }

    await Future.wait([
      read(_loadOverdue == null ? null : figures(_loadOverdue), (v) {
        _overdue = v.$1;
        _isNewAccount = v.$2;
      }),
      read(
        _deviceChecks?.call(companyId, AssistantDoc.invoice, const []),
        (v) => _filesEInvoices = v.filesEInvoices,
      ),
    ]);
  }

  bool _onPage = false;

  /// The phone's full-screen page is showing the conversation; the dock and
  /// sheet stay away, so one conversation never has two composers.
  bool get isOnPage => _onPage;

  set isOnPage(bool value) {
    if (_onPage == value) return;
    _onPage = value;
    notifyListeners();
  }

  /// The server knew better than the last refresh: follow it now, so the
  /// panel shows the consent sheet (or goes) instead of a dead-end notice.
  ///
  /// [consenting]: it refused the consent itself, not a message.
  void _onRefused(String code, {bool consenting = false}) {
    final AssistantAvailability next;
    switch (code) {
      case 'consent_required':
        // Withdrawn (on another device, say): the consent this session gave
        // no longer holds against a refresh.
        _consentGiven.remove(_companyId);
        next = _availability.withConsent(null);
      case 'tools_changed':
        // A deploy changed what the assistant can do: the next refresh
        // brings the new tool set, which a new chat pins.
        _requestRefresh?.call();
        return;
      case 'assistant_disabled':
        // Off for the company, or for everyone, which a refresh doesn't say:
        // the chat says it is off, and goes if the refresh says so too.
        _requestRefresh?.call();
        if (!consenting) return;
        // Consent is refused only where this company hasn't got it: this
        // undoes a local opt-in that ran ahead of a company save the server
        // has not applied.
        _turnedOn.remove(_companyId);
        next = AssistantAvailability(
          available: false,
          reason: AssistantUnavailableReason.companyOff,
          consentVersion: _availability.consentVersion,
          consentedVersion: _availability.consentedVersion,
          toolsHash: _availability.toolsHash,
          toolsHashRead: _availability.toolsHashRead,
          tools: _availability.tools,
        );
      case 'plan_required':
        next = AssistantAvailability(
          available: false,
          reason: AssistantUnavailableReason.plan,
          consentVersion: _availability.consentVersion,
          consentedVersion: _availability.consentedVersion,
          toolsHash: _availability.toolsHash,
          toolsHashRead: _availability.toolsHashRead,
          tools: _availability.tools,
        );
      default:
        return;
    }
    final companyId = _companyId;
    _availability = next;
    _recompute();
    notifyListeners();
    // Best effort: the next refresh rewrites it anyway.
    _saveAvailability(companyId, next.toStored()).ignore();
  }

  void open() {
    if (!_entry.showsEntry) return;
    _open = true;
    if (!(_prefs.read(DevicePrefKeys.assistantSeen) ?? false) &&
        _entry.isOffered) {
      _prefs.write(DevicePrefKeys.assistantSeen, true);
    }
    notifyListeners();
  }

  void close() {
    if (!_open) return;
    _open = false;
    notifyListeners();
  }

  void toggle() => isOpen ? close() : open();

  /// Puts the keyboard in the welcome, which sets this while it shows.
  VoidCallback? focusWelcome;

  /// Puts the keyboard in the open panel: the composer, or the welcome where
  /// there is no chat yet (nor a conversation, which pins what it can do when
  /// it is made).
  void focus() => _entry == AssistantEntry.chat
      ? conversation.focusComposer?.call()
      : focusWelcome?.call();

  /// Records this user's consent; the chat opens without waiting for the
  /// next refresh. Throws [AssistantRefusal] when the server refuses.
  Future<void> giveConsent() async {
    await _changeConsent(
      () => _apiFor().giveConsent(_availability.consentVersion),
      _availability.consentVersion,
    );
  }

  /// The consent this user gave or withdrew in this session, by company: a
  /// `/refresh` already in flight when they agreed could write the old
  /// answer back, and the consent sheet would reappear mid-chat. It holds
  /// until the server reports an answer at least as recent.
  final Map<String, int?> _consentGiven = {};

  /// The companies turned on here, and when: a `/refresh` already under way
  /// then could bring the old answer back, and take the welcome back a step
  /// under the user.
  final Map<String, DateTime> _turnedOn = {};
  static const _turnedOnHold = Duration(minutes: 1);

  /// The companies whose switch is being saved.
  final Set<String> _switching = {};

  /// Whether the active company's switch is being saved.
  bool get isSwitching => _switching.contains(_companyId);

  /// Turns the assistant on or off for the active company, as its admin; once
  /// it is on, the admin's own consent is next. Throws where the company
  /// can't be read or saved.
  Future<AssistantSwitchResult> setForCompany({
    required bool on,
    bool fetchFirst = true,
  }) async {
    final save = _saveSwitch;
    if (save == null || !_isAdmin) throw StateError('Not an admin here');
    final companyId = _companyId;
    _switching.add(companyId);
    notifyListeners();
    try {
      final result = await save(companyId, on: on, fetchFirst: fetchFirst);
      if (_disposed) return result;
      // On only once the server has it, or it would refuse the consent.
      if (on && result == AssistantSwitchResult.saved) {
        _turnedOn[companyId] = _now();
      }
      if (!on || result == AssistantSwitchResult.saved) {
        await companyOptIn(on: on, companyId: companyId);
      }
      if (on &&
          (result == AssistantSwitchResult.saved ||
              result == AssistantSwitchResult.refused)) {
        _requestRefresh?.call();
      }
      return result;
    } finally {
      _switching.remove(companyId);
      if (!_disposed) notifyListeners();
    }
  }

  static AssistantAvailability _switchedOn(AssistantAvailability a) =>
      AssistantAvailability(
        available: true,
        consentVersion: a.consentVersion,
        consentedVersion: a.consentedVersion,
        toolsHash: a.toolsHash,
        toolsHashRead: a.toolsHashRead,
        tools: a.tools,
      );

  /// The company switch changed here: the stored availability follows at
  /// once, so the admin goes straight on to their own consent. Turning it
  /// on makes it available only when the company switch was the one thing
  /// in the way (it is the last reason the server checks).
  Future<void> companyOptIn({required bool on, String? companyId}) async {
    // Only an admin can change the company switch; the server says so too.
    if (!_isAdmin) return;
    // The screen saved one company's setting: never mark another's.
    if (companyId != null && companyId != _companyId) return;
    if (!on) _turnedOn.remove(_companyId);
    final AssistantAvailability next;
    if (on && _availability.reason == AssistantUnavailableReason.companyOff) {
      next = _switchedOn(_availability);
    } else if (!on && _availability.available) {
      next = AssistantAvailability(
        available: false,
        reason: AssistantUnavailableReason.companyOff,
        consentVersion: _availability.consentVersion,
        consentedVersion: _availability.consentedVersion,
        toolsHash: _availability.toolsHash,
        toolsHashRead: _availability.toolsHashRead,
        tools: _availability.tools,
      );
    } else {
      return;
    }
    final target = _companyId;
    await _saveAvailability(target, next.toStored());
    if (target == _companyId) {
      _availability = next;
      _recompute();
      notifyListeners();
    }
  }

  /// "Turn off for me": withdraws consent and closes the panel.
  Future<void> withdrawConsent() async {
    // A change being made finishes first (the menu waits for it too):
    // forgetting the conversation mid-change would hide it from every guard.
    if (isWriting) return;
    final companyId = _companyId;
    await _changeConsent(() => _apiFor().withdrawConsent(), null);
    if (companyId != _companyId) return;
    // Forget what it read, now — or, while a change is being made, once it
    // settles (New chat waits for a change; retiring lets it finish).
    final old = _conversation;
    _conversation = null;
    _retire(old);
    close();
    notifyListeners();
  }

  int _sessionChanging = 0;
  bool _disposed = false;

  /// A company switch or sign-out is under way: no change may start.
  bool get sessionChanging => _sessionChanging > 0;

  /// Runs [body] — a company switch or a sign-out — with no change allowed
  /// to start until it is over, so none runs under a token about to go.
  Future<T> whileSessionChanges<T>(Future<T> Function() body) async {
    _sessionChanging++;
    notifyListeners();
    try {
      return await body();
    } finally {
      _sessionChanging--;
      if (!_disposed) notifyListeners();
    }
  }

  /// Waits, at most [timeout], for a change being made to settle — for a
  /// sign-out that can't ask the user to wait (the lock screen's).
  Future<void> changeSettled({
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final c = _conversation;
    if (c == null || !c.isWriting) return;
    final done = Completer<void>();
    void check() {
      if (!c.isWriting && !done.isCompleted) done.complete();
    }

    c.addListener(check);
    try {
      await done.future.timeout(timeout, onTimeout: () {});
    } finally {
      c.removeListener(check);
    }
  }

  Future<void> _changeConsent(
    Future<void> Function() call,
    int? version,
  ) async {
    // The company it was asked for, and its answer as it stood: a company
    // switch while the request is out must not save one company's state
    // into the other's row.
    final companyId = _companyId;
    final base = _availability;
    _consentBusy = true;
    notifyListeners();
    try {
      try {
        await call();
      } on AssistantRefusal catch (e) {
        // The server knew better (turned off, plan, an older app): follow
        // it, rather than loop on a generic error.
        if (companyId == _companyId) {
          _onRefused(e.type.wire, consenting: true);
        }
        rethrow;
      }
      _consentGiven[companyId] = version;
      unawaited(
        _prefs.write(
          DevicePrefKeys.assistantInstallConsent,
          version == null ? null : '$version',
        ),
      );
      // The latest answer for that company: a refresh may have landed
      // while the request was out.
      final patched = (companyId == _companyId ? _availability : base)
          .withConsent(version);
      // The session rebuilds from the companies row, which this rewrites.
      await _saveAvailability(companyId, patched.toStored());
      if (companyId == _companyId) {
        _availability = patched;
        _recompute();
      }
    } finally {
      _consentBusy = false;
      notifyListeners();
    }
  }

  void _onSession() {
    final s = _session.value;
    final userId = s?.userId ?? '';
    final company = s?.currentCompany;
    final companyId = s?.currentCompanyId ?? '';
    if (userId != _userId || companyId != _companyId) {
      if (userId != _userId) {
        _consentGiven.clear();
        _turnedOn.clear();
      }
      _userId = userId;
      _companyId = companyId;
      _retire(_conversation);
      _conversation = null;
      _overdue = null;
      _isNewAccount = false;
      _filesEInvoices = null;
      if (userId.isEmpty) _open = false;
    }
    var availability = company?.assistant ?? AssistantAvailability.missing;
    final turnedOn = _turnedOn[companyId];
    if (turnedOn != null &&
        availability.reason == AssistantUnavailableReason.companyOff &&
        _now().difference(turnedOn) < _turnedOnHold) {
      availability = _switchedOn(availability);
    }
    if (_consentGiven.containsKey(companyId)) {
      final given = _consentGiven[companyId];
      final reported = availability.consentedVersion;
      // Kept for the session — the row this device wrote reads the same as
      // a stale refresh's echo — unless the server reports a newer consent
      // (given on another device).
      if (given != null && reported != null && reported > given) {
        _consentGiven.remove(companyId);
      } else {
        availability = availability.withConsent(given);
      }
    }
    _availability = availability;
    _recompute(
      isAdmin: company?.isAdmin == true || company?.isOwner == true,
      isHosted: s?.isHosted ?? false,
      isDemo: s?.isDemo ?? false,
    );
    notifyListeners();
  }

  /// Disposes [conversation] — once any change it is making settled, so
  /// the change's outcome is logged and its lists refresh (a guarded company
  /// switch waits for it; this covers the paths that don't).
  void _retire(AssistantViewModel? conversation) {
    if (conversation == null) return;
    conversation.removeListener(_onConversation);
    _wasWriting = false;
    conversation.retire();
    if (!conversation.isWriting) {
      conversation.dispose();
      return;
    }
    void done() {
      if (conversation.isWriting) return;
      conversation.removeListener(done);
      // Not inside its own notification.
      scheduleMicrotask(conversation.dispose);
    }

    conversation.addListener(done);
  }

  /// iOS and macOS ship only through Apple's stores, which ask for an
  /// AI-data consent on the install itself (a debug build behaves the same,
  /// so it can be tested).
  final bool _asksPerInstall =
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  bool get _consentedOnThisInstall {
    if (!_asksPerInstall) return true;
    final agreed = int.tryParse(
      _prefs.read(DevicePrefKeys.assistantInstallConsent) ?? '',
    );
    return agreed != null && agreed >= _availability.consentVersion;
  }

  void _onPrefs() {
    final before = _entry;
    _recompute();
    if (_entry != before) notifyListeners();
  }

  bool _wasWriting = false;

  /// Whether the conversation is making a change the user approved; a
  /// company switch is refused until it settles.
  bool get isWriting => _conversation?.isWriting ?? false;

  void _onConversation() {
    final writing = isWriting;
    final now = activity;
    if (writing == _wasWriting && now == _lastActivity) return;
    _wasWriting = writing;
    _lastActivity = now;
    notifyListeners();
  }

  AssistantActivity _lastActivity = AssistantActivity.idle;

  /// What the conversation is doing, for the dot on its entry while the
  /// panel is closed: a change waiting for approval outranks working.
  AssistantActivity get activity {
    final c = _conversation;
    if (c == null) return AssistantActivity.idle;
    if (c.latestWaitingCard != null) return AssistantActivity.waiting;
    if (c.isWorking) return AssistantActivity.working;
    return AssistantActivity.idle;
  }

  bool _isAdmin = false;
  bool _isHosted = false;

  /// Whether this is Invoice Ninja's own hosting, whose use is limited.
  bool get isHosted => _isHosted;
  bool _isDemo = false;

  void _recompute({bool? isAdmin, bool? isHosted, bool? isDemo}) {
    _isAdmin = isAdmin ?? _isAdmin;
    _isHosted = isHosted ?? _isHosted;
    _isDemo = isDemo ?? _isDemo;
    _entry = assistantEntryFor(
      _availability,
      isAdmin: _isAdmin,
      isHosted: _isHosted,
      isDemo: _isDemo,
      selfHostedEnabled: _selfHosted?.value ?? false,
    );
    // An Apple build asks on this install too, whatever the server holds.
    if (_entry == AssistantEntry.chat && !_consentedOnThisInstall) {
      _entry = AssistantEntry.consent;
    }
    if (!_entry.showsEntry) _open = false;
  }

  /// Every message this app sent: a reply to one, still being written, is
  /// its own to stop.
  final Set<String> _startedMessages = {};

  AssistantApi _apiFor() => AssistantApi(_api);

  AssistantLoop _newLoop({required bool writes}) {
    final companyId = _companyId;
    final clients = AssistantClientCache((ids) => _loadClients(companyId, ids));
    final load = _loadRecords;
    final names = load == null
        ? null
        : AssistantNameCache((refs) async {
            final held = await load(companyId, refs);
            // A large account's lists load page by page.
            final missing = {
              for (final r in refs)
                if (!held.containsKey('${r.type}:${r.id}')) r,
            };
            return {
              for (final e in {
                ...held,
                if (missing.isNotEmpty)
                  ...await load(companyId, missing, fetchMissing: true),
              }.entries)
                e.key: e.value.label,
            };
          });
    var surcharges = const <String>[];
    return AssistantLoop(
      model: AssistantApiModelPort(
        _apiFor(),
        companyId: companyId,
        socket: _turnSocket,
        started: _startedMessages,
      ),
      tools: ClientPrefetchingToolPort(
        McpToolPort(McpClient(_api), companyId: companyId),
        clients,
        names: names,
        fetch: switch (_refreshClients) {
          null => null,
          final refresh => (ids) => refresh(companyId, ids),
        },
        onRecord: () async =>
            surcharges = await _surchargeLabels?.call(companyId) ?? const [],
      ),
      projector: AssistantResultProjector(
        clientLookup: clients.lookup,
        nameLookup: names?.lookup,
        companyCurrencyId: _companyCurrencyId(companyId),
        userId: _userId,
        precisionOf: switch (_currencyPrecision) {
          null => null,
          final precision => (id) => precision(companyId, id),
        },
        surchargeLabels: () => surcharges,
        // `edit_all` gives `view_all`, as on the server.
        ownRecordsOnly: () =>
            !(_session.value?.currentCompany?.can('view_all') ?? false),
        now: _now,
      ),
      device: _deviceTools?.call(companyId),
      toolsHash: _availability.toolsHashFor(writes: writes),
      // Reads only unless writes are on, whatever the server offers.
      phase: writes ? AssistantPhase.pitchWrites : AssistantPhase.readOnly,
      paymentTypes: _paymentTypes,
      codes: _codes,
    );
  }

  String _contextBlock(String? screen) {
    final now = _now();
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return assistantContextBlock(
      isoDate:
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}-'
          '${now.day.toString().padLeft(2, '0')}',
      weekday: weekdays[now.weekday - 1],
      timezone: now.timeZoneName,
      currencyCode: _companyCurrencyCode(_companyId) ?? '',
      locale: _locale.value?.toLanguageTag() ?? 'en',
      screen: screen,
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _session.removeListener(_onSession);
    _prefs.removeListener(_onPrefs);
    _selfHosted?.removeListener(_onSession);
    unawaited(_onlineSub?.cancel());
    _writesEnabled?.removeListener(_onWritesToggled);
    _conversation?.removeListener(_onConversation);
    _conversation?.dispose();
    super.dispose();
  }
}

/// What this device knows about the records a change names: whether the
/// company files e-invoices, and which of them have unsynced changes or an
/// open editor.
class AssistantDeviceChecks {
  const AssistantDeviceChecks({
    required this.filesEInvoices,
    required this.isVerifactu,
    this.unsynced = const {},
    this.openInEditor = const {},
  });

  final bool filesEInvoices;
  final bool isVerifactu;
  final Set<String> unsynced;
  final Set<String> openInEditor;
}

/// What the assistant's conversation is doing, seen from outside the panel.
enum AssistantActivity {
  idle,

  /// A reply is streaming, or a change is being made.
  working,

  /// A proposed change waits for the user's approval.
  waiting,
}
