# Entity lists — columns, status tabs, state filter, counters

Companion to CLAUDE.md §§ List columns, List status tabs, List state filter and Sidebar counters. The main file carries the registry shapes and the rule for each behaviour; this doc carries the evidence. Section headings here mirror the CLAUDE.md ones, so a bare `§ List status tabs` citation resolves in either file.

## List columns

`lib/domain/columns/<entity>_columns.dart` is one registry per entity: an ordered `kAll<Entity>Columns`, the `kDefault<Entity>Columns` subset shown out-of-the-box, and a `<entity>ColumnsById` map. The user's selection lives in `user_settings.table_columns` (**not** `nav_state`) in the same byte format the legacy admin-portal uses, so **renaming a column id silently drops a user's saved layout** — don't. (The one safe case is a constant no registry ever referenced, i.e. one that cannot be in anybody's stored list: that is why `ProjectFieldIds.customValue1..4` could become `custom1..4`.)

Hiding a column is **never** destructive: `_resolveColumns` drops an id it can't render while `_columnIds` (and `user_settings`) keep it, and `EntityColumnPickerSheet` re-inserts it at its original index on Done.

**Client and Vendor ids must also join `k<Entity>ColumnIds`** in `lib/domain/columns/ids/` — their DAOs guard `_sortExpression` on that set and degrade to name-order in release when an id is missing. `column_ids_match_registry_test` is the guard.

A user-facing label needs a placeholder-free key: use `user` for created-by, never `created_by` ("Created by :name").

### Every field the edit screen can set earns a column

**Every field the entity's edit screen can set earns a column** (that rule is
what invoiceninja/app#106 was about), plus the shared metadata block:
created / archived / state / deleted / documents / created-by / assigned user.
Build those with the factories in `lib/domain/columns/column_factories.dart`
rather than hand-rolling a fifteenth copy — including `colTags`, whose
`sortable` defaults to false because tags are payload-only everywhere except
Task and Project, which denormalize a `tag_names` column and pass `true`.
`test/lint/column_factories_used_test.dart` fails the build on a registry
that hand-rolls a `created` / `archived` / `tags` column. That lint exists
because Clients, Products and Vendors hand-rolled `created` and so never
picked up `colCreatedAt`'s epoch-0 guard: a row carrying 0 painted
"1 Jan 1970" on those three lists and an em-dash on the other eleven, and
nothing compared the fourteen definitions.

### Sortable means a real Drift column and a `_sortExpression` case

**Real Drift column ⇒ `sortable: true` plus a `_sortExpression` case in the
DAO. Derived or payload-only ⇒ `sortable: false` plus an entry in
`sortable_columns_test`'s `displayOnly` map.** Every header is a sort control,
and most DAOs throw on an unmapped field — `sortable_columns_test` detects the
gap by catching that throw, so a DAO that falls back silently instead makes
its own dead headers invisible (that is how `task.duration` shipped).
**`ClientDao`, `VendorDao` and `UserDao` are the exceptions**: the first two
assert against `k<Entity>ColumnIds` and then fall through to a generic
`json_extract(payload, '$.<id>')` — which is what legitimately sorts their
address / notes / contact columns, but also means the probe can never fail
for them. Adding a sortable client or vendor column means checking the
`_sortExpression` arm by hand; the id-set test only proves the id is *known*.

### Custom-field slots go through `customFieldColumns`

**Custom-field slots go through `customFieldColumns` (`custom_field_columns.dart`),
never a hand-written `custom1` column.** `GenericListViewModel.availableColumns`
then decorates them per company: the header and picker show the *configured*
label ("Region"), values format by configured type (date → company date
format, switch → localized Yes/No), and an unconfigured slot is dropped from
both. Read the label through `column.resolveLabel(context)` — a bare
`context.tr(labelKey)` loses it. Note the slot **prefix is not the entity
name**: quotes / credits / purchase orders / recurring invoices all read
`invoice1..4`, and recurring expenses read `expense1..4`.

### An embedded list reads the saved columns and drops its parent's

**A list embedded in a record's tab reads the standalone list's saved columns,
never writes them, and drops the column naming its parent.** The old app showed
a Columns button on a client's Payments tab; here the tab had only the registry
defaults, so a column picked on the Payments list (Private Notes, Invoice
Number) vanished one click into a client (forum topic 23653).
`GenericListViewModel` now subscribes to `user_settings.table_columns` for an
embedded list too, while `setColumns` / `resetColumns` still return early: one
layout per entity, edited on the standalone list, and no second Columns button
in the tab's slim toolbar. `_resolveColumns` then leaves out every column whose
`labelKey` is one of `lockedFilterKeyIds` — a locked filter key and its column
share a translation key (`client`, `vendor`, `project`) — because that column
repeats the parent down every row. The drop is render-only (`columnIds` and the
stored layout keep the id) and never leaves no columns at all. Pinned by
`generic_list_view_model_embedded_columns_test.dart`.

### A record's tab shares its list's sort, and nothing else

**A list in a record's tab opens on the sort saved for that entity's list, and a
sort picked in the tab is written back as that list's sort — search and filters
never cross.** Beta feedback (2026-12-13): a sort by date picked on one client's
Invoices tab was gone on the next client, and on the same client reopened; the
tab went back to Number. The tab kept its sort in memory only, because the
embedded list reads and writes no part of the `nav_state` slot (one client's
search must not land on the Invoices list). React's record tabs start from the
table's saved sort; admin-portal's tab was the Invoices list itself, so its sort
was shared both ways. `_adoptListSort` reads only `sortField` / `sortAscending`
(both, and only for a column the VM accepts), and `setSort` on an embedded list
writes only those two keys (`_saveSortForList`); a standalone list on screen
picks the change up through its `nav_state` watch. Pinned by
`test/ui/core/list/embedded_list_sort_test.dart`.

### A record tab's scope is not the list's own filter

