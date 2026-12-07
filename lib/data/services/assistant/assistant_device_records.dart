import 'dart:convert';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/models/value/date.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_invoice_row.dart';
import 'package:admin/domain/assistant/result_projector.dart';
import 'package:admin/domain/sidebar_badge_modes.dart';

/// What the AI assistant reads from this device for the user's own screen:
/// the names of the records a reply links, what is past due, and whether the
/// device holds everything. None of it reaches the model, but for the names of
/// the vendors and categories of the expenses it reads, and of the statuses of
/// the tasks.
class AssistantDeviceRecords {
  AssistantDeviceRecords(this._db, {this.refresh, Date Function()? today})
    : _today = today ?? Date.today;

  final AppDatabase _db;

  /// Brings records of one type from the server, best effort: lists load page
  /// by page, so on a large account a record a reply links may never have
  /// been on this device.
  final Future<void> Function(String companyId, String type, Set<String> ids)?
  refresh;
  final Date Function() _today;

  /// The most records of one type fetched for one reply's links.
  static const int _kMaxFetched = 10;

  /// The records of [refs] this device holds, keyed `type:id`; the ones it
  /// doesn't are absent. With [fetchMissing], those are asked for first.
  Future<Map<String, AssistantRecordInfo>> load(
    String companyId,
    Set<AssistantRecordRef> refs, {
    bool fetchMissing = false,
  }) async {
    final out = <String, AssistantRecordInfo>{};
    for (final type in {for (final r in refs) r.type}) {
      final ids = {
        for (final r in refs)
          if (r.type == type) r.id,
      };
      final fetch = refresh;
      if (fetchMissing && fetch != null) {
        try {
          await fetch(companyId, type, ids.take(_kMaxFetched).toSet());
        } catch (_) {
          // The link falls back to what the model called it.
        }
      }
      final found = await _of(companyId, type, ids);
      out.addAll({for (final e in found.entries) '$type:${e.key}': e.value});
    }
    return out;
  }

