import 'dart:async';

import 'package:decimal/decimal.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/client.dart';
import 'package:admin/data/models/domain/invoice.dart';
import 'package:admin/data/models/domain/payment.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/payments/view_models/payment_edit_view_model.dart';
import 'package:admin/ui/features/payments/widgets/edit/open_amount.dart';
import 'package:admin/ui/features/payments/widgets/edit/payment_allocations_section.dart';
import 'package:admin/utils/formatting.dart';
import 'package:admin/utils/number_label.dart';

/// Start a new payment from an invoice instead of a client (React's "client
/// *or* invoice"): picking one fills the client and allocates the invoice's
/// open amount. Lists the unpaid invoices and the drafts — every client's
/// until one is chosen, then that client's — newest first. A draft is
/// payable: the server takes a payment on one up to its amount and marks it
/// sent (no email), as v1 and React both allow.
///
/// It holds only the newest fifty (`InvoiceRepository.watchPayable`); a typed
/// query searches the whole cache, then the server, through
/// [SearchableDropdownField.searchItems].
///
/// It is drawn only while no client is chosen: picking an invoice chooses
/// its client, and from then on the Apply to invoices table
/// (`payment_apply_invoices.dart`) lists that client's invoices with this one
/// ticked.
class PaymentInvoicePicker extends StatefulWidget {
  const PaymentInvoicePicker({
    super.key,
    required this.vm,
    required this.formatter,
  });
  final PaymentEditViewModel vm;
  final Formatter? formatter;

  @override
  State<PaymentInvoicePicker> createState() => PaymentInvoicePickerState();
}

class PaymentInvoicePickerState extends State<PaymentInvoicePicker> {
  /// How many of the newest payable invoices the untouched field holds. The
  /// popover shows its first twenty; a typed query searches the whole cache
  /// (and the server) through [_search], so this is a window, not a limit on
  /// what can be found.
  static const int _windowSize = 50;
  static const Duration _searchDebounce = Duration(milliseconds: 280);

  late final Services _services;

  /// The newest payable invoices — everyone's, or the chosen client's. Made
  /// once per client, never in `build`: the form rebuilds this on every
  /// keystroke, and it used to hold two thousand decoded invoices and every
  /// client, re-sorted per build.
  StreamSubscription<List<Invoice>>? _windowSub;
  String? _windowFor;
  List<Invoice> _window = const [];

  /// The client [_window] was read for — behind [_windowFor] until the new
  /// client's window lands.
  String _windowClient = '';

  /// Supersede guard: an emission still naming its clients must not land
  /// over a newer one.
  int _windowSeq = 0;

  /// The clients the listed invoices belong to — looked up by id for the rows
  /// on screen, not by watching every client.
  final Map<String, Client> _clientsById = {};

  /// The client whose unpaid invoices were last fetched; `''` is everyone's.
  String? _fetchedFor;
  Timer? _warmTimer;

  /// Supersede guard for [_search]: only the newest query may ask the
  /// server, or flip [_searching].
  int _searchSeq = 0;

  /// The pause before a query nothing local matches goes to the server, so
  /// a typed word is one request, not one per letter. Completes `false` when
  /// a newer query (or dispose) takes over.
  Timer? _serverTimer;
  Completer<bool>? _serverWait;

  /// True while the newest query waits on the server — the field's suffix
  /// shows a spinner (`SearchableDropdownField.searching`).
  final ValueNotifier<bool> _searching = ValueNotifier(false);

  PaymentEditViewModel get vm => widget.vm;

  @override
  void initState() {
    super.initState();
    _services = context.read<Services>();
    _bind();
  }

  @override
  void didUpdateWidget(PaymentInvoicePicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bind();
  }

  @override
  void dispose() {
    _windowSub?.cancel();
    _warmTimer?.cancel();
    _cancelServerWait();
    _searching.dispose();
    super.dispose();
  }

