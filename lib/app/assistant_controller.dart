import 'dart:async';
import 'dart:math';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_ports.dart';
import 'package:admin/data/services/assistant/assistant_turn_stream.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_device_tools.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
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
      List<String> invoiceIds,
    )?
    deviceChecks,
    Future<void> Function(
      String companyId,
      AssistantDoc doc,
      AssistantWriteOutcome outcome,
    )?
    refreshAfterWrite,
    void Function()? requestRefresh,
    ValueListenable<bool>? writesEnabled,
    Future<AssistantCreateDefaults> Function(String companyId, String clientId)?
    createDefaults,
    Future<void> Function(String companyId, Set<String> clientIds)?
    refreshClients,
    Future<Set<String>> Function(String companyId, Set<String> clientIds)?
    markPaidReceipts,
    Stream<bool>? online,
    AssistantTurnSocket? turnSocket,
    Future<Map<String, AssistantRecordInfo>> Function(
      String companyId,
      Set<AssistantRecordRef> refs, {
      bool fetchMissing,
    })?
    loadRecords,
    Future<List<AssistantOverdueTotal>> Function(String companyId)? loadOverdue,
    AssistantDevicePort Function(String companyId)? deviceTools,
    int Function(String companyId, String? currencyId)? currencyPrecision,
    Future<List<String>> Function(String companyId)? surchargeLabels,
  }) : _session = session,
       _currencyPrecision = currencyPrecision,
       _surchargeLabels = surchargeLabels,
       _deviceTools = deviceTools,
       _loadRecords = loadRecords,
       _loadOverdue = loadOverdue,
       _turnSocket = turnSocket,
       _createDefaults = createDefaults,
       _refreshClients = refreshClients,
       _markPaidReceipts = markPaidReceipts,
       _deviceChecks = deviceChecks,
       _refreshAfterWrite = refreshAfterWrite,
       _requestRefresh = requestRefresh,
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
  final Future<AssistantDeviceChecks> Function(String, List<String>)?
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
  final Future<Set<String>> Function(String, Set<String>)? _markPaidReceipts;

  /// Records as this device holds them, to name the ones a reply links.
  final Future<Map<String, AssistantRecordInfo>> Function(
    String,
    Set<AssistantRecordRef>, {
    bool fetchMissing,
  })?
  _loadRecords;

  /// What is past due on this device, for the empty chat's money starter.
  final Future<List<AssistantOverdueTotal>> Function(String)? _loadOverdue;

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

  /// Whether the sidebar row still shows its "new" dot.
  bool get isNew =>
      _entry.offersShortcut &&
      !(_prefs.read(DevicePrefKeys.assistantSeen) ?? false);

  /// The consent text version to show and send.
  int get consentVersion => _availability.consentVersion;

  bool get isConsentBusy => _consentBusy;

  /// Ends a reply still streaming as Interrupted (the app went to the
  /// background on a phone); a change being made carries on.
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
              final createFor = clone != null
                  ? clone.source.clientId
                  : plan == null
                  ? '${write.call.data['client_id'] ?? ''}'
                  : '';
              final clientIds = {
                for (final r in plan?.rows ?? const <AssistantPlanRow>[])
                  r.invoice.clientId,
                createFor,
              }..remove('');
              // The card shows the clients as the server has them now: this
              // device may hold a stale copy, or none (large accounts load
              // page by page).
              await _refreshClients?.call(companyId, clientIds);
              final defaults = createFor.isEmpty || _createDefaults == null
                  ? null
                  : await _createDefaults(companyId, createFor);
              final markPaid = write.call.data['action'] == 'mark_paid';
              return AssistantCardData(
                plan: plan,
                clients: await _loadClients(companyId, clientIds),
                create: defaults,
                clone: clone,
                blockedKey: writes.cannotCreate(write),
                receiptClientIds: markPaid && _markPaidReceipts != null
                    ? await _markPaidReceipts(companyId, clientIds)
                    : const {},
              );
            },
    );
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
          canCreatePayment: company?.can('create_payment') ?? false,
          maySendEmails: company?.maySendEmails ?? false,
        );
      },
      checks: (invoices) async {
        final device = await _deviceChecks!(companyId, [
          for (final i in invoices) i.id,
        ]);
        final session = _session.value;
        return AssistantPlanChecks(
          mayEdit: (i) =>
              session?.canEditRecord(
                'invoice',
                createdBy: i.userId,
                assignedTo: i.assignedUserId,
                recordId: i.id,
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
    return AssistantAbilities(
      changes: offersChanges,
      createInvoices: can('create_invoice'),
      editInvoices: can('edit_invoice'),
      createPayments: can('create_payment'),
      sendEmails: company?.maySendEmails ?? false,
      // Until it is read: better to offer less than what is then refused.
      filesEInvoices: _filesEInvoices ?? _deviceChecks != null,
    );
  }

  /// Whether the company files e-invoices, as last read for the suggestions;
  /// null until it is.
  bool? _filesEInvoices;

  /// What is past due on this device, as last read for the starters; null
  /// until it is.
  List<AssistantOverdueTotal>? get overdue => _overdue;
  List<AssistantOverdueTotal>? _overdue;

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

    await Future.wait([
      read(_loadOverdue?.call(companyId), (v) => _overdue = v),
      read(
        _deviceChecks?.call(companyId, const []),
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
  void _onRefused(String code) {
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
        // Off for the company (or for everyone, briefly): the next refresh
        // says which. This also undoes a local opt-in that ran ahead of a
        // company save the server has not applied.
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
        _entry.offersShortcut) {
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

  /// The company switch changed here: the stored availability follows at
  /// once, so the admin goes straight on to their own consent. Turning it
  /// on makes it available only when the company switch was the one thing
  /// in the way (it is the last reason the server checks).
  Future<void> companyOptIn({required bool on, String? companyId}) async {
    // Only an admin can change the company switch; the server says so too.
    if (!_isAdmin) return;
    // The screen saved one company's setting: never mark another's.
    if (companyId != null && companyId != _companyId) return;
    final AssistantAvailability next;
    if (on && _availability.reason == AssistantUnavailableReason.companyOff) {
      next = AssistantAvailability(
        available: true,
        consentVersion: _availability.consentVersion,
        consentedVersion: _availability.consentedVersion,
        toolsHash: _availability.toolsHash,
        toolsHashRead: _availability.toolsHashRead,
        tools: _availability.tools,
      );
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
        if (companyId == _companyId) _onRefused(e.type.wire);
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
      if (userId != _userId) _consentGiven.clear();
      _userId = userId;
      _companyId = companyId;
      _retire(_conversation);
      _conversation = null;
      _overdue = null;
      _filesEInvoices = null;
      if (userId.isEmpty) _open = false;
    }
    var availability = company?.assistant ?? AssistantAvailability.missing;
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

  String _sessionId() {
    final stored = _prefs.read(DevicePrefKeys.assistantSession);
    if (stored != null && stored.isNotEmpty) return stored;
    final random = Random.secure();
    final id = [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    _prefs.write(DevicePrefKeys.assistantSession, id);
    return id;
  }

  AssistantApi _apiFor() => AssistantApi(_api, sessionId: _sessionId());

  AssistantLoop _newLoop({required bool writes}) {
    final companyId = _companyId;
    final clients = AssistantClientCache((ids) => _loadClients(companyId, ids));
    var surcharges = const <String>[];
    return AssistantLoop(
      model: AssistantApiModelPort(
        _apiFor(),
        companyId: companyId,
        socket: _turnSocket,
      ),
      tools: ClientPrefetchingToolPort(
        McpToolPort(McpClient(_api), companyId: companyId),
        clients,
        fetch: switch (_refreshClients) {
          null => null,
          final refresh => (ids) => refresh(companyId, ids),
        },
        onRecord: () async =>
            surcharges = await _surchargeLabels?.call(companyId) ?? const [],
      ),
      projector: AssistantResultProjector(
        clientLookup: clients.lookup,
        companyCurrencyId: _companyCurrencyId(companyId),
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

/// What this device knows about the invoices a change names: whether the
/// company files e-invoices, and which invoices have unsynced changes or an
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