**A row opened from a record's tab hands the list it opens over that tab's
scope (`standaloneIntent`, `ListFilterIntent.handover`), and the list shows it
but never saves it; opening the list from the side menu puts back the user's
own filters.** A client's Invoices tab hands the Invoices list the client chip,
so the list beside the invoice is that client's invoices (beta feedback,
2026-11-20). The intent went through the dashboard drill-down path, which saves
what it applies as the working filter, so the Invoices list kept the last
client opened that way, after a restart and whenever the user came back to it
(beta feedback, 2026-12-13: "In the list of Invoices it remembers the last
client"). Now `_applyIntentState` keeps what the list showed before
(`_beforeHandover`, kept across a second client's tab) and the scope as handed
over (`_handoverSnapshot`): `_schedulePersist` saves nothing while the list
still matches the scope, and `_persist` writes the earlier state if a write
was already pending. A sidebar row, a drawer row or a `G`-leader jump calls
`announceBranchEntry` after the branch switch, which `ListEntrySignal` carries
to the list's VM (`endHandover`). The record pane that was open stays open; only
the list beside it changes. Any filter, sort or search the user changes while
the scope shows makes it theirs, and it is saved and kept like any other
filter; so does a saved view applied over it. A dashboard drill-down is
unchanged. Pinned by `test/ui/core/list/row_scope_handover_test.dart` and
`test/ui/features/shell/branch_company_gate_test.dart`.

### A document number sorts naturally, a blank one highest

**Number sorts by `documentNumberSortKey` (`entity_query_helpers.dart`): blank
last ascending, then the number from its first digit on (the shorter first, then
by its text), then the whole number, case-insensitively.**
As text, `10` sorted before `9` and `15/2026` before `2/2026`, so under the
default (Number, newest first) a new invoice whose counter had grown a digit
sat below the older ones, and a draft with no number yet (a company that
numbers on send, or a create still queued) sat last of all (beta feedback,
2026-12-13). admin-portal used `compareNatural` with a blank number as the
highest. The server orders by the number's digits alone
(`REGEXP_REPLACE(number,'[^0-9]+','')+0`), which SQLite cannot express, so
Number stays a local sort (`server_list_sort.dart`). Pinned by
`test/data/db/dao/document_number_sort_test.dart`.

**A prefix never counts.** Until 5.1.49 the length was the whole number's, so a
company with the recurring prefix `R` had every recurring invoice (`R00814`)
above every other one (`00826`), though both come from one counter (user
feedback, 2026-12-24). `LTRIM(number, <the number with its digits replaced
away>)` drops everything before the first digit: the second argument is a set of
characters, so any prefix goes, whatever its script or length, and no setting is
read. The whole number comes last, so `0814` and `R0814` keep a fixed order. A
number with no digit at all is the lowest, as on the server. What still differs
from the server is a second group of digits: it reads `15/2026` as 152026 and
`2026-07` as 202607, the device compares length, then text.

The five billing documents' Number-sort, parent-record and active-record
indexes are built on the same expression (`kNumberSortKey`, `app_database.dart`,
schema v25, and v28 for the ignored prefix), so page 1 still walks an index
instead of sorting every row. The key is one `printf('%d%010d%s%s', …)`,
every argument a literal: a bound `''` (drift's `.equals('')`) can match no
index. `migration_test` checks each list's plan. The payments list, ordered by date and
then by the order a day's payments were entered (`created_at = 0`, then
`created_at`), got the same treatment in v25 (`kPaymentSortKey`).


### Money columns end-aligned, emphasis per column

Every money column declares `align: ColumnAlign.end`, and its header follows the column's `align` (`_HeaderCell`, sort arrow on the start side), so a figure's last digit and its label end at one x down the table; `CellSlot` and the header both resolve `AlignmentDirectional`, so RTL mirrors them. The figures line up because `moneyTextStyle` is JetBrains Mono with tabular figures, falling back to Inter Tight for the currency signs the mono face lacks (`lib/app/design_tokens.dart`).

Emphasis belongs to the column, never to `cellMoney`: the Clients **Balance** cell (`clientBalanceCell`) draws a balance above zero at weight 600, keeps `cellMoney`'s dimmed dash for a zero, and leaves a negative (a credit) plain. A **Last Login** that never happened is the labelled-slot em dash, never "Never". `test/domain/columns/list_emphasis_cells_test.dart` pins all three.

### A client's settings columns show names, and only its own currency and language

**The Clients list's Country, Currency, Language, Group and Classification columns (invoiceninja/app#254) each show a name resolved on the device, never the id behind it, and a dash for an id nothing resolves.** Country, currency (the ISO code, as React and the other lists' Currency columns show it) and language come from the static catalog through `cellResolvedName`; the group from the `group_settings` table through `GroupNameLabel` (a link to the group for an admin or owner, as React links it); the classification through the same translation key the client form's picker shows. All five set `copiesCellName`, so the copy icon copies the name, not the id. Their ids are admin-portal's and React's (`country`, `currency`, `language`, `group`, `classification`), so a layout saved in either app shows them.

Currency and language are the client's **own** `settings` value: a client that inherits one from its group or the company shows a dash, as the client screen's details card leaves the row out. React's Currency column does the same; its Language column falls back to the company's language, which misreports a client whose group sets one, so it isn't followed. Both live in the payload and are display-only. Country, Group and Classification are real columns and sort: Country by `CAST(country_id AS INTEGER)` (the clients of one country together; a name order would need the catalog, one JSON blob a per-row subquery would re-parse), Group by the group's name through a subquery on `group_settings`, Classification by its stored key. Country and Classification go on the wire too (`server_list_sort.dart`), the server ordering the same stored values; Group stays local, the server ordering `group_settings_id` by id. Pinned by `client_settings_columns_test.dart` and the client sort tests in `app_database_test.dart`.

### A client's balance is red only when it is late

**A client's balance — the wide table's Balance cell and the phone row's amount — is drawn in the `overdue` ink only while that client has an active, past-due invoice; every other balance keeps the normal ink** (Hillel, 2026-11-17). Late is the Clients Overdue tab's own predicate, `ClientDao.watchOverdueClientIds` (the `_overdueInvoiceClientIds` subquery the tab counts with, so a red row and the tab can never disagree), watched once per list by `OverdueClientsHost` in `ClientListScreen` and read by `clientBalanceCell` / `ClientListTile` through the `OverdueClientsScope` inherited widget (`MoneyCellText.overdue`). It reads the invoices Drift holds, so like the tab it under-reports on a large account until the Overdue tab has hydrated its invoices or a Sync has run; a balance with nothing provably late is not red, because a balance is not late by itself. Only a balance above zero turns red; a credit stays plain. Pinned in `client_list_tile_test.dart` (both layouts) and `list_totals_query_test.dart` (the id set equals the tab's count).

### A money list's totals line

**Every money list draws one muted per-currency line — label, then each currency's figure, the company's first, ` · ` between — on a phone under the title, on a wide screen at the end of the status strip's row while it fits after the tabs; never over an embedded or a scoped list, and never as a zero** (Hillel, 2026-11-17; `ListTotalsLine`, `lib/domain/list_totals.dart`, `ListTotalsRepository`). It replaced the Clients / Invoices-only, phone-only outstanding line.

| List | Label key | Figure (active records only: never archived or deleted, nor a record of an archived or deleted client, nor a purchase order of an archived or deleted vendor) | Currency |
|---|---|---|---|
| Clients | `outstanding` | Σ balance — the dashboard's `totals_v2` outstanding row, drafts left out | per server bucket |
| Invoices | `outstanding` | Σ balance of sent + partial — the same `totals_v2` row | per server bucket |
| Quotes | `open` | Σ amount of sent (2) or approved (3) quotes, not converted (`invoice_id` empty) and not expired (`due_date` empty or ≥ today — approved quotes expire too) | client's (own → group → company) |
| Credits | `credit_balance` | Σ balance of sent (2) + partial (3) | client's |
| Payments | `unapplied` | Σ (amount − applied − the refunds of unapplied money) of completed (4) + partially refunded (5), only where > 0 — the row's own `unapplied` (`refundsOfAppliedAmounts`, below) | payment's `currency_id`, else client's |
| Recurring invoices | `active` | Σ amount of active (2) | client's |
| Purchase orders | `open` | Σ balance of sent (2) + accepted (3) | vendor's, else company's — never `purchase_orders.currency_id` (`VendorHtmlEngine` and React ignore it too) |
| Expenses | `uninvoiced` | Σ gross amount (`Expense.grossAmount`, as the list rows show it: exclusive taxes added) where `should_be_invoiced` and no `invoice_id` (the Pending tab); an expense with no client counts | expense's `currency_id` |
| Recurring expenses | `active` | Σ gross amount (`RecurringExpense.grossAmount`) of status 2 with cycles left (`remaining_cycles` ≠ 0: the Active + Pending tabs); one with no client counts | expense's `currency_id` |

**Two amounts that share a symbol say which currency they are in** (Android review, December 2026: `$10,074.00 · $229.17` was US and Canadian dollars). In the line every figure whose symbol another figure also uses is written with its code (`10,074.00 USD · 229.17 CAD`), and so is a lone foreign figure in the company's own symbol. In a row, narrow or wide, an amount carries its code when its currency isn't the company's but shares its symbol: `Formatter.money(codeWhenAmbiguous: true)`, passed by the money tiles and `cellMoney`. A currency with a symbol of its own keeps it, and a company that shows codes everywhere (`show_currency_code`) is unchanged.

Vendors, Products, Projects, Tasks, Transactions and Documents have no line: none of them has a money figure that reads unambiguously yet (a vendor's "balance" is not a server field; a task's or project's value depends on rates and on what is already invoiced; a transaction list mixes deposits and withdrawals).

- **An expense list's Amount and its totals line are the gross amount — exclusive taxes added — as React's lists (`useCalculateExpenseAmount`) and the server's `entity_totals` show it (invoiceninja/invoiceninja#13465).** The list column, the phone row and the local sum all read `grossAmount`; the local sum decodes each row's `payload` (the taxes live nowhere else) with its `amount` column laid over it (`ExpenseDao` / `RecurringExpenseDao._grossAmount`). The Amount column still sorts by the stored `amount`, as the server sorts React's list. Two known gaps against the server's figure, both only on the device: a tier is rounded to 2 places (`expenseTierTaxAmount`) where the server uses the currency's precision, so a 0- or 3-place currency can differ from the server by a fraction of a unit per tax (React also rounds a 0-place currency to 2 places, so there the device matches React); and a rate with no tax name still counts here, where React and the server skip it — the freeform name / rate pair a company without tax rates gets can save one, so skipping it is a UX change (require or default the name), not a parity fix.
- **A payment's unapplied money is `amount − applied − refunded` with the refunds of applied money added back — never `amount − applied`, and never less every refund.** A refund never lowers `applied`, and `refunded` holds both kinds: a refund of unapplied money goes straight onto it, while an invoice refund is recorded on the invoice paymentable and adds only its cash part to the payment (`RefundPayment` returns the payment's credits first, raising the credit paymentables' `refunded`), and deleting a reversal credit adds a credit paymentable with `amount = 0` whose `refunded` is cash (`CreditService::deleteCredit`). So the add-back is Σ invoice-paymentable `refunded` − Σ credit-paymentable `refunded` + Σ zero-amount credit-paymentable `refunded` (`refundsOfAppliedAmounts`), and the figure is `unappliedAmount` (`lib/data/models/domain/payment.dart`): `amount − applied` less `refunded − add-back`, **never above `amount − applied` and never below zero**. `Payment.unapplied` (the detail strip, Apply, an invoice's unapplied-payments section) and the local sum (`PaymentDao.listTotalsQuery`, through `ListTotalsQuery.figure` over the `paymentables` column) both call it, and the server's `getPaymentTotalsQuery` reads the same (invoiceninja/invoiceninja#13465, after turbo124's review found a $100 unapplied payment refunded $50 still totalling $100). The bounds exist because the API omits soft-deleted paymentables, which the server's query still sees. After an invoice with a refund is deleted, `MarkInvoiceDeleted` lowers `amount` and `applied` by the same amount but leaves the refund on the payment, so the unbounded figure went negative (200 paying two 100 invoices, 40 refunded of one, that one deleted: −40, drawn on the detail strip). And `deletePaymentables` also soft-deletes a credit paymentable whose amount equals the invoice's, taking its returned credit with it, so the unbounded figure went *above* `amount − applied` and Apply asked for more than `PaymentAppliedValidAmount` allows (a 422). Bounded, the device can only read low, which is the safe side for Apply. Pinned in `payment_unapplied_test.dart` and `list_totals_query_test.dart`. The Unapplied status tab and the virtual `-1` / `-2` statuses still compare `amount > applied`, the server's own badge rule (`Payment.php`), so a payment whose unapplied money was all refunded keeps that tab and badge while totalling nothing.
- **Where the figure comes from.** Clients and Invoices keep the dashboard's own cache row (`DashboardRepository.watchOutstanding(includeDrafts: false)`, refreshed on open when older than five minutes), already exact and equal to the sum of client balances; a user without `view_dashboard` is refused that endpoint (`ShowChartRequest`), so their line is not drawn. Every other list asks `POST /api/v1/charts/entity_totals` with `{"entity": "<quotes|credits|payments|recurring_invoices|purchase_orders|expenses|recurring_expenses>"}` → `{"data": {"<currency_id>": {"amount": "123.45", "count": 3}}}` (`EntityTotalsApi`; invoiceninja/invoiceninja#13465, built to the definitions in this table and **on no server yet** — on 2026-11-17 demo and hosted both answer `404 {"message":"Method not supported for this route"}`, so every user is on the local path below; scoped like the list endpoints — own and assigned records unless `view_<entity>` — which is also all a local sum can hold). The answer is cached in `dashboard_cache` under kind `entity_totals`, `filter_hash` = the entity — **no new table and no migration** — and is asked again on open when older than five minutes (`kListTotalsMaxAge`) and 1.5 s after a change leaves the outbox (the falling edge of `OutboxDao.watchActiveCount`, the dashboard's signal).
- **A server without the route answers from Drift.** A 404 / 400 / 405 (`isMissingRouteError`) is remembered per company for the session (`ListTotalsRepository._unsupported`, cleared in `onSessionReset`) and no list asks again; a 422 (a server that does not know that entity) is remembered for that list alone; a **403** (a user whose figure is hidden — client balances, say) is not "unsupported" but **no line**, neither the server's figure nor a local sum, until the next session; the line then sums the rows Drift holds with each DAO's `listTotalsQuery`, run by `BaseEntityDao.watchListTotals` on top of `badgeBaseFilter` (company, not deleted, not archived), with every client-backed list also dropping an archived or deleted client's records (`clientActiveFilter`, the server's `without_deleted_clients`; a record with no client is kept). A fetch that fails with nothing cached (offline) falls back the same way until one succeeds; one that fails over a cached answer keeps the answer. The quote expiry reads today's date once, like the Sent tab.
- **A local sum is drawn only once a Sync has walked that entity to the end; until then the line hides.** The proof is `sync_state.last_full_sync_at` for the company and entity — and for the clients (quotes, credits, payments, recurring invoices, expenses) or vendors (purchase orders) the sum reads its currency and active-client filter from (`ListTotalsRepository.partySyncEntitiesFor`, `SyncStateDao.watchAllFullySynced`): a pull-to-refresh of Quotes stamps quotes alone, and a quote whose client Drift does not hold yet was summed in the company currency — stamped only by `refreshAllTemplate` after a `full` sweep that reached the end (`SyncStateDao.markFullSync`). Before it, Drift holds only the pages browsed so far, and the sum of them is a confidently wrong "Unapplied" / "Uninvoiced" on a large account — unlike a sidebar counter, a total carries no "so far" (5.1.30 had no line on these lists at all). The Sync's own cursor `reset` clears the row, so the line hides while that entity is being re-swept and returns when the sweep ends. A list that paged to its end (`hasMore` false) is **not** accepted as proof: it is view-model state, narrowed by its search, status tab and lifecycle states, and offset paging over minutes can skip a row a create shifted. The 403 rule above still wins, and the server path is unaffected. Pinned in `list_totals_repository_test.dart`, including the live servers' exact 404 body read through `ApiClient`. Money is summed in `Decimal` (the SQL `REAL` comparison on payments only narrows the rows read); a record's currency is resolved in SQL by correlated subqueries (`listTotalsCurrencyExpression`) whose `watchedTables` re-sum the line when a client's currency lands after its documents.
- **Unknown is not zero.** Nothing cached with the first fetch still out, the formatter still resolving, or every currency summing to zero draws nothing. The `''` key of a local sum (a record whose party names no currency) is the company's currency and is folded into it (`orderedCurrencyTotals`), which also drops the server's `999` converted aggregate.
- **The wide placement never costs a row and never pushes a tab.** `EntityListStatusTabs.trailing` lays the tabs out at their own width and the line after them only when its whole intrinsic width fits with a 16 px gap (`TrailingIfRoom`, a render object, since the decision needs the tabs' laid-out width, which changes as their counts load); otherwise it is neither painted, hit nor read out, and the tabs keep exactly the place they had. `TrailingIfRoom` is always mounted, a null trailing included — swapping it in remounted the tabs' scroller while the old one still held its `ScrollController`. With the status strip switched off a wide list has no line. Pinned in `test/ui/core/list/list_totals_line_test.dart`; the definitions in `test/data/db/dao/list_totals_query_test.dart`; the server path in `test/data/repositories/list_totals_repository_test.dart`.

### A late invoice's due date is red, and says how late only in its tooltip

**The Due Date (and Partial Due Date) cell keeps `cellDate`, drawn in the `overdue` ink while `Invoice.isPastDueOn(today)`** — the Past Due pill's predicate, and in SQL the Overdue tab's (`invoiceOverdueFilter`), so a passed partial due date makes the row late even while the full date is ahead. How late ("12 days late", the dashboard's `lateText` keys) is a `Tooltip`, which screen readers read too; relative text in the cell would break the column's scan and its sort. Quotes are left alone: Valid Until has its own expiry predicate, not this one.

### The header's select-all is always drawn with a pointer

**Superseded on 2026-11-17 by § The header's select-all is hover-revealed, as in 5.1.30 below** (Hillel asked for 5.1.30's desktop table back). The heading stays because other docs cite it. What it said: with a pointer the column header's select-all checkbox is drawn at rest (empty) whenever the list has rows; each row's own checkbox stays hover-revealed in its leading slot.** A hover-only box at both ends left multi-select undiscoverable on desktop. Touch keeps the slot empty until multi-select — a 32 px box is under the touch target, and the toolbar's Select or a long-press is the way in there.

### The header's select-all is hover-revealed, as in 5.1.30

**The column header's leading slot is empty at rest; hovering it with a pointer reveals an empty select-all checkbox (with its "Select all visible" tooltip), and in multi-select it is always drawn and reflects whether every visible row is ticked.** This is 5.1.30's behaviour; the always-drawn circle read as a stray control beside the pencil and `⋮`. Each row's own checkbox stays hover-revealed in its avatar slot, and touch reaches multi-select through a long-press or the toolbar's Select. **A pointer gets a visible way in too: the wide toolbar's Select button** (`EntityListTopRow`, before Columns; labelled from a 1000 px row, icon-only from 760, left out below; disabled on an empty list), added after a user kept losing the hover-only checkbox behind a task's unassigned placeholder (docs/row-actions-and-values.md). It is also the keyboard's and a screen reader's way into selection on desktop. The header band is 5.1.30's too: a `surfaceAlt` fill with a rule under it, 12 px above and below the 32 px slot at Comfortable (2 at Compact). Pinned in `entity_list_column_headers_test.dart`.

### A standalone table has no card

**Superseded on 2026-11-17 by § A standalone list sits in a white panel below** (Hillel asked for the redesign's white panel back). The heading stays because other docs cite it. The row hover is still a translucent `ink` wash (`_rowHoverColor`), so it reads the same on the panel as it did on `bg`.

### A standalone list sits in a white panel

**Every standalone list, wide and narrow, draws its rows in the `_embeddedListCard` chrome: `surface` fill, `border`, `r3` corners and `shadow1`.** The wide table sits inside `entityListTableInset`: at Comfortable 5.1.30's card inset, 24 px on every side; at Compact 24 px each side, 4 above and 16 below — so the panel always stops short of the pane's bottom edge. The narrow list (a phone, or a narrow master-detail pane) is inset 16 px each side to line up with the search field, `InSpacing.md` above and below. **On a phone the narrow panel runs to the bottom of the screen** (`ContentPanel.runsToEdge`, December 2026): no margin, border or rounding there, and the rows pay the safe inset — `fabScrollClearance` read inside the panel, or the `null` padding of a list with no create button — so they pass behind the gesture bar. The strip of page left under the closed card was up to 40 px of a small screen that showed nothing. The Daily view does the same. **Anywhere else (a narrow desktop or tablet pane) the narrow panel owns the bottom safe inset:** its bottom margin adds `MediaQuery.paddingOf(context).bottom` — read inside the body (`_standalonePanel`'s `Builder`), never above the `Scaffold`: while the selection summary shows as the `bottomNavigationBar` the Scaffold has already taken the inset off the body, and the panel paid it again, a 34 px band above the bar (`entity_list_fab_clearance_test` "with the selection summary showing") — and the rows inside get `MediaQuery.removePadding(removeBottom: true)`, so the FAB clearance there is `kFabClearance + InSpacing.sm` with no inset added a second time (CLAUDE.md § Design system (v2): one surface, one safe-area owner). The horizontal edge fade takes `surface` in both cases. An empty list keeps its bare `EmptyState` on the page, with no panel. An embedded list is unchanged.

### A narrow touch row sits in a panel already inset 16

**So it pads 12 at the start and 12 at the end, 4 when it ends in a 44 px target, never a second 16** (`listRowPadding(context, narrow: !wide, endsInTarget: …)`, `entity_list_constants.dart`). The panel above (or a record's card, for an embedded list) is inset 16 from the screen, and every row then padded 16 more inside it. On a 360 px phone that doubled gutter, the panel's own 34 px and the empty leading slot (`docs/row-actions-and-values.md` § Initials avatars go through `InitialsAvatar`) left an invoice's number and client name about 122 px. A UX review (2026-12-01) found the width was going inside the panel, not to it, so the panel stays as designed, and the rows take back:

- **the start, 16 → 12**, so the text starts about where the search field's magnifier does;
- **the end, 16 → 4 when the row's last child is the `⋮`** (`endsInTarget: onAction != null && !selecting` on every tile). The target is still 44 px and its glyph is centred, so the dots sit about 26 px inside the panel's edge. Anywhere else the end is 12, so a figure is never left against the border: multi-select hides the `⋮` and leaves the amount last, and a client or vendor row with no actions ends in its call button, which keeps 12 too;
- **the empty select slot**, 44 px (§ Initials avatars, above).

Together that is about 182 px for the invoice row's identity, 60 more. Clients and vendors also let the name wrap to two lines, as a task's title does: between the avatar, two money lines and up to two 44 px controls, one line left a client's name about 64 px.

A pointer keeps 16 on both sides: its controls are 32 px, and a narrow pointer pane is a master-detail list, not a phone.

Two costs, both accepted, both shared with the task list since #183. **Entering multi-select shifts every row 44 px toward the end**, the row under the finger included, because the slot comes back as the checkbox on every row at once. The rows keep their height, so the list never reflows vertically. **An iPad or Android device driven by a trackpad loses hover-to-select on a narrow row**, because `Env.isTouchPrimary` reads the platform, not the input device. Long-press and the toolbar's Select still get in, and a wide pane keeps its slot. Wide rows are untouched, since `computeTableMinWidth` adds the 16 back. Pinned in `test/ui/core/list/narrow_touch_row_width_test.dart`.

### A list's title row

**Superseded for wide lists on 2026-11-17 by § A wide list's header is one toolbar row below** (Hillel preferred 5.1.30's desktop header). The heading stays because code and other docs cite it, and its outstanding-line rule is now § A money list's totals line, which draws on both layouts. What it said about wide lists: every standalone wide list leads with a title row — the entity's plural name at the app's one title size (`AppBarTheme.titleTextStyle`, 18 px semibold) on the start side, Columns / Views / New at the end — and the search field has the row below to itself** (`EntityListTitleRow`, built by `EntityListAppBar._buildWide`). No row count: the status strip counts. An embedded list has none (its record is the title), and a narrow list keeps its `AppBar`, which already titles the screen. The order at the end is Columns, Views, New, then any `extraAppBarActions` — last, so the Tasks view toggle sits where `buildTasksViewAppBar` puts it on the four custom views, at the same height, and a view switch never moves it; that header's title takes the same text style.

- **It costs one row, and only one.** The header's floor is `EntityListAppBar.minExtentFor(wide: true)` = 12 + 45 + 8 + 45 + 12 = **122 px** (it was the 69 px `InSizes.headerBand`), no padding added beyond the 8 px between the rows. The sidebar's company row no longer lines up with the header's bottom edge — nothing draws a rule there to line up.
- **Multi-select swaps only the search row** for the selection chrome, so the title stays put and the rows under the pointer still do not move.
- **The outstanding line is now every money list's totals line — superseded by § A money list's totals line.** On a narrow list it still sits between the `AppBar` and the search field (`showListTotals`, never over a list narrowed to one group, client, vendor or project); on a wide one it rides the status strip's row. Each amount goes through `Formatter.money(currencyId:)` and, in a right-to-left layout, a left-to-right isolate; the line is one `Text.rich` (`TotalsLineText`) that ellipsises as a whole, so a tight title row never overflows. Drafts are left out whatever the dashboard's own switch says: a draft is not owed. Pinned in `test/domain/outstanding_by_currency_test.dart` and `entity_list_app_bar_test.dart`.

### A wide list's header is one toolbar row

**A standalone wide list's header is 5.1.30's single row: the filled `+ New <Entity>` first, at the start edge, then the token search field filling the row, then Columns, Views and any `extraAppBarActions` (the Tasks view toggle) at the end** (`EntityListTopRow`, built by `EntityListAppBar._buildWide`). No title, no row count, no outstanding line in it: the sidebar's selected row names the list and the status strip counts (the totals line rides the strip's row — § A money list's totals line). The header's floor is `InSizes.headerBand` (69 px, `EntityListAppBar.minExtentFor(wide: true)`), so it lines up with the sidebar's company row across the seam again; it still grows when the search field wraps its chips. Multi-select swaps the whole row for the selection chrome (an `IndexedStack`, so the selection row is exactly as tall as the row it covers and the list does not move). Everything else the Nov 2026 redesign brought stays: the white panel, the status strip, the labelled FAB and outstanding line on a narrow list, and the embedded toolbar (`EmbeddedListTopRow`), which never shared this row. Pinned in `entity_list_app_bar_test.dart`.

### A narrow list's create button says what it makes

**A narrow list's floating create button is an extended FAB — "+ New Client" — through `EntityCreateFab`**, on every list that floats one: the entity lists and the Daily / Weekly / Calendar task views (the kanban board still has none). It is 56 px tall like the bare `+` it replaced, so `fabScrollClearance` is unchanged; `fab_clearance_wiring_test.dart` now looks for `EntityCreateFab(`. On touch it hides while the list scrolls down (`docs/pane-width-and-overflow.md` § A floating create button hides while its list scrolls down).

## A dragged column width is a device preference

**A dragged column width is a device preference, and spare width goes to the text columns.** Asked for twice in one week: a customer whose Description column was cut short with half the window empty, and an iPad user whose client names ("LA CARNICERIA MEAT MA…") the old app showed in full. Every column used to render the fixed `ColumnDefinition.width` it was declared with, so neither had any way out.

**One lookup, two readers.** `ListColumnLayout` (`lib/ui/core/list/list_column_widths.dart`) is an inherited widget `_wideTable` puts around the header strip and the rows. `_HeaderCell` and `CellSlot` both size through `ListColumnLayout.widthOf`, so the two cannot drift apart; outside a layout (a widget test, a preview) a column renders its declared width as before. `resolveColumnWidths` is the whole rule, and `computeTableMinWidth(widths:)` takes its answer so the sideways scroller engages at the right point.

**Where a width comes from, in order:**

1. A width the user dragged, clamped to `kListColumnMinWidth`..`kListColumnMaxWidth` (56..1200). Dragging a flex column makes it fixed.
2. The declared width; a flex column (none ships today) stays `Expanded`.
3. **The stretch.** With no flex column and width to spare, the spare goes to the *stretchable* columns — start-aligned, declared at least `kStretchableColumnMinWidth` (160), not dragged — in proportion to their widths, floored, with a pixel of slack so the rows never overflow. That is Client on the default invoice list, plus notes and custom fields when shown; dates, numbers, amounts and pills keep their width. A dragged column is never stretched, so dragging every text column hands the spare back as an empty strip — the user's choice.

**The handle.** Each header cell carries the gap after it (the rows still lay out cell + gap, the same total), and `_ColumnResizeHandle` covers that gap plus a few pixels into the cell — 6 with a pointer, 16 on a touch-first device, because the iPad user is who asked — and never into an end-aligned cell, whose label and sort arrow sit right there. It is translucent, so a tap on the part over a label still sorts (after the double-tap timeout); only a drag or a double-tap is the handle's. It drags from the press (`DragStartBehavior.down`, so the edge tracks the pointer with no slop lag), clamps its running total so an edge pinned at a limit turns back at once, reports whole pixels (as saved, so nothing shifts on release), flips direction in RTL, starts from the column's *rendered* width (stretched or not), and double-click / double-tap resets. The line it draws shows on hover and while dragging; on touch, where nothing hovers, a faint one stays drawn so the edge reads as something to pull.

**Live, then saved.** `_wideTable` holds the drag in the `_columnDrag` notifier, so only the table rebuilds while it moves — and `ListColumnLayout` is an `InheritedModel` keyed by column id, so a window resize that re-stretches Client rebuilds the Client cells, not every cell; letting go writes `ListColumnWidthsController.setWidth`, whose value changes before the write is awaited, so the saved width replaces the live one on the same frame.

**Why the device, not the account.** `DevicePrefKeys.listColumnWidths` (`{entityType: {columnId: width}}`, device scope, owned by `ListColumnWidthsController`, provided by `ListColumnWidthsScope` in `main.dart` next to `ListDensityScope`): the right width depends on the window, so a laptop and a wide monitor want different ones, and a drag never becomes a server write. Keyed by entity, so a client's embedded Invoices tab shows the Invoices list's widths, as it shows that list's columns — and, like the columns, it never writes them: an embedded list draws no handles. A column id is never renamed (§ List columns), so a stored width keeps finding its column.

Pinned by `test/ui/core/list/list_column_widths_test.dart` (the rule, the controller, the handle) and `wide_table_column_widths_test.dart` (stretch, live drag, save and reset through the real scaffold).

## List status tabs

A one-tap status strip above every entity list — `All / Draft / Unpaid / Overdue / Paid` on Invoices, and so on for the other 13 entities that declare status counters (invoiceninja/app#98: reaching a draft through the search field's filter menu cost three or four taps). It is a **view over the sidebar-counter catalog**, not a second one: `lib/domain/list_status_tabs.dart` adds only the tab *order* (lifecycle, deliberately not the badge lists' "most actionable first") and the optional server translation. Labels, tones and the inventory gate all resolve from the entity's own `badgeModes` at render time.

### Invoices end on Paid

The Invoices strip's last tab is **Paid** (`status_id = 4` in `InvoiceDao.badgeModePredicate`, and `status_id=4` on the wire — `InvoiceFilters::status_id` is a plain `whereIn`, so the mapping is exact, not widened). Lifecycle order puts it last. It is also a selectable rail counter (no tone), and — because `kBillingPipelineTabOrder` must reproduce each entity's strip — the dashboard's Invoices card shows it too.

### The count and the rows are one predicate

**The count and the rows are one predicate.** The badge reads `watchBadgeCount(modeId:)`; the list passes `badgeModeId:` down VM → repo → DAO, where `BaseEntityDao.badgeModeListFilter` applies the *same* `badgeModePredicate` inside `watchPage`'s WHERE (pre-`LIMIT`, so the Drift window stays aligned with the page count). `list_status_tab_filter_test` asserts `rows == count` for all 14 entities × every mode; that test is the feature.

### The whole state is `extraFilters['badge_mode']`

**The whole state is `extraFilters['badge_mode'] = {modeId}`** — one key, so `currentSnapshot()` carries it into `nav_state` and saved views for free, `clearAllFilters()` resets the strip without knowing it exists, and the strip's selection is always literally that value (no second source to drift). It is **app-private and never reaches the wire**: `_serverExtraFilters()` strips it and splices in the entity's real query params instead.

### Don't map a mode whose only superset is nearly the whole table

**Don't map a mode whose only superset is nearly the whole table.** Payment / credit `unapplied` were mapped once (`completed,partially_refunded` and every non-draft status): no useful narrowing, and `isNarrowedFetch` then costs the delta cursor too. Local-only plus the auto-chain is strictly better there. This is about supersets that buy nothing — an **exact** mapping pays the same cursor cost and it isn't a cost, because the fetch discards nothing after it lands, so a true offset page of precisely the tab's rows beats a delta slice.

### No strip on an embedded list

**No strip on an embedded list** (`widget.embedded`): the counts are company-wide, so "Draft 47" on one client's Invoices tab would be a flat lie.

**It gets count-free status segments in its toolbar instead, where they fit** (Nov 2026, from the client-record review). `EmbeddedStatusSegments` (`entity_list_status_tabs.dart`) draws the same tabs — `listStatusTabsFor`, `All` first — as the dashboard strip's wrapped chips in one bordered box, between the search field and New. They write the same `badge_mode` through `setBadgeMode`, so `exclusiveStatusFilters` holds (a segment drops the Status chip, the chip moves the segments to All), and the scaffold decides them with the same `decideStatusStrip` as the strip — `embedded: false`, because no counts is the whole of what the embedded rule was about — so the device setting and the stock-bucket heal apply unchanged.

- **Only where the toolbar has room.** `EmbeddedListTopRow` measures its own width and places them only when the search field keeps `kEmbeddedSearchMinWidth` (280) beside `EmbeddedStatusSegments.naturalWidth` and New. In the 440–560 px pane and on a phone they are left out, and the Status chip in the search field is the way to filter, as before. The width is measured over every tab the entity could offer (stock tabs included), so a company row landing a frame late never puts them in a row too narrow for them.
- **The segments carry their own leading gap**, so a decision to draw nothing (setting off, no tabs) costs the toolbar nothing.
- **On touch the box has no padding** and its border is a foreground decoration, so the 44 px chips fit the 45 px header-row slot.
- Pinned by `test/ui/core/list/embedded_status_segments_test.dart` and the client screen's "status segments in a tab's toolbar" group.


### An embedded list selects like a standalone one

**An embedded list's toolbar swaps for the selection row while selecting** (`EntityListSelectionRow`: Cancel, "N selected", Select all visible, the bulk actions). The standalone list shows it in its header; a record screen's Invoices, Quotes, Payments… tab has no header of its own, so its rows could be ticked — long-press, or the hover checkbox — with nothing to act on them (invoiceninja/app#186). The two share the widget and its pieces (`selectionCloseButton`, `selectionCountText`, `selectAllVisibleButton`), so they can't drift apart. It is an `IndexedStack` over the slim toolbar, as the standalone header is, so the search field keeps its state and the row its height. A narrow embedded toolbar also carries the standalone narrow list's Select button: on a phone there is no hover checkbox and a row's long-press is undiscoverable. Pinned by `test/ui/core/list/embedded_list_selection_test.dart`.
### The strip renders whenever a tab is active, even with the device setting off

**The strip renders whenever a tab is active, even with the device setting off** — a `badge_mode` restored from `nav_state` or applied by a saved view is a live filter, and hiding its only control would leave the list narrowed with nothing but "Clear filters" to escape. `_hydrate` drops a `badge_mode` naming a mode this build no longer offers, for the same reason `_migrateLegacyUpdatedBetween` exists.

### Status-tab counts are active-only

Counts are **active-only**, so the badges stand down (tabs keep filtering) when the list is showing archived / deleted rows, and they carry the same local-cache under-reporting caveat as the rail. A zero renders in the neutral palette whatever the bucket's tone — a red `0` would claim urgency about the one outcome that means there's nothing to do. Device-toggleable, default **on**: Settings → Device Settings → Appearance → Lists & dashboard → Status tabs (`DevicePrefKeys.statusTabs`, `StatusTabsController`).

### A tab's count follows the search and the filters

**While a search or a filter narrows the list, each tab counts what is left, with the list's own page query; without one it keeps the sidebar's indexed count** (invoiceninja/app#263: a Tasks list filtered to one client still read "All 788").

- **One query, not two.** `GenericListViewModel.watchTabCount(mode)` runs the list's own `watchPage()` with that tab's filters in place, inside `watchPageCount` (`lib/data/db/page_count.dart`). Every page query ends in `pageRows` (`lib/data/db/dao/_page_rows.dart`), which then hands back `COUNT(*)` over the statement it was given instead of its first window. Fourteen DAOs with up to thirty filters each have no second set of clauses to fall behind.
- **It has to be synchronous.** The request is open only while `watchPage()` is on the stack, so a page built in an `async*` would count nothing. `tab_counts_follow_filters_test` scans for one.
- **The number is what a tap would show.** The tab replaces the Status chip (`exclusiveStatusFilters`), so its count leaves the chip out; `All` keeps the chip, because picking it does.
- **Tags** are applied to the rows after decoding, so the count adds them in SQL (`_hasAnyTag`). Products' stock filter reads the company's threshold after decoding and has no SQL form: the badges stand down (`canCountTabs`).
- **Streams are rebuilt only when `tabCountKey` changes** (the search, the filters), never on a tab switch.
- It counts the rows on this device, like the rows below it, so it grows as pages arrive.

### A server mapping must return a superset of the local predicate

**A server mapping must return a SUPERSET of the local predicate.** Over-fetching is free (the local predicate discards the extras); under-fetching silently hides rows — the tab reads "Expired 12" over eight rows and the missing four never arrive. Where the obvious value is a subset, *widen* it (quotes send `client_status=expired,draft` because the app also counts a past-due draft as expired) rather than dropping to local-only. The unmapped modes each say why in `list_status_tabs.dart`, and `list_status_tabs_test` pins the exact set so mapping one later is a deliberate edit. The cleanest case is an **exact** mapping — clients send `balance=gt:0`, which is `ClientFilters::balance` clause-for-clause, so `widened` stays false and the chain stays off; note the operator lives in the *value* and the server parses it off the PREFIX, so a suffix `0:gt` silently runs `where('balance','=','gt')` (≈ "balance is zero"), the exact inverse of that tab.

### A widened mapping must be marked `widened: true`

**A widened mapping MUST be marked `widened: true`, and that flag is not bookkeeping.** `statusTabNarrowsLocally` — the gate on `localOnlyFilterActive`, i.e. on the auto-chain — is true for an unmapped tab **and** for a widened one, because in both the Drift predicate is still throwing rows away after the fetch lands. Gate the chain on "has no server mapping" instead and five tabs break the same way: a widened fetch fills page 1 with rows the local predicate discards (Quotes → Expired pulling 50 drafts to find 3 expired quotes), the emission is shorter than a page, there is no scroll extent for the load-more trigger, and the tab renders "Expired 3" over a false "No records found". Only an **exact** mapping — server clause and badge predicate select the same rows — leaves the chain off, **and only while nothing preempts it**: `_serverExtraFilters`' `putIfAbsent` lets a filter the user set by hand keep the tab's own server key, so the fetch is then whatever *they* asked for and the local predicate is discarding rows again however exact the spec is. `statusTabMappingPreempted` re-arms the chain for that case; it is reachable wherever a tab's server key doubles as a user-facing filter key (Clients `balance`, Invoices `status_id`).

### A tab reading another entity's table has to fetch that table too

**A tab whose predicate reads another entity's table has to fetch that table too, or it reads zero.** Clients → Overdue is `clients.id IN (SELECT client_id FROM invoices WHERE …)`, and login prefetches **page 1 only** per entity (`Services.prefetchSidebarEntities` — the 50 newest by the server's default `id DESC`), while a full `refreshAll` runs only from a **user-triggered** Sync. So on any account whose overdue invoices weren't among those 50 the tab read `Overdue 0` over a false "No records found" *and*, being local-only, armed the auto-chain to page through the whole client list for matches that could never appear (invoiceninja/app#119). `ClientListViewModel.fetchPage` now pages the invoice repo with `extraFilters: {'overdue': 'true'}` — the same filter Invoices → Overdue sends, and a superset of `invoiceOverdueFilter` — **before** fetching clients: gated on `page == 1` (every reset funnels there; `loadMore` and the auto-chain don't), bounded at 5 pages, latched to one attempt per data generation (the flag is set *before* the first await as a **concurrency** guard — two page-1 fetches can overlap — and released again on failure, since the auto-chain provably cannot reach the hydration: `loadMore` only ever fetches `loadedPages + 1`), re-armed by pull-to-refresh, and failing **silently** with the sidebar prefetch's log policy (`NetworkException` → `fine`, else `warning`) because the clients list the user actually asked for must still load. Three non-obvious parts: it is **awaited, not concurrent** — the base clears `isLoadingPage` in its `finally`, so a late arrival paints "No records found" for a beat and the auto-chain meanwhile spends its whole budget scanning clients against an empty invoice table; **nothing re-subscribes** afterwards, because drift puts a subquery's table in the outer query's `readsFrom` set, so the clients watch and the tab's count both re-emit on the invoice upsert (`sidebar_badge_count_test` already pins that reactivity); and the repo param is **nullable**, so deleting the `invoices: services.invoices` line in `client_list_screen.dart` reverts the tab to the bug in total silence — `status_tab_wiring_test` pins that one line. It fixes the *predicate*, not the local-cache ceiling: a client not yet in Drift still needs a scroll or a Sync, and the **sidebar badge** stays cache-bound since only the tab hydrates (a badge may never issue a network call). **Vendors' `unpaid_expenses` / `open_purchase_orders` have the identical shape against `expenses` / `purchase_orders` and are knowingly NOT fixed** — a second case is worth copying; a third should be promoted to a shared helper taking a `Future<bool> Function(int page)`, not to a `GenericListViewModel` virtual (the base already owns the "when": every fetch path funnels through `fetchPage`).

### The strip's edge fades are gated on scroll position

**The strip's edge fades are gated on the scroll position, like `EntityDetailTabs`'.** An unconditional trailing fade veils the **last tab's own count badge**: the scroller carries a `start:` `contentPadding` and no `end:` one, and the badge is the tab's final child behind only `InSpacing.md` (8 px on a phone), so once the strip reaches its end the number sits inside the 24 px gradient. Two ordinary routes get there — flicking the strip, and a `badge_mode` restored from `nav_state`, where `_revealSelection`'s one-shot `ensureVisible(alignment: 0.5)` clamps to `maxScrollExtent` and parks that tab flush against the edge. Three things follow the sibling strip — `EntityDetailTabs`, in `docs/comments-and-activity.md` § The record’s own history leads every detail strip — for the same reasons documented there: `hasContentDimensions` (not just `hasClients`, or reading extents pre-layout throws out of `ScrollPosition.minScrollExtent`); a **post-first-frame `setState`**, because `attach` adds the listener without notifying, so a strip nobody scrolls would never paint its trailing fade; and a `NotificationListener<ScrollMetricsNotification>`, because a width change that leaves `pixels` alone reaches no `ScrollController` listener. Unlike the sibling it uses `PositionedDirectional` + `AlignmentDirectional`, so the fades stay on the right physical edge in Arabic / Hebrew — which is why the two `_edgeFade` helpers are **not** shared. Note `_revealSelection` uses the *static* `Scrollable.ensureVisible`, which walks every enclosing scrollable; that is safe only because `_bodyWithBanner` mounts the strip as a plain `Column` sibling of the list. Move it inside a scroll view and it would drag the page vertically on launch.

## List state filter

The lifecycle dimension (`is:` / `state:` — active / archived / deleted) is a **`Set<EntityState>` that is never empty**, and deleted rows therefore appear only when somebody asks for them. `normalizeListStates` (`lib/domain/entity_state.dart`) makes that true by construction at **three** writers, not one: `setStates` — which is the choke point for every *user gesture*, since the filter key's `clear` / `addValue` / `removeValue` back the chip `×`, the checkbox picker and Backspace-on-an-empty-search-box alike — plus `_applyDecoded` (nav_state hydrate and saved-view apply) and `_applyIntentState` (dashboard deep links), which assign `_states` directly and so normalize themselves. Keep the three in step. A fourth site writes the *snapshot* rather than the set — see `docs/entity-lists.md` § A snapshot on disk needs healing at every site that reads one.

### Why the empty set was a one-way trap (app#126)

It was invoiceninja/app#126, and the shape is worth keeping in mind because **the empty set looked like the *absence* of a decision while being the widest possible one**. At both seams `{}` means "no restriction": all 54 `if (states.isNotEmpty)` guards across the 29 DAOs emit no predicate, and `stateQueryParams` omits the `status` param, which the server answers with `QueryFilters::status('')` returning the builder untouched on top of an `apply()` that ends in `withTrashed()`. Three ordinary gestures reached it, all of which read as *stop filtering*: the `×` on the `State: Active` chip, the `×` on the aggregate chip, and Backspace in an empty search box (which removes the last chip). And it was a **one-way trap** — `tokensFrom` drew no chip for `{}`, `hasActiveFilters` deliberately treats `{}` and `{active}` alike, so the clear-filters button hid itself too: deleted rows, no explanation, no way back, persisted to `nav_state.filters_json` and restored on next launch. Both legacy clients land on active-only when the user has expressed no preference (admin-portal seeds `[EntityState.active]`; React sends `status=active` on first paint), so the raw permissive server default had never been exposed to a user before. "Show me everything" is still expressible — tick all three, which is also the only shape that keeps the fetch a cursor-advancing baseline.

### Normalize on the list VM only, never at the DAO or repository seam

**Normalize on the list VM only — never at the DAO or repository seam.** There `{}` is a first-class value that has to keep saying what it says: `refreshAllTemplate` sweeps `EntityState.values` (the sweep that puts deleted rows in the local cache at all), `stateQueryParams` and `isNarrowedFetch` fold `{}` and all-states into one "widest fetch" baseline that `pagination_rules_test.dart` pins directly, `entityStateFilter` asserts on empty, and ~15 non-list callers pass their own literal set (`user_management_screen.dart`, `kanban_view_model.dart`, `line_item_picker_body.dart`, five settings-entity repositories…). The `states:` parameter is a general-purpose API, not a list-VM channel. Rejected for the same family of reasons: making `{}` mean *active + archived* would emit `status=active,archived`, flipping `isNarrowedFetch` true for that view and costing it the delta cursor, and it needs a raw-vs-query `states` split threaded through ~28 per-entity `watchPage()` overrides.

### A key at its default renders no chip

**A key at its default renders no chip, and that guard must live in `TokenSearchController`, not in `tokensFrom`.** With the dimension non-empty, a `State: Active` chip's `×` could only reset to the value it already holds — a dead affordance — so `activeChips` and `activeTokens` skip a key reporting `isAtDefault`. Both, not just the first: `activeTokens` backs the Backspace-removes-the-last-chip path, which must not "remove" a chip nobody can see (it would announce a phantom removal to screen readers and swallow the key event). It is **not** done inside `IsFilterKey.tokensFrom` because `FilterSuggestionMenu` resolves its applied set from `tokensFrom` directly — the check icon and the toggle-vs-add decision — so an early return there would render **Active un-ticked on an active-only list**. The guard is a one-chip change only while `isAtDefault ⇒ tokensFrom` is empty for every other key — each of them projects a values set its own `isAtDefault` reports empty, and the one differently-shaped key (`InvoiceOverdueFilterKey`, whose default is "the set doesn't contain `true`") already early-returns on `isAtDefault` inside its own `tokensFrom`. **Don't pin that by sampling.** `uncovered_filter_keys_test.dart` walks every `build*FilterKeys` in `lib/` and asserts it per key, so a key added to any entity list is covered the day it ships; a key that broke the alignment would otherwise silently stop drawing a chip the user had applied, and nothing else in the suite would see it. Note the implication is one-way — `CustomFieldFilterKey` is `isAtDefault == false` with an empty `tokensFrom` when the company un-configures the column, which this guard is immune to but which makes "at default" and "has no chip" different questions. **The chip was also blocking the search placeholder, on all three surfaces.** `hintText` is gated on `active.isEmpty` in the wide field (`token_search_field.dart:853`) and the mobile filter sheet (`filter_entry_sheet.dart:481`), and the narrow collapsed summary bar switches its whole branch on it (`token_search_field.dart:1034` — `Text(hint-or-search-term)` versus a scrolling row of read-only chips). `IsFilterKey` is registered on every entity list, so before this `active` was **never** empty on an unfiltered list and the placeholder was unreachable everywhere: the phone's search bar rendered a read-only `State Active` pill where its hint belongs. That is a second, larger user-visible consequence than the dead `×`, and `filter_entry_sheet_results_test.dart` pins it, because a revert of the guard would silently take the hint away again. It also grows the wide field's intrinsic width, since `_RenderDecoration` sizes on `max(input, hint)`.

### Two consequences that are the rule, not bugs

Two more consequences, both the rule rather than bugs: this **reverses** the old Sentry-style "`is:unresolved` shows as a chip" choice (Sentry's chip is removable and removing it genuinely widens; ours can't widen any more) — and it delivers what `FilterKey.isAtDefault`'s own doc had promised since it was written ("the search field uses this to suppress noise on a fresh load"), which nothing honoured until now. And the State picker's Active row goes **inert** on a default list: `_FilterCheckbox` is stateless and draws from `tokensFrom`, while `setStates` early-returns without notifying, so the tick never even flickers — the tap is silently ignored rather than refused. The dead `×` was traded for that, which at least sits behind a deliberate menu tap. Note `toggleState` has the same floor and no caller in `lib/`; don't bind a checkbox straight to it.

### A snapshot on disk needs healing at every site that reads one

**A snapshot already on disk needs healing at every site that reads one — three that compare, and one that writes.** `normalizeSnapshotStates` (`saved_views_repository.dart`, beside `kDisplayOnlySnapshotKeys`) mirrors `_applyDecoded`'s parse rather than just testing for `[]`: that loop keeps only names resolving to an `EntityState`, so `["foo"]`, a non-list, and a legacy blob with no `states` key at all hydrate to `{active}` exactly as `[]` does, and healing only the empty case leaves those disagreeing with the VM at one full page-1 refetch per read. The **fourth** site is `SavedViewsRepository.apply()`, which doesn't compare — it splices a stored snapshot straight back into `filters_json`, so without healing there, applying a pre-#126 view re-persists `"states": []`, and a stale view otherwise at its defaults then trips `_subscribeNavState`'s *second* dedupe guard, so the VM never re-applies, never re-persists, and the bad shape sits on disk indefinitely. Skip it and two things fail silently: a Saved View captured in the old empty state would apply correctly yet never match the live snapshot again, dropping the sidebar's active-view highlight and disabling `clearAppliedViewFilters` — exactly what `kDisplayOnlySnapshotKeys` exists to prevent — and `GenericListViewModel._subscribeNavState`, whose dedupe compares the on-disk slot against an already-normalized `_lastSeenSlot` / `currentSnapshot()`, would re-apply the slot and reload the list on the first unrelated `nav_state` touch (a route write is one). It returns **the argument itself** when there is nothing to heal, so `_matchSlot` copies before its `removeWhere` — without that it would strip `columnIds` out of the caller's live snapshot and out of `SavedView.snapshot`'s own map. `matchingView` gets the same treatment: two public matchers answering the same question must not disagree about whether a pre-#126 view is the one on screen.

## A status tab and the Status chip are one filter

**Picking a tab drops the Status chip, setting the chip moves the strip back to All, and a stored slot holding both keeps the tab.** They used to AND together. `Paid` beside `status:draft` is a list that can hold nothing, and on a tab narrowed locally (Quotes Expired, Payments Unapplied) the empty result armed the auto-chain, which fetched five more pages looking for rows before the empty state appeared. A tab that merely narrows a chip (Overdue beside `status:sent`) lost nothing worth the confusion: the tab already names a status bucket, and two status controls disagreeing on screen was the larger problem. The user chose this over keeping the AND with an explanation, and over drawing the tab as a chip (2026-10-23).

- **One rule, `exclusiveStatusFilters` (`lib/domain/list_status_tabs.dart`).** Whichever of the two the write changed wins. When both arrive at once — a restored `nav_state` slot, a saved view, a dashboard deep link — the tab wins, because it is the control on screen above the list.
- **Where it runs.** `GenericListViewModel.setExtraFilter` (every chip and `setBadgeMode` write goes through it), `_applyDecoded` and the deep-link intent. Any other chip (client, date, …) still combines with a tab.
- **`kStatusChipServerKeys` names each entity's chip slot** (`status_id`, `client_status`, `task_status`). `list_status_tabs_test` reads each `*_filter_keys.dart` and checks the slot against the Status key's own `serverKey`, so a renamed param cannot quietly bring the AND back.
- **A stored slot is healed at every read** (§ A snapshot on disk needs healing at every site that reads one). `normalizeSnapshot(entityType, slot)` in `saved_views_repository.dart` wraps `normalizeSnapshotStates` and is what `_subscribeNavState`, `_matchSlot`, `matchingView` and `apply` call. Without it a slot written before the rule would never dedupe against the VM's live snapshot, and every unrelated `nav_state` touch would reload the list.

Pinned by `test/ui/core/list/generic_list_view_model_status_tab_test.dart` › a status tab and the Status chip are one filter.

## Quote `rejected` is a tab but not a chip

**A `rejected` *tab* on Quotes is safe where the `rejected` *chip* was not, and the difference is whether the value reaches the wire.** `QuoteClientStatusFilterKey` deliberately omits `rejected` (`quote_filter_keys.dart`), and its comment records why: offering it "showed locally-cached rows that a refresh then wiped". That is `QuoteFilters::client_status` having no `rejected` branch — the value hits the global silent-no-op and the server returns the **unfiltered** set, so the chip narrowed the cache, the next fetch overwrote it, and the rows vanished. A status tab is the other shape: `statusTabServerFilters` returns null for an empty `serverFilters`, so **nothing is sent**, the fetch stays unnarrowed, and only `badgeModePredicate` narrows — exactly how `product/low_stock`, `project/overdue`, `vendor/unpaid_expenses` and `client/overdue` already ship. The cost is the ordinary local-only one: the count under-reports until the cache holds those rows, which for a terminal status nobody browses can be indefinitely. Two mitigations, neither of which is the chip's mistake: the dashboard panel's top-up sweeps unnarrowed pages with `ignoreCursor: true` for a local-only tab (a cursor'd page-1 fetch returns the delta, which a quote rejected three months ago is not in), and the panel's footer link lands on the Quotes list with the same `badge_mode`, which is local-only *there* too — so the two surfaces under-report identically and the user never gets two different answers to one question. `BACKEND.md` § F1 requests the server branch; when it ships, swap in `client_status` and drop the entry from `list_status_tabs_test`'s `localOnly` set. `quoteClientStatusFilter` already models `rejected` (`status_id = '5'`) and its `notTerminal` clause excludes '5', so `rejected` is provably disjoint from `expired` and `upcoming` — no new SQL, and no double-counting.

`cancelled` (`status_id = '6'`, shipped with the quote cancel action 2026-09-22) is the same *kind* of status and gets the opposite treatment — a tab **and** a chip — which is this rule working rather than an exception to it. The rule was never "quote statuses don't get chips"; it is "a chip must be a dimension the server can honour". `QuoteFilters::client_status` grew a `cancelled` branch, so the value narrows the fetch instead of hitting the no-op, the tab declares `client_status: {'cancelled'}` (exact, not `widened`), and it stays **out** of `list_status_tabs_test`'s `localOnly` set — that set is an allowlist of tabs that send nothing, so a server-backed tab listed there inverts the assertion. `rejected` is still local-only and `BACKEND.md` § F1 is still open for it alone. The `notTerminal` clause excludes '6' alongside '5', so `cancelled` is likewise disjoint from `expired` / `upcoming`.

## Sidebar counters

`lib/domain/sidebar_badge_modes.dart` is the single source of truth for what each sidebar row's count badge can count (`total` / `overdue` / `low_stock` / `assigned_to_me` / …, plus `none` to hide it). Every mode is answerable from columns already in Drift — **the badge never issues a network call**. The catalog now drives **two** surfaces — the rail's badge and the list's status tabs (below) — so adding or changing a mode is four coordinated edits:

1. the per-entity `SidebarBadgeMode` list here (+ its `badgeModes:` reference in `kWiredEntityModules`),
2. a case in that DAO's `badgeModePredicate` (`BaseEntityDao`; `BankTransactionDao` hand-rolls the same hook),
3. the mode's `labelKey`, plus an entry in `kSidebarBadgeModeSearchKeys` if it is a *specific* word worth surfacing in settings search (the generic status words — `draft` / `sent` / `approved` / `rejected` — are deliberately excluded, so most modes need no edit here),
4. a `ListStatusTabSpec` in `lib/domain/list_status_tabs.dart` — `list_status_tabs_test` fails the build if the two catalogs disagree, so a new mode can't quietly ship as a counter with no way to filter by it.


`sidebar_badge_count_test` fails the build if a declared mode has no predicate — the failure mode otherwise is silent, since a null predicate makes the badge count *every* row and still look like it works. Both pickers (the row's right-click menu and Settings → Device Settings → Appearance → Menu counters) read the same registry list through `availableBadgeModes(...)`, so they can't drift apart.

Note `BaseEntityDao.watchBadgeCount` counts **active** rows (`archived_at IS NULL`), unlike the older `watchCount`, which is archived-inclusive and still backs list empty-states.

### A row's default counter is actionable, not total

**Out of the box only three rows carry a badge: Invoices count overdue, Quotes expired, Payments unapplied; every other row is on `none`** (`defaultBadgeModeFor`, `lib/domain/sidebar_badge_modes.dart`; critique pass 2, Nov 2026). The old default — `total` on every row — put a number beside every entity, and a number that is the size of the archive teaches the eye to ignore the one that is work waiting, which is what #9 introduced modes to fix. The user's saved choice still wins, and Reset (Device Settings → Appearance → Menu counters) returns every row to these defaults.

`SidebarBadgeModeController` stores only choices that differ from the row's default, so: `total` is now stored like any other choice (it used to be the implicit absent value); a stored value equal to the default is dropped on load, so Reset is not offered for it; and a stored mode the company no longer offers (a stock counter with inventory tracking off) falls back to the row's default, then to `none`. Changing a default in `_kActionableDefaults` moves every user who never picked — a blob written before this change never held `total`, so every existing install moved to the new defaults with no migration. `sidebar_badge_mode_controller_test` › defaults pins the three ids against their entity's list; `sidebar_counters_section_test` pins what the card shows on a fresh install.

### Counts come from the local Drift cache, so they can under-report

Counts come from the **local Drift cache**, which after login holds page 1 per entity and fills in as the user browses (or runs Sync) — so on a large account a counter can under-report, exactly as the plain total always has. Making it exact needs a server-side count; `ApiClient.getList` currently discards the response `meta`.

### Date-sensitive counters go stale past midnight

Second known staleness: `Date.today()` is baked into the SQL when a badge stream is built, and a sidebar stream lives for the whole session — so **leaving the app open past midnight keeps the date-sensitive counters (invoice/client/project `overdue`, quote `expired`) on yesterday's date** until a restart or company switch. The list filter chip has always had this property; it's just more visible on a permanent surface. Fixing it needs a date-rollover trigger to re-key the streams — deliberately not built. A rolling date filter (`date,rel:m0s,rel:m0e` — `docs/list-search-field.md` § A rolling date is one token per bound) has the same property: its bounds are resolved when the list's watch is built.

## The count and the rows are one predicate

A sidebar counter and its status tab are one SQL predicate (`badgeModePredicate`), so the number
above a list and the rows in it cannot disagree; `list_status_tab_filter_test` asserts it.
**The one exception is Expenses' `review` mode**: its count is the review inbox's cards
(`ReviewInboxController`, docs/expense-review-inbox.md § The badge), which no single table's
predicate can express. It is intercepted in `countWatchers[EntityType.expense]` before
`ExpenseDao.watchBadgeCount`, has no status tab (the list VM's `_dropUnknownBadgeMode` drops a mode
with no tab), and `sidebar_badge_count_test` and `list_status_tabs_test` exempt it by name.

## Tab counts on a record screen are not sidebar counters

The badge beside a record's related tab ("Invoices 12") looks like a sidebar counter and is the opposite trade. A sidebar counter is answered from Drift and never issues a request, so it can under-report until the user browses or syncs. A tab count is a **server total** — one `per_page=1` request per tab, read for `meta.pagination.total` — because the tab's list pages in fifty at a time and the local table only knows how many rows it has fetched. Unknown (offline, an unsynced record, a failed request) draws no badge. `docs/detail-screen-layout.md` § Tab counts are server totals, and unknown is not zero.

## A count stream is distinct, so a cache in front of it must replay

**`watchBadgeCount` ends in `.distinct()`, and anything that caches one of these streams behind a broadcast controller has to replay its latest value to a new listener — `CachedStream` does.**

Drift re-runs a watched query on every write to a table it reads, with no debounce, and a sync writes a page at a time. So every count stream re-emitted its unchanged number once per page landed, and each emission rebuilt the sidebar row or status tab showing it. `distinct` at the DAO seam (`BaseEntityDao.watchBadgeCount`, and the hand-rolled twin on `BankTransactionDao`) stops that for every consumer at once: the sidebar, the list status tabs, the settings preview and the dashboard's Invoices & Quotes panel.

**Why it is safe for a consumer that holds the stream itself.** A Drift query stream is a `Stream.multi` that hands each new listener its latest value, and `distinct` keeps its "previous" per subscription. A `StreamBuilder` that re-listens — the status strip does, whenever `showCounts` flips — still gets a first value. `sidebar_badge_count_test` › the count stream pins both halves: quiet through a write that leaves the count alone, and a first value for every listener.

**Why the sidebar needed more.** The sidebar keeps its streams behind a broadcast controller, so that a rebuild does not re-subscribe every row and a replaced generation can cancel its Drift query. A bare broadcast controller hands a late listener nothing until the source next emits. That gap was always there — a `StreamBuilder` re-created when the rail collapses or a row moves in the menu started empty — and was hidden by how often the source re-emitted. With `distinct`, "the next emission" can be the next time the number changes, so the badge could stay blank indefinitely. `CachedStream` (`lib/ui/features/shell/widgets/cached_stream.dart`) therefore replays its latest value on listen and exposes it as `latest`, which the two badge builders pass as `initialData` so a re-created row paints its count on the first frame. `cached_stream_test`.

The same pass narrowed the stream that rebuilds every row of the menu. It watched the whole `companies` row for one bool, and that row is rewritten on every `/refresh`; it is now `trackInventory` alone, `distinct`.

## Several clients go on the wire as `client_ids`

**A client filter with two or more clients is sent as `client_ids`, never as a comma-joined `client_id`** (`clientScopeForWire`, applied in `ensurePageLoadedTemplate`). The server's base `QueryFilters::client_id` decodes ONE hashid; `client_id=a,b` decodes nothing, and every list answered it with an empty page — measured on the demo server (5.13.47) for all nine client-scoped lists, while `client_ids=a,b` returned the sum of the two. Local storage stays `client_id`, which `parseClientIdFilter` reads, so no saved filter needed migrating. A `tmp_` id beside real ones is left off the wire (it would not decode either); an all-`tmp_` scope is left for the template's own nothing-to-fetch check. Servers before 5.13.13 ignore `client_ids` and answer unfiltered — a superset the local predicate narrows, which is better than the empty page every version gave before. Pinned by `test/data/repositories/client_scope_wire_test.dart`.

## A comparison the server can't make is translated, not stripped

**On a list whose server filters a date only by window, a single-date comparator travels as the window that means the same** (`singleDatesAsServerWindows`): `date=gte:2026-05-14` becomes `date_range=date,2026-05-14,9999-12-31`, `lt` ends the day before, `eq` is a one-day window. Purchase orders, expenses, payments and bank transactions are the four — `PurchaseOrderFilters`, `ExpenseFilters`, `PaymentFilters` and `BankTransactionFilters` have no `date()` / `due_date()` method, so the comparator was skipped and every page came back unfiltered. A window is exact on a DATE column, so the fetch narrows exactly what the local predicate will and needs no auto-chain. Payments and bank transactions used to strip their `date` from the fetch and lean on `localOnlyFilterActive` instead: a filter for one day in 2019 chained page after page of recent payments to find it. The translation lives in each repository's `ensurePageLoaded`, so every caller — the list, an embedded tab, a Sync pass — sends the same wire. Pinned by `test/data/repositories/filter_key_parity_test.dart` and `test/ui/features/transactions/transaction_list_filters_test.dart`.

The server's timestamp windows have the opposite gap: `created_between` / `updated_between` read a bare end date as 00:00 and lost the last day, so `timestampWindowsForServer` stretches it to `23:59:59` (`BACKEND.md` § Two base `QueryFilters` gaps the client works around).

## A list that finds nothing offers the narrowing it can undo

**The no-match empty state offers All statuses, then Show archived (or, once archived is shown, Include deleted), then Clear filters — each shown only when it applies** (`NoMatchActions`, `lib/ui/core/list/no_match_actions.dart`, shared by `EntityListEmptyState` and the scaffold's own fallback). Clear filters alone threw the typed search away with everything else, so someone who searched `acme` on the Overdue tab, or for a client archived last year, had to type it again on a wider list.

- **All statuses** drops only the status tab (`setBadgeMode(null)`). It is hidden when the tab is the only narrowing, because Clear filters does exactly the same then.
- **Show archived** adds archived to the State filter through `setStates`, the seam the `is:` key's picker uses. It lands as a chip that can be removed: every list on `EntityListScreenScaffold` declares that key — except Documents, which has no lifecycle, so `GenericListViewModel.hasEntityStates` is false there and the button is not offered. It was, until the footer below was built: the Documents watch ignores `states` and its repo sends none, so the click did nothing.
- **Include deleted takes Show archived's place once archived is in the State filter** — the same `setStates`, adding `deleted`. The search widens one lifecycle step per click, archived first because that is where an old record usually is, deleted only when it is not there either. One slot, not a fourth button: a deleted record is the rare case, and the row already wraps on a phone. The label is the Transifex `include_deleted` ("Include Deleted"), translated in every bundle; no app-local key was added for it. On the Archived tab alone with a search, the slot reads Include deleted at once, since archived is already shown.
- **A `Wrap`, not a `Row`.** Three German labels do not fit at 360 px.

Pinned by `test/ui/core/list/entity_list_empty_state_test.dart`.

## The end of a narrowed list says what the State filter hid

**A searched or filtered list that reaches its last row with archived records excluded ends with "Archived records are hidden · Show archived"** (`ArchivedHiddenFooter`, `lib/ui/core/list/archived_hidden_footer.dart`, returned by the scaffold's `_footer()`). The beta report was "There is no Active / Archived / Deleted choices in the new version! I use this to see if certain invoices were archived." v1 had that dropdown beside the search box. In v2 it is the State key inside the search box, and its default renders no chip (§ A key at its default renders no chip), so nothing on screen said anything was hidden. The no-match empty state above already offered Show archived, but it needs zero rows: the reporter's client search matched four drafts, so the archived invoices it was looking for went unmentioned.

- **The gate is `ArchivedHiddenFooter.shows`**, kept pure so a test can pin each term. The list has a lifecycle (`hasEntityStates`) and rows. No page is loading and `canLoadMore` is false, so this is the true end; while more can load, the archived rows' absence says nothing yet. Archived is not already in `states`. And the user narrowed the list: `search` or `hasActiveFilters`, which counts a status tab, since Paid is where archived invoices go.
- **Only on a narrowed list.** An un-narrowed list that fits the screen would carry the line forever.
- **No embedded carve-out.** A detail tab's parent scope is applied inside its VM's `fetchPage` (`invoice_list_view_model.dart`'s `client_id`), not through the filter maps, so `hasActiveFilters` does not read true on every embedded list.
- **The wording is true with `{active, deleted}` too**, and the click keeps `deleted`: it is `setStates({...states, archived})`, the seam `NoMatchActions` uses, so it also lands as the State chip. That chip is how the user learns where the control lives now.
- **Start-aligned, never centred.** In the wide layout the `ListView` sits inside `_wideTable`'s horizontal scroller at the table's full width, so a centred line drifts off-screen once the columns outgrow the pane. The 16 px gutter is the rows'. It is a `Wrap`, because the sentence and the button do not fit one line at 320 px.
- **It needs the server to have answered.** Offline, a failed page fetch leaves `hasMore` true, so the line does not show — Show archived could only reach cached rows then anyway.
- **Rows still do not say they are archived** on most lists. Clients and Vendors carry an Archived / Deleted pill; every other list shows its own status (an archived invoice reads Paid), and the State column is opt-in through Columns. v1 and React replace the status with Archived / Deleted. That was left out of this change on purpose and is the obvious follow-up.

Pinned by `test/ui/core/list/archived_hidden_footer_test.dart`, which also mounts the real scaffold so dropping the `_footer()` branch fails.

## A purchase order's Sent status is exact only from 5.13.44

**A Status chip that includes Sent is sent to the server only when it answers `client_status=sent` exactly — hosted, or self-hosted from 5.13.44 (`ServerFeatures.purchaseOrderSentStatus`).** Before that the server's clause was an unnested `orWhere` that dropped a sent purchase order past its due date: a SUBSET of the rows, which no local predicate can put back. On an older or not-yet-known server the chip is applied locally only — `client_status` is stripped from the fetch and `localOnlyFilterActive` chains pages (`PurchaseOrderListViewModel`). Received has no server branch at all, so no chip offers it. The status tabs are consts and cannot be version-gated, so the Sent *tab* stays local everywhere. Pinned by `test/ui/features/purchase_orders/purchase_order_sent_status_test.dart`.

## A first load with nothing cached draws placeholder rows

A list opened for the first time on a device used to show an empty panel with a small spinner at its foot until the server's first page arrived. Now `GenericListViewModel.awaitingFirstPage` is true while the local cache has answered with no rows and no page 1 fetch has settled, and the scaffold draws `EntityListSkeleton` instead: rows at `entityListRowHeight` (so the list density applies, docs/list-density.md), twelve standalone and three embedded, inside the same panel or wide table chrome the rows will use.

- **Never over cached rows**: a single row from Drift ends it.
- **Never before the cache has answered**: until the first Drift emission the cache may hold rows, and placeholders would flash over them. `_onItems` notifies on an empty first answer for this reason, although it changes no row.
- **On a wide table, the table's slots**: the actions, the avatar, a bar per column at its resolved width and alignment (`ListColumnLayout`), the status pill, under the real column headers.
- **Static**: no shimmer, so nothing to stop under reduced motion and no frame scheduled while it waits.

Pinned by `test/ui/core/list/list_first_load_and_search_test.dart`.