  void _bind() {
    final clientId = vm.draft.clientId;
    if (clientId != _windowFor) {
      _windowFor = clientId;
      _windowSub?.cancel();
      _windowSub = _services.invoices
          .watchPayable(
            companyId: vm.companyId,
            clientId: clientId.isEmpty ? null : clientId,
            limit: _windowSize,
          )
          .listen((rows) async {
            final seq = ++_windowSeq;
            await _resolveClients(rows);
            if (!mounted || seq != _windowSeq) return;
            setState(() {
              _window = rows;
              _windowClient = clientId;
            });
          });
    }
    _fetch();
  }

  /// Reads the clients of [rows] that aren't named yet — at most a window's
  /// worth, through the repository's decoded-row cache.
  Future<void> _resolveClients(List<Invoice> rows) async {
    final missing = {
      for (final i in rows)
        if (i.clientId.isNotEmpty && !_clientsById.containsKey(i.clientId))
          i.clientId,
    };
    if (missing.isEmpty) return;
    try {
      final clients = await _services.clients.getByIds(
        companyId: vm.companyId,
        ids: missing,
      );
      for (final c in clients) {
        _clientsById[c.id] = c;
      }
    } catch (_) {
      // A row whose client can't be read is still listed, unnamed.
    }
  }

  /// A typed query: the payable invoices the local list search finds for it,
  /// across the whole cache; when that is nothing, the server's answer — a
  /// large account's invoice is often not cached (the `ClientPickerField`
  /// rule: ask before concluding it isn't there). The server is asked only
  /// once typing pauses ([_searchDebounce]), and the field shows a spinner
  /// until it answers.
  Future<List<Invoice>> _search(String query) async {
    final seq = ++_searchSeq;
    final clientId = vm.draft.clientId;
    Future<List<Invoice>> local() => _services.invoices
        .watchPayable(
          companyId: vm.companyId,
          clientId: clientId.isEmpty ? null : clientId,
          search: query,
          limit: _windowSize,
        )
        .first;
    var rows = await local();
    // Superseded: `RawAutocomplete` drops this answer anyway, and the newer
    // query owns the spinner and the server.
    if (!mounted || seq != _searchSeq) return rows;
    if (rows.isEmpty) {
      _warmTimer?.cancel();
      _setSearching(seq, true);
      try {
        if (!await _pauseBeforeServer()) return rows;
        await _fetchSearch(query, clientId);
        if (!mounted || seq != _searchSeq) return const [];
        rows = await local();
      } finally {
        _setSearching(seq, false);
      }
    } else {
      _cancelServerWait();
      _setSearching(seq, false);
      _warmTimer?.cancel();
      _warmTimer = Timer(_searchDebounce, () {
        if (mounted) unawaited(_fetchSearch(query, clientId));
      });
    }
    await _resolveClients(rows);
    return rows;
  }

  /// Waits [_searchDebounce]; false when a newer query or dispose cut it
  /// short.
  Future<bool> _pauseBeforeServer() {
    _cancelServerWait();
    final wait = _serverWait = Completer<bool>();
    _serverTimer = Timer(_searchDebounce, () {
      if (!wait.isCompleted) wait.complete(true);
    });
    return wait.future;
  }

  void _cancelServerWait() {
    _serverTimer?.cancel();
    _serverTimer = null;
    final wait = _serverWait;
    if (wait != null && !wait.isCompleted) wait.complete(false);
    _serverWait = null;
  }

  /// Only the newest query flips the spinner, so an older one finishing late
  /// can't switch off the spinner a newer one still needs.
  void _setSearching(int seq, bool value) {
    if (!mounted || seq != _searchSeq) return;
    _searching.value = value;
  }

  Future<void> _fetchSearch(String query, String clientId) => _services.invoices
      .ensurePageLoaded(
        companyId: vm.companyId,
        page: 1,
        search: query,
        extraFilters: {
          if (clientId.isNotEmpty && !clientId.startsWith('tmp_'))
            'client_id': {clientId},
          'client_status': const {'draft', 'unpaid'},
        },
      )
      .then((_) {}, onError: (Object _) {});