  Future<Map<String, AssistantRecordInfo>> _of(
    String companyId,
    String type,
    Set<String> ids,
  ) async {
    switch (type) {
      case 'invoice':
        final rows = await _db.invoiceDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        final names = await _clientNames(companyId, {
          for (final r in rows) r.clientId,
        });
        final today = _today();
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              label: _join([r.number, names[r.clientId]?.label]),
              clientName: names[r.clientId]?.own ?? '',
              overdue: AssistantInvoiceRow({
                'status_id': r.statusId,
                'balance': r.balance,
                'due_date': r.dueDate,
                'partial_due_date': r.partialDueDate,
                'is_deleted': r.isDeleted,
              }).isOverdue(today),
            ),
        };
      case 'quote':
        final rows = await _db.quoteDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        final names = await _clientNames(companyId, {
          for (final r in rows) r.clientId,
        });
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              label: _join([r.number, names[r.clientId]?.label]),
              clientName: names[r.clientId]?.own ?? '',
            ),
        };
      case 'recurring_invoice':
        final rows = await _db.recurringInvoiceDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        final names = await _clientNames(companyId, {
          for (final r in rows) r.clientId,
        });
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              label: _join([r.number, names[r.clientId]?.label]),
              clientName: names[r.clientId]?.own ?? '',
            ),
        };
      case 'client':
        final names = await _clientNames(companyId, ids);
        return {
          for (final e in names.entries)
            e.key: AssistantRecordInfo(
              label: e.value.label,
              clientName: e.value.own,
            ),
        };
      case 'payment':
        final rows = await _db.paymentDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        final names = await _clientNames(companyId, {
          for (final r in rows) r.clientId,
        });
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              // Never the client alone, which is not this payment.
              label: r.number.isEmpty
                  ? ''
                  : _join([r.number, names[r.clientId]?.label]),
              clientName: names[r.clientId]?.own ?? '',
            ),
        };
      case 'product':
        final rows = await _db.productDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        return {
          for (final r in rows) r.id: AssistantRecordInfo(label: r.productKey),
        };
      case 'vendor':
        final rows = await _db.vendorDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        return {for (final r in rows) r.id: AssistantRecordInfo(label: r.name)};
      case 'project':
        final rows = await _db.projectDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        return {for (final r in rows) r.id: AssistantRecordInfo(label: r.name)};
      case 'task':
        final rows = await _db.taskDao.getByIds(companyId: companyId, ids: ids);
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              label: _join([
                r.taskNumber,
                assistantCleanText(r.description.split('\n').first, max: 60),
              ]),
              running: r.isRunning,
              billed: r.invoiceId.isNotEmpty,
            ),
        };
      case 'task_status':
        final rows = await _db.taskStatusDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        return {for (final r in rows) r.id: AssistantRecordInfo(label: r.name)};
      case 'expense_category':
        final names = await _db.expenseCategoryDao.namesOf(
          companyId: companyId,
        );
        return {
          for (final id in ids)
            if (names[id] case final name?)
              id: AssistantRecordInfo(label: name),
        };
      case 'expense':
        final rows = await _db.expenseDao.getByIds(
          companyId: companyId,
          ids: ids,
        );
        final vendors = {
          for (final v in await _db.vendorDao.getByIds(
            companyId: companyId,
            ids: [
              for (final r in rows)
                if (r.vendorId.isNotEmpty) r.vendorId,
            ],
          ))
            v.id: v.name,
        };
        return {
          for (final r in rows)
            r.id: AssistantRecordInfo(
              // Never the vendor alone, which is not this expense.
              label: r.number.isEmpty
                  ? ''
                  : _join([r.number, vendors[r.vendorId]]),
            ),
        };
    }
    return const {};
  }

  /// The records of [doc] made on this device and not sent yet, as the server
  /// would list them.
  Future<List<Map<Object?, Object?>>> unsent(
    String companyId,
    AssistantDoc doc,
  ) async {
    final payloads = switch (doc) {
      AssistantDoc.client => await _db.clientDao.unsentPayloads(companyId),
      AssistantDoc.product => await _db.productDao.unsentPayloads(companyId),
      AssistantDoc.vendor => await _db.vendorDao.unsentPayloads(companyId),
      AssistantDoc.expense => await _db.expenseDao.unsentPayloads(companyId),
      AssistantDoc.task => await _db.taskDao.unsentPayloads(companyId),
      AssistantDoc.project => await _db.projectDao.unsentPayloads(companyId),
      AssistantDoc.invoice ||
      AssistantDoc.quote ||
      AssistantDoc.recurringInvoice ||
      AssistantDoc.payment => const <String, String>{},
    };
    return [
      for (final MapEntry(key: id, value: payload) in payloads.entries)
        if (jsonDecode(payload) case final Map<String, Object?> json)
          {...json, 'id': id},
    ];
  }

  /// Whether each of [ids], of [doc], is archived or deleted as this device has
  /// it; one it doesn't hold is absent.
  Future<Map<String, ({bool archived, bool deleted})>> states(
    String companyId,
    AssistantDoc doc,
    Iterable<String> ids,
  ) async {
    ({bool archived, bool deleted}) state(int? archivedAt, bool deleted) =>
        (archived: (archivedAt ?? 0) != 0, deleted: deleted);
    switch (doc) {
      case AssistantDoc.invoice:
        return {
          for (final r in await _db.invoiceDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.quote:
        return {
          for (final r in await _db.quoteDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.recurringInvoice:
        return {
          for (final r in await _db.recurringInvoiceDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.payment:
        return {
          for (final r in await _db.paymentDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.client:
        return {
          for (final r in await _db.clientDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.product:
        return {
          for (final r in await _db.productDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.vendor:
        return {
          for (final r in await _db.vendorDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.expense:
        return {
          for (final r in await _db.expenseDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.task:
        return {
          for (final r in await _db.taskDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
      case AssistantDoc.project:
        return {
          for (final r in await _db.projectDao.getByIds(
            companyId: companyId,
            ids: ids,
          ))
            r.id: state(r.archivedAt, r.isDeleted),
        };
    }
  }

  /// Clients by what the user's lists call them, which can be a contact's
  /// name, and by their own names; one with neither is absent.
  Future<Map<String, ({String label, String own})>> _clientNames(
    String companyId,
    Set<String> ids,
  ) async => {
    for (final r in await _db.clientDao.getByIds(
      companyId: companyId,
      ids: ids.where((id) => id.isNotEmpty),
    ))
      if ((r.displayName.isNotEmpty ? r.displayName : r.name) case final name
          when name.isNotEmpty)
        r.id: (label: name, own: r.name),
  };

  static String _join(List<String?> parts) => [
    for (final p in parts)
      if (p != null && p.isNotEmpty) p,
  ].join(' · ');

  /// What is past due on this device, per currency.
  Future<List<AssistantOverdueTotal>> overdue(String companyId) async => [
    for (final e in (await _db.invoiceDao.overdueByCurrency(
      companyId: companyId,
    )).entries)
      AssistantOverdueTotal(
        currencyId: e.key,
        count: e.value.count,
        total: e.value.total,
      ),
  ];

  /// Whether the account has no invoices at all. None on this device says
  /// nothing of one that has just signed in and loaded no list yet, so there
  /// the server is asked ([serverCount], null when it doesn't say).
  Future<bool> hasNoInvoices(
    String companyId,
    Future<int?> Function() serverCount,
  ) async =>
      await _db.invoiceDao.watchCount(companyId: companyId).first == 0 &&
      await serverCount() == 0;

  /// How much of the invoices an answer worked out here covers: how many the
  /// device holds, and whether that is all of them. Only a Sync that walked
  /// each of [entityTypes] to its end proves that (`last_full_sync_at`, as
  /// the list totals read it); a list paged to its end does not.
  Future<AssistantCoverage> invoiceCoverage(
    String companyId, {
    Set<String> entityTypes = const {'invoice'},
  }) async => AssistantCoverage(
    checked: await _db.invoiceDao
        .watchBadgeCount(companyId: companyId, modeId: kBadgeModeTotal)
        .first,
    complete: await _db.syncStateDao
        .watchAllFullySynced(companyId: companyId, entityTypes: entityTypes)
        .first,
  );
}
