import 'dart:math';

import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/data/repositories/auth/auth_session.dart';
import 'package:admin/data/services/api_client.dart';
import 'package:admin/data/services/assistant/assistant_api.dart';
import 'package:admin/data/services/assistant/assistant_ports.dart';
import 'package:admin/data/services/mcp/mcp_client.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/assistant/assistant_loop.dart';
import 'package:admin/domain/assistant/assistant_tools.dart';
import 'package:admin/domain/assistant/assistant_transcript.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_write_runner.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/domain/assistant/result_projector.dart';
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
    Future<void> Function(String companyId, AssistantWriteOutcome outcome)?
    refreshAfterWrite,
    ValueListenable<bool>? writesEnabled,
    Future<({bool inclusiveTaxes, String clientNotes})> Function(
      String companyId,
      String clientId,
    )?
    createDefaults,
    Future<Map<String, List<AssistantContact>>> Function(
      String companyId,
      Set<String> clientIds,
    )?
    loadContacts,
  }) : _session = session,
       _loadContacts = loadContacts,
       _createDefaults = createDefaults,
       _deviceChecks = deviceChecks,
       _refreshAfterWrite = refreshAfterWrite,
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
    _selfHosted?.addListener(_onSession);
    _writesEnabled?.addListener(_onWritesToggled);
    _onSession();
  }

  final ValueListenable<AuthSession?> _session;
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
  final Future<void> Function(String, AssistantWriteOutcome)?
  _refreshAfterWrite;

  /// Phase 2: the assistant proposes changes (Debug Panel until launch).
  final ValueListenable<bool>? _writesEnabled;
  final Future<({bool inclusiveTaxes, String clientNotes})> Function(
    String companyId,
    String clientId,
  )?
  _createDefaults;

  final Future<Map<String, List<AssistantContact>>> Function(
    String companyId,
    Set<String> clientIds,
  )?
  _loadContacts;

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

  /// Whether a reply can be reported from here.
  bool get canReport => _sendReport != null;

  /// Sends a reply, and the question it answered, to support for review.
  Future<void> report({required String question, required String reply}) =>
      _sendReport!(
        'AI assistant reply reported from the app.\n\n'
        'Question:\n$question\n\nReply:\n$reply\n\n'
        'Tools: ${_availability.toolsHash}',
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

  /// The active company's conversation; created on first use.
  AssistantViewModel get conversation =>
      _conversation ??= _newConversation(_companyId);

  AssistantViewModel _newConversation(String companyId) {
    final writes = _writes ? _writeService(companyId) : null;
    return AssistantViewModel(
      // Every loop of this conversation, New chat's included, has the phase
      // its runner was made for.
      newLoop: () => _newLoop(writes: writes != null),
      contextBlock: _contextBlock,
      onRefused: _onRefused,
      runWrite: writes?.run,
      loadCard: writes == null
          ? null
          : (write) async {
              final plan = await writes.planFor(write);
              final createFor = plan == null
                  ? '${write.call.data['client_id'] ?? ''}'
                  : '';
              final clientIds = {
                for (final r in plan?.rows ?? const <AssistantPlanRow>[])
                  r.invoice.clientId,
                createFor,
              }..remove('');
              final defaults = createFor.isEmpty || _createDefaults == null
                  ? null
                  : await _createDefaults(companyId, createFor);
              return AssistantCardData(
                plan: plan,
                clients: await _loadClients(companyId, clientIds),
                inclusiveTaxes: defaults?.inclusiveTaxes ?? false,
                clientNotes: defaults?.clientNotes ?? '',
                contacts: write.call.data['action'] == 'email'
                    ? await _contactsFor(companyId, clientIds)
                    : const {},
              );
            },
    );
  }

  Future<Map<String, List<AssistantContact>>> _contactsFor(
    String companyId,
    Set<String> clientIds,
  ) async {
    final load = _loadContacts;
    if (load == null) return const {};
    return load(companyId, clientIds..remove(''));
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
          canCreateInvoice: company?.can('create_invoice') ?? false,
          canCreatePayment: company?.can('create_payment') ?? false,
          maySendEmails: company?.maySendEmails ?? false,
        );
      },
      checks: (invoices) async {
        final device = await _deviceChecks!(companyId, [
          for (final i in invoices) i.id,
        ]);
        final contacts = await _contactsFor(companyId, {
          for (final i in invoices) i.clientId,
        });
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
          contacts: contacts,
        );
      },
      refresh: (outcome) => _refreshAfterWrite!(companyId, outcome),
    );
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
        next = _availability.withConsent(null);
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
        );
      case 'plan_required':
        next = AssistantAvailability(
          available: false,
          reason: AssistantUnavailableReason.plan,
          consentVersion: _availability.consentVersion,
          consentedVersion: _availability.consentedVersion,
          toolsHash: _availability.toolsHash,
          toolsHashRead: _availability.toolsHashRead,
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

  /// The company switch changed here: the stored availability follows at
  /// once, so the admin goes straight on to their own consent. Turning it
  /// on makes it available only when the company switch was the one thing
  /// in the way (it is the last reason the server checks).
  Future<void> companyOptIn({required bool on}) async {
    // Only an admin can change the company switch; the server says so too.
    if (!_isAdmin) return;
    final AssistantAvailability next;
    if (on && _availability.reason == AssistantUnavailableReason.companyOff) {
      next = AssistantAvailability(
        available: true,
        consentVersion: _availability.consentVersion,
        consentedVersion: _availability.consentedVersion,
        toolsHash: _availability.toolsHash,
        toolsHashRead: _availability.toolsHashRead,
      );
    } else if (!on && _availability.available) {
      next = AssistantAvailability(
        available: false,
        reason: AssistantUnavailableReason.companyOff,
        consentVersion: _availability.consentVersion,
        consentedVersion: _availability.consentedVersion,
        toolsHash: _availability.toolsHash,
        toolsHashRead: _availability.toolsHashRead,
      );
    } else {
      return;
    }
    final companyId = _companyId;
    await _saveAvailability(companyId, next.toStored());
    if (companyId == _companyId) {
      _availability = next;
      _recompute();
      notifyListeners();
    }
  }

  /// "Turn off for me": withdraws consent and closes the panel.
  Future<void> withdrawConsent() async {
    await _changeConsent(() => _apiFor().withdrawConsent(), null);
    _conversation?.newChat();
    close();
  }

  Future<void> _changeConsent(
    Future<void> Function() call,
    int? version,
  ) async {
    final companyId = _companyId;
    _consentBusy = true;
    notifyListeners();
    try {
      await call();
      final patched = _availability.withConsent(version);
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
      _userId = userId;
      _companyId = companyId;
      _conversation?.dispose();
      _conversation = null;
      if (userId.isEmpty) _open = false;
    }
    _availability = company?.assistant ?? AssistantAvailability.missing;
    _recompute(
      isAdmin: company?.isAdmin == true || company?.isOwner == true,
      isHosted: s?.isHosted ?? false,
      isDemo: s?.isDemo ?? false,
    );
    notifyListeners();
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
    return AssistantLoop(
      model: AssistantApiModelPort(_apiFor(), companyId: companyId),
      tools: ClientPrefetchingToolPort(
        McpToolPort(McpClient(_api), companyId: companyId),
        clients,
      ),
      projector: AssistantResultProjector(
        clientLookup: clients.lookup,
        companyCurrencyId: _companyCurrencyId(companyId),
      ),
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
    _session.removeListener(_onSession);
    _selfHosted?.removeListener(_onSession);
    _writesEnabled?.removeListener(_onWritesToggled);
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