  /// A list page doesn't bring every unpaid invoice or draft, so ask the
  /// server for the first page of them — everyone's, or the chosen client's.
  /// Best effort: offline, the cached ones are what there is.
  void _fetch() {
    final clientId = vm.draft.clientId;
    if (clientId == _fetchedFor) return;
    _fetchedFor = clientId;
    if (clientId.isEmpty) {
      _services.invoices
          .ensurePageLoaded(
            companyId: vm.companyId,
            page: 1,
            extraFilters: const {
              'client_status': {'draft', 'unpaid'},
            },
          )
          .ignore();
    } else {
      _services.invoices
          .ensureUnpaidForClientLoaded(
            companyId: vm.companyId,
            clientId: clientId,
          )
          .ignore();
      if (!clientId.startsWith('tmp_')) {
        _services.invoices
            .ensurePageLoaded(
              companyId: vm.companyId,
              page: 1,
              extraFilters: {
                'client_id': {clientId},
                'client_status': const {'draft'},
              },
            )
            .ignore();
      }
    }
  }

  /// The invoice's identity: number, draft marker, and, while no client is
  /// chosen, the client. Once one is, every row would repeat its name, and on
  /// an agency billed per end client that name pushed the invoice number
  /// itself into the ellipsis (beta feedback). The open amount is not in it:
  /// it is the row's trailing value ([OpenAmountText]), as in v1, so the
  /// label can give way without taking the amount with it.
  ///
  /// [chosenClientId] is the one captured when the row list was built, never
  /// read live: the field compares the old label against the new one to
  /// follow a relabel, and a live read would make both agree.
  String _label(
    BuildContext context,
    Invoice invoice,
    Client? client, {
    required String chosenClientId,
  }) {
    final name = chosenClientId.isEmpty ? client?.displayName ?? '' : '';
    return [
      invoice.number.isEmpty
          ? context.tr('pending')
          : numberLabel(invoice.number),
      if (invoice.isDraft) context.tr('draft'),
      if (name.isNotEmpty) name,
    ].join('  ·  ');
  }

  void _onPicked(Invoice? invoice, Client? client) {
    if (invoice == null) {
      vm.clearInvoiceAllocations();
      return;
    }
    final target = AllocationTarget(
      id: invoice.id,
      number: invoice.number,
      balance: invoice.balanceOrAmount,
      partial: invoice.partial,
    );
    vm.startFromInvoice(
      clientId: invoice.clientId,
      clientCurrencyId: client?.currencyId ?? '',
      openAmount: target.balance,
      allocation: Paymentable(
        invoiceId: invoice.id,
        amount: computeAutoFillAmount(
          kind: AllocationKind.invoice,
          target: target,
          paymentAmount: vm.autoFillCap,
          allocatedExcludingThisRow: Decimal.zero,
        ),
        refunded: Decimal.zero,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final clientId = vm.draft.clientId;
    final clientsById = _clientsById;
    final allocated = [
      for (final p in vm.draft.paymentables)
        if (p.invoiceId.isNotEmpty) p.invoiceId,
    ];
    // The previous client's window, until this one's lands.
    final items = _windowClient == clientId
        ? _window
        : [
            for (final i in _window)
              if (i.clientId == clientId) i,
          ];
    Invoice? selected;
    if (allocated.length == 1) {
      for (final i in items) {
        if (i.id == allocated.single) {
          selected = i;
          break;
        }
      }
    }
    return SearchableDropdownField<Invoice>(
      label: context.tr('invoice'),
      // The same list instance until the window emits, so the field's folded
      // labels are reused across the form's rebuilds.
      items: items,
      initialValue: selected,
      emptyHintKey: 'no_open_invoices',
      displayString: (i) =>
          _label(context, i, clientsById[i.clientId], chosenClientId: clientId),
      optionTrailingBuilder: (context, i) => OpenAmountText(
        amount: i.balanceOrAmount,
        formatter: widget.formatter,
        currencyId: clientsById[i.clientId]?.currencyId,
      ),
      searchTextOf: (i) => openAmountSearchText(
        i.balanceOrAmount,
        widget.formatter,
        clientsById[i.clientId]?.currencyId,
      ),
      searchItems: _search,
      searching: _searching,
      idOf: (i) => i.id,
      onChanged: (i) =>
          _onPicked(i, i == null ? null : clientsById[i.clientId]),
    );
  }
}
