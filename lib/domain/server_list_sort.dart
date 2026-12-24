/// The `sort=<column>|<dir>` a list sends with each page whenever its sort is
/// not the newest-first order the server pages in anyway — a sort the user
/// picked, or an A to Z default (`GenericListViewModel.serverSort`).
///
/// A list renders from Drift under `LIMIT pageSize * loadedPages`, ordered by
/// the user's sort, but the server pages in its own order (`id DESC`,
/// `QueryFilters::ensureDefaultOrder`). Sorting the cached window is right
/// only once the whole set is cached: an expense list sorted oldest first
/// showed the oldest of the fifty newest expenses, and the 2023 ones never
/// appeared (beta feedback, 2026-12-04); a Clients list, A to Z by default,
/// was missing older clients near the top until a search fetched them
/// (self-hosted report, 2026-12-10). With the sort on the wire, page N is the
/// next fifty in the order the list draws, as React's tables page.
///
/// Only a plain table column is mapped: the server orders it the way the
/// device's `_sortExpression` does. A column the server orders differently
/// (a foreign key it sorts by id, a status the device computes) or holds
/// only in JSON is left out, and that sort stays local. Every entry was read
/// off that entity's `*Filters::sort` (server `app/Filters/`): a column the
/// server does not honour falls back to `id DESC` without a word, which
/// brings back exactly this bug, and no test here can see it.
library;

import 'package:flutter/foundation.dart';

import 'package:admin/domain/entity_type.dart';

/// The query keys the sort travels under: `sort[0]` (the column) and, where
/// the server can order by `id`, `sort[1]` (the tie-break). PHP reads them as
/// the array `QueryFilters::apply` loops over. Any non-empty extra filter
/// makes a fetch narrowed (`BaseEntityRepository.isNarrowedFetch`), which is
/// what a sorted page must be: it neither reads nor advances the delta
/// cursor, whose `data.last` assumes the server's own order.
const String kServerSortFilterKey = 'sort[0]';
const String kServerSortTieBreakKey = 'sort[1]';

const Map<String, String> _common = {
  'created_at': 'created_at',
  'updated_at': 'updated_at',
  // The server's soft-delete column; `archived_at` is the transformer's name.
  'archived_at': 'deleted_at',
};

const Map<String, String> _customValues = {
  'custom_value1': 'custom_value1',
  'custom_value2': 'custom_value2',
  'custom_value3': 'custom_value3',
  'custom_value4': 'custom_value4',
};

const Map<String, String> _billingDoc = {
  ..._common,
  ..._customValues,
  'amount': 'amount',
  'po_number': 'po_number',
};

const Map<String, String> _datedBillingDoc = {
  ..._billingDoc,
  'date': 'date',
  'due_date': 'due_date',
};

// `number` is never mapped: every server filter orders it by its digits alone
// (`REGEXP_REPLACE(number,'[^0-9]+','')+0`; recurring expenses `ABS(number)`),
// the device by its length and then its text from the first digit on
// (`documentNumberSortKey`), so "15/2026" and "2026-07" page in an order the
// list does not draw.
const Map<EntityType, Map<String, String>> _byEntity = {
  EntityType.invoice: {
    ..._datedBillingDoc,
    'balance': 'balance',
    'paid_to_date': 'paid_to_date',
    'partial': 'partial',
    'partial_due_date': 'partial_due_date',
    'last_sent_date': 'last_sent_date',
  },
  EntityType.quote: {..._datedBillingDoc, 'last_sent_date': 'last_sent_date'},
  EntityType.credit: {
    ..._datedBillingDoc,
    'balance': 'balance',
    'paid_to_date': 'paid_to_date',
  },
  EntityType.purchaseOrder: {..._datedBillingDoc, 'balance': 'balance'},
  EntityType.recurringInvoice: {
    ..._billingDoc,
    'balance': 'balance',
    'next_send_date': 'next_send_date',
    'remaining_cycles': 'remaining_cycles',
  },
  EntityType.payment: {
    ..._common,
    ..._customValues,
    'date': 'date',
    'amount': 'amount',
    'applied': 'applied',
    'refunded': 'refunded',
    'transaction_reference': 'transaction_reference',
  },
  // `ExpenseFilters::sort` honours a fixed list (amount, date, public notes,
  // id number, custom values) and orders everything else its own way: payment
  // date and payment type with blanks last in both directions, a payment type
  // by name. The device orders those differently, so they stay local.
  EntityType.expense: {
    ..._customValues,
    'date': 'date',
    'amount': 'amount',
    // Net sorts by the stored amount on the device too.
    'net_amount': 'amount',
  },
  // `RecurringExpenseFilters::sort`: the same list without amount.
  EntityType.recurringExpense: {..._customValues, 'date': 'date'},
  // A name sorts case-insensitively on both ends (MySQL's `_ci` collation;
  // `LOWER` in the DAOs). `ClientFilters::sort` orders a blank client name by
  // its first contact's first name, else email; `ClientDao` by the display
  // name, which begins with that first name.
  EntityType.client: {
    ..._common,
    'name': 'name',
    'balance': 'balance',
    'paid_to_date': 'paid_to_date',
    'credit_balance': 'credit_balance',
    // Both orders are the stored value's: the integer `country_id` (the device
    // casts its text copy), and the classification key.
    'country': 'country_id',
    'classification': 'classification',
  },
  EntityType.vendor: {..._common, 'name': 'name'},
  EntityType.product: {
    ..._common,
    'product_key': 'product_key',
    'price': 'price',
    'cost': 'cost',
    'quantity': 'quantity',
    'in_stock_quantity': 'in_stock_quantity',
    'max_quantity': 'max_quantity',
  },
  // `date` is the server's `calculated_start_date`, the first entry's day:
  // the device's order but for the time of day.
  EntityType.task: {
    ..._common,
    'rate': 'rate',
    'date': 'date',
    'due_date': 'due_date',
  },
  EntityType.project: {
    ..._common,
    'name': 'name',
    'due_date': 'due_date',
    'task_rate': 'task_rate',
    'budgeted_hours': 'budgeted_hours',
  },
  EntityType.transaction: {..._common, 'date': 'date', 'amount': 'amount'},
};

/// The entities whose server filter can't order by `id`, so a sorted page has
/// no tie-break: rows that tie across a page boundary can be skipped until a
/// Sync pass brings them in (React's tables page the same way).
const Set<EntityType> _noTieBreak = {
  EntityType.expense,
  EntityType.recurringExpense,
};

/// The query parameters that fetch [type]'s list in the order the device
/// draws it sorted by [columnId] — the column, then `id` as a tie-break where
/// the server takes one — or empty when the server can't page in that order
/// (see the library doc).
Map<String, String> serverSortParams(
  EntityType type,
  String columnId, {
  required bool ascending,
}) {
  final column = _byEntity[type]?[columnId];
  if (column == null) return const {};
  final dir = ascending ? 'asc' : 'desc';
  return {
    kServerSortFilterKey: '$column|$dir',
    if (!_noTieBreak.contains(type)) kServerSortTieBreakKey: 'id|$dir',
  };
}

/// The entities whose lists can page in a user's sort, for the coverage test.
@visibleForTesting
Iterable<EntityType> get serverSortedEntities => _byEntity.keys;

/// The column ids [type]'s list sends a server sort for, for the coverage
/// test.
@visibleForTesting
Iterable<String> serverSortableColumnIds(EntityType type) =>
    _byEntity[type]?.keys ?? const [];
