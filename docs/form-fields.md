# Form field input types

Companion to CLAUDE.md § Forms — Input types and § Forms — Date and time fields. Every text input declares the keyboard, capitalization and autofill its data needs, and none of it is visible under `flutter test` — a soft keyboard never renders. The main file carries one line per rule; this doc carries the evidence, including the engine-level reasons a wrong flag silently produces the wrong keyboard — plus Enter-to-save wiring for raw fields and dialogs, and the date / time shortcut list. Pinned by `test/lint/field_input_types_test.dart`.

## `signed:` is checked before `decimal:`, so `decimal` alone means no minus

**`signed:` is checked before `decimal:`, so `decimal: true` alone means no
minus key.** The iOS engine's `ToUIKeyboardType` (`FlutterTextInputPlugin.mm`)
tests `signed` first: `signed: true` → `UIKeyboardTypeNumbersAndPunctuation`
(has `-`), `decimal: true` alone → `UIKeyboardTypeDecimalPad` (big keys, no
minus), neither → `UIKeyboardTypeNumberPad` (digits only); Android mirrors this
with `TYPE_NUMBER_FLAG_SIGNED`. Every money field in the app shipped unsigned,
which made a negative line item — the standard way to put a discount or credit
row on an invoice — impossible to type on a phone or tablet. Sign a field iff a
negative is a value the product actually produces: line-item cost / quantity /
discount (`_NumericCell` covers all three on desktop), custom surcharges,
expense amount / foreign amount / tax amount, the gateway fee amount and
percent (a negative fee is a discount for using that method), and the
payment-schedule amount. Leave payment / refund / allocation amounts,
`partial`, doc-level discount, tax rates, exchange rates, budgets, stock
counts, `min_amount` / `max_amount` and the gateway **fee cap** unsigned — a
minus is meaningless there, and they keep iOS's larger 10-key decimal pad.
And **never sign a field whose own `inputFormatters` strips `-`**: the
recurring price-increase dialog filters to `[0-9.,]` and requires `n > 0`, so
signing it bought a minus key the formatter swallowed while costing every
user the decimal pad. `field_input_types_test.dart` now fails on that shape.
Product `price` / `cost` stay unsigned too: those are catalogue values, and the
negative case is entered on the line item. `parseDecimal` already preserves `-`
(its strip regex is `[^0-9\.\-]`), so nothing downstream changes.

## Autofill hints go only on the user's own identity or company

**Autofill hints go only on the signed-in user's own identity or their own
company.** Settings → User Details and Settings → Company Details carry them;
a client / vendor / contact record must **never** — the platform would offer to
fill the *admin's* own name, phone and address into somebody else's record, and
offer to save a client's portal password as the admin's. Note Flutter gates on
**null vs non-null**, so an empty list does *not* opt out (`auth_fields.dart`
documents this); pass `null`. A "save password" prompt also needs an
`AutofillGroup` around the correlated fields — login, signup and the
change-password screen each have one — and a *new* credential wants
`AutofillHints.newPassword`, not `.password`, or the OS offers the existing
saved one instead of generating a fresh one.

## `TextInputType.multiline` is derived — never add it

**`TextInputType.multiline` is derived — never add it.** `TextField`'s
constructor is `keyboardType ?? (maxLines == 1 ? text : multiline)`, and
`EntityEditField` / `OverridableTextField` derive `textInputAction: newline`
the same way, so ~35 notes / terms / footer / description fields are correct
with no `keyboardType` at all. The corollary is the live bug this rule exists
for: **setting any `textInputAction` other than `newline` on a multi-line
field breaks it** — `.next` made Return move focus instead of inserting a
newline, so the account cancellation feedback box was silently single-line on
touch. Writing `newline` out explicitly is fine and four sites do
(`log_call_sheet.dart`, `add_comment_dialog.dart`, `task_edit_layout.dart`,
`contact_us_dialog.dart`); the lint allows exactly that one value.

The other direction is worse, because it destroys data rather than merely
blocking input: **a field that can be *seeded* with multi-line text must
itself be multi-line.** `EditableText` prepends
`FilteringTextInputFormatter.singleLineFormatter` to every `maxLines: 1`
field, and a `FilteringTextInputFormatter` filters the *whole* new value, not
just the inserted characters — so the first keystroke strips every newline the
value already held. The wide line-item table's Description cell shipped like
that: there was no way to type a break, and a multi-line product description
picked onto the line, or a line written on the phone, in admin-portal or in
React, lost all its breaks the moment the user touched the cell. It is now
`maxLines: 6` (`_kDescriptionMaxLines` in `line_item_table_desktop.dart`),
pinned by `test/ui/features/billing_shared/line_item_table_description_test.dart`.

## A credential is obscured; whether it gets autofill depends on whose it is

**A credential is obscured and keyboard-hardened; whether it also gets
autofill depends on whose credential it is.** All of them take `obscureText`
(which `EntityEditField` renders with a reveal toggle) plus
`TextInputType.visiblePassword`. **The user's own** password does get autofill
— login, signup and Settings → User Details → Password each wrap theirs in an
`AutofillGroup`. **Another party's credential or a stored service secret never
does**: the client and vendor **portal password** belongs to the contact, and
the SMTP / Postmark / Mailgun / Brevo / SES / e-invoice-passphrase / gateway
config secrets belong to a service, so `autofillHints` stays null on all of
them. Note the shared widgets derive `autocorrect` from the **declaration**
(`obscureText` / `obscureToggle`), not from the live reveal state — revealing
a secret does not make it stop being one, and keying it the other way handed
the IME a revealed API key the moment the user edited it.

## `autocorrect: false` on identifier-shaped values

**`autocorrect: false` on identifier-shaped values** — invoice / quote / credit
/ PO numbers, VAT and registration numbers, transaction references, hostnames,
license keys, subdomains, and search boxes (iOS turning "Acme" into "Acne"
mid-search is the failure). It travels with `enableSuggestions`, so the shared
widgets expose one knob and set both. On iOS an `emailAddress` / `url`
keyboard already suppresses autocorrection under `UITextAutocorrectionTypeDefault`,
so the flag is belt-and-braces there — but it is **written out anyway** on
those fields, because that guarantee is iOS-only and reads as a decision
rather than an omission. It is load-bearing wherever the keyboard stays
`text`.

## The three shared widgets take these as plain parameters

**The three shared widgets take these as plain parameters**, all defaulting to
Flutter's own defaults: `EntityEditField` (`keyboardType`,
`textCapitalization`, `autofillHints`, `autocorrect`, `obscureText`), and
`OverridableTextField` / `SettingsTextField` (the same minus `obscureText`,
which the first has as `obscureToggle`). `AuthField` / `AuthPasswordField`
supplied the `autocorrect`-follows-`obscureText` idiom but is **not** a fourth
member: of the input-type hooks it exposes `keyboardType`, `obscureText` and
`autofillHints` only, and hard-codes `autocorrect: !obscureText` — fine for the
auth screens, whose only non-obscured fields are an email, a URL and a TOTP
code (keyboards that suppress autocorrect anyway), but it cannot take a
`textCapitalization`. (Its other parameters — `readOnly`, `autofocus`,
`focusNode`, `textInputAction`, `onEditingComplete`, `labelTrailing` — serve
the two-step login's focus and layout, not input types.) A local one-off wrapper
(`_OnboardingField`, `_SmtpTextField`, `_LabeledField`, `client_locations_tab`'s
`_field`) needs the same hooks rather than hard-coding.

## The date placeholder is a worked example, never a format pattern

**The placeholder is a worked example, never a format pattern.** `InDateField` renders `kDateFormatSampleIso` (`2000-01-31`) through `Formatter.dateExample` → `Formatter.date`, so the hint is produced by the same code as a committed value and the two can never disagree; `InTimeField` uses `timeFormatSample` → `formatTimeOfDay` for the same reason. Showing the raw intl pattern was invoiceninja/app#127: the server's **default** format (`date_formats` id 1) is `dd/MMM/yyyy`, and `MMM` is an abbreviated month *name*, so an empty Due Date field read as a typo — "one too many M" — and the reporter's own fix (lowercase it to `dd/mm/yyyy`) would have told them to type digits where the app renders `Sep`. Three things are load-bearing. The sample date is **fixed and its day is 31**: today's date cannot disambiguate the day/month slot order (on 2026-09-08 both `MM/dd/yyyy` and `dd/MM/yyyy` render two 2-digit slots, which is the one question a format hint exists to answer), and a fixed constant also keeps the fixture clear of the UTC/CI rule above; January keeps the month name short and 2000-01-31 is a Monday, so id 7 (`EEE MMM d, yyyy`) renders a real weekday. Routing through `Formatter.date` rather than reading `dateFormats[id]?.format` **also fixes a silent third branch** — before statics load that map is empty, the lookup was null, and the field had no placeholder at all; `date` falls back to `'yyyy-MM-dd'`. And the guard is a **round-trip** assertion (`in_date_field_test.dart` sweeps all 14 server `format_dart` values and requires `parseDateInput(hint, activePattern:)` to return the sample back), not an equality check against a hardcoded string — that is what catches a "humanized" pattern (`dd/mm/yyyy`) as well as a raw one; pin the locale, since id 12 (`d. MMM. yyyy`) renders `31. janv.. 2000` in French and `Formatter.date`'s `'..'` fixup makes it unre-parsable by its own pattern. The same sample backs Settings → Localization's date-format dropdown (`_dateFormatPreview` → `dateFormatSample`), so the picker and the field agree; that helper is the one place a raw `DateFormat` is legitimately built, because it previews formats that are *not* the active one. Every `InDateField` / `InTimeField` call site must pass `formatter:` — seven had not, and rendered ISO dates on screens whose every other date honored `date_format_id`.

**The example is worded as one — "e.g. 31/Jan/2000" — through `exampleHint` (`lib/ui/core/widgets/example_hint.dart`, key `example_value_hint`).** A bare example in hint grey reads as data: two design reviews of real screens took a blank due date's `31/Jan/2000` for a date already set (and overdue), and a blank Estimated Duration's `1h 30m` for a real estimate. `InDateField`, `InTimeField` and the three task duration fields (`kDurationExample`: estimated duration, the time-entry sheet, create-task-from-a-line) all go through the one helper, so a new worked-example placeholder takes it too rather than a bare literal. An explicit `hintText:` (a running entry's "Running") still wins. The round-trip test strips the `e.g. ` before parsing.

## Labels sit above the field

**A labelled field is wrapped in `LabeledField` (`lib/ui/core/widgets/field_label.dart`) and keeps its `labelText`. At the Comfortable density the label is drawn on its own line above the box; under Compact it is Material's floating label inside the box, as it always was.** The shared fields (`EntityEditField`, `SearchableDropdownField`, `InDateField`, `InTimeField`, the `Overridable*` family, `SettingsTextField`) wrap themselves; a raw `TextField` / `TextFormField` / `DropdownButtonFormField` / `InputDecorator` that sets `labelText` is wrapped at its call site.

Why above: the floating label is the field's placeholder until the field has a value. A half-filled form then mixes small labels on some borders with grey names inside other boxes, the grey name reads as a value, and a real hint ("Auto generated") can show only while the field has focus. It also drew at two sizes, because a plain `TextField` scales the label from 16 px and the shared fields from 14. Above the box every label is the same size and is always there. Why Compact keeps it inside: the line above costs about 20 px a row, and Compact is the setting for fitting more on screen.

How the inside label is hidden, and why the call site is not edited. `LabeledField` puts a local `InputDecorationTheme` over its child with `floatingLabelBehavior: always` and a label style of font size 0:

- **`always`, not `never`.** `InputDecorator` shows the hint only when `isEmpty && !_hasInlineLabel`, and with `never` the unseen label never withdraws, so an empty field lost its hint. With `always` the label counts as withdrawn.
- **Font size 0, not a transparent colour alone.** `OutlineInputBorder` cuts its notch from the label's width (`borderGap.extent = label.size.width * 0.75`) and paints none when that is 0. Any width at all gets the 8 px of `gapPadding` as well — and a font size of 0 does not get every label to 0, so the border has to ignore it too (§ A label above the box cuts no notch in its border).
- **The `labelText` stays** because a text field takes its screen-reader name from the decoration (measured: the semantics node's label is the `labelText`, empty or filled), because Compact then needs no second code path, and because tests that find a field by its label still do. The line above is a `RichText` under `ExcludeSemantics`, so it is neither read twice nor matched twice by `find.text`.
- **A child that is not a text field** (a dropdown, a read-only `InputDecorator`) is given `Semantics(label:)`, since its inside label is the only name it had.

Two things defeat the hiding, and neither fails a test: an explicit `labelStyle` / `floatingLabelStyle` on the decoration (it wins over the theme, so the name shows twice — the theme's styles are the app's, so delete the copy), and a `label:` widget in place of `labelText`.

`InSizes.fieldPadV` (12) is every field's vertical content padding, down from 14, since the label no longer needs room inside the box. A new labelled field: wrap it, keep `labelText`, use the token.

**One text size, so one height.** A plain `TextField` draws its value in `bodyLarge` (16 px) and a `DropdownButtonFormField` in `titleMedium`, while the shared fields pass `bodyMedium` (14). Side by side that was two sizes of text and two heights of box, which is what put the labels of the three invoice cards on different lines and made Invoice Number taller than Invoice Date. `LabeledField` puts a derived theme over its child that sets both styles to `bodyMedium`'s metrics (one copy per app theme, cached in an `Expando`), at either density. The height that results is not a constant: it is twice the padding plus a line of text, less what the platform's visual density takes (about 36 px on desktop). So a control that sits beside a field is stretched to it, never given a number: the Discount field and its Percent / Amount toggle share one `LabeledField` over an `IntrinsicHeight` row.

Pinned by `test/ui/core/widgets/labeled_field_test.dart`.

## A label above the box cuts no notch in its border

**Every outlined field is drawn by `InFieldOutlineBorder` (`lib/app/design_tokens.dart`), never a bare `OutlineInputBorder`: it cuts its label notch only for a gap of at least `kMinFieldLabelGap` (1 px), so a Comfortable field's top edge is whole and a Compact floating label keeps its notch.** `inFieldBorder` returns it, so the theme and the four shared decorations have it; every call site that set its own `OutlineInputBorder(...)` was switched to it, and `test/lint/field_outline_border_test.dart` fails on a new one (`// lint: allow-outline-input-border <reason>` opts out).

The failure: every Comfortable field whose label holds a space (PO Number, Invoice Number, Invoice Date, Due Date — most of them) showed an 8 px gap in its top edge, about 10 px in from the start, where a floating label would sit. It shipped on every platform: the 2026-11-17 store screenshots show it on Linux (16 device px at 2x) and on the web, phone and laptop alike.

The mechanism. `LabeledField` hides the decoration's own label with font size 0 (above), and `InputDecorator` sets `borderGap.extent = label.size.width * 0.75`. SkParagraph — native and CanvasKit both, measured with `TextPainter` under `flutter test` and `flutter test --platform chrome` — lays out a zero-size text that contains a space at **`FLT_MIN` (1.1754943508222875e-38) wide**, not 0; "Name" measures 0, "PO Number" `FLT_MIN`, whatever the letter or word spacing. `OutlineInputBorder.paint` skips the gap only when `gapExtent <= 0`, and otherwise cuts `gapExtent + 2 × gapPadding` = 8 px. No text style reaches exactly 0, so the threshold lives in the border, which is the one thing that can tell a real label (several pixels even for one character at Compact's 12 px) from a hidden one.

Three things keep it whole:

- **The subclass keeps its type through every copy.** `InputDecorator` calls `border.copyWith(borderSide:)` on a border with a default side, and tweens between the resting and focused borders with `ShapeBorder.lerp`; `OutlineInputBorder`'s `copyWith`, `scale`, `lerpFrom` and `lerpTo` return the base class, which would bring the nick back for the length of the focus animation. All four are overridden.
- **A decoration's own `border` wins over the theme's,** so one bare `OutlineInputBorder()` at a call site brings the nick back for that field and nothing else fails — hence the lint rather than a theme setting.
- **The hidden label must stay under a pixel.** A label style that measured even 1 px would be notched again; `labeled_field_border_test` asserts the hidden label is narrower than `kMinFieldLabelGap`.

Pinned by `test/ui/core/widgets/labeled_field_border_test.dart`, which reads the painted pixels of the box's top edge: whole at Comfortable (empty, with a value, focused, with an error, disabled; light and dark; Android and macOS), notched at Compact (with a value, and focused while empty), and the border class on its own (a `FLT_MIN` and a 0.5 px gap draw the whole edge, a 30 px one cuts 38 px, the type survives `copyWith` / `scale` / `lerp`). With the plain `OutlineInputBorder` every Comfortable case reads an 8 px gap.

## A field answers the mouse with its border, never its fill

**Hover changes a field's border (resting `borderStrong`, hovered `ink4`) and leaves the fill alone; the one border for every state is `inFieldBorder` (`lib/app/design_tokens.dart`).** Material tints a filled field under the mouse by default. Here the fill is what makes a field read as a well on its card, so tinting it weakened that; across a form of twenty or thirty fields it flashed a whole rectangle per field as the mouse travelled; and the tint is a translucent ink that read differently on each of the six theme variants. Focus already speaks through the border (accent, 1.5 px), so rest, hover and focus are now one ramp on one channel. `theme.dart` sets `hoverColor: Colors.transparent`.

- **`ink4` under the mouse, 1 px.** It has no hue, so it cannot be mistaken for focus or for an error. The width changes for focus only: a width change on hover makes the text shimmer as the mouse passes.
- **An error keeps its `overdue` border under the mouse, and a disabled field does not react** — the stronger border says "you can type here".
- **Set it as `InputDecoration.border` and set no `enabledBorder` / `focusedBorder` / `errorBorder`.** `InputDecorator` resolves widget states only on `border`, and any of the others, once set, wins over it. The theme and the four shared decorations (`EntityEditField`, `SearchableDropdownField`, `TagPickerField`, `billingFieldDecoration`) all pass `inFieldBorder`; a field that still sets its own fixed `enabledBorder` simply has no hover state.
- **A field on a card beside a shared field takes a shared decoration, never a bare `InputDecoration`.** The theme's own has `r2` corners and a 14 px inset; the shared ones have `r1` and `InSpacing.md`. The billing form's phone layout mixed the two (Number, PO Number, Discount and Auto Bill rounder and set in 6 px more than Client and the dates), so it uses `billingFieldDecoration` like the wide one (`dropdown: true` for a dropdown, whose button is 4 px taller). Pinned by `billing_doc_edit_mobile_details_test.dart`.

Pinned by `test/app/field_border_test.dart`, which asserts the painted border and fill under a mouse pointer.

## Enter-to-save in raw fields and dialogs

Reusable field widgets read the scope automatically (see `OverridableTextField`, `ClientEditField`). Raw `TextField`s with `maxLines == 1` should read `FormSaveScope.maybeOf(context)`, set `textInputAction: TextInputAction.done`, and pipe `onSubmitted` to `scope.trySubmit()`. Dialogs with a single text input + primary action: wrap the dialog body in `FormSaveScope` so Enter fires the primary action (login's fields wire `onSubmitted` explicitly in `lib/ui/features/auth/views/login_screen.dart` — on step 2, Enter moves to an empty *required* field before it submits).

## How the input-type invariants are pinned

Every text input declares the keyboard, capitalization and autofill its data
actually needs. None of this is visible under `flutter test` — a soft keyboard
never renders — so the invariants are pinned by
`test/lint/field_input_types_test.dart` (a source scan keyed on each field's
own label / `apiKey` token, with `// lint: allow-input-type <reason>` as the
opt-out) and by `test/ui/core/edit/entity_edit_field_test.dart`, which reads
the properties back off the underlying `TextField`.

## Date and time shortcuts

Single-date and single-time-of-day inputs go through `InDateField` (`lib/ui/core/widgets/in_date_field.dart`) and `InTimeField` (`lib/ui/core/widgets/in_time_field.dart`) — a typed `TextField` with a trailing picker icon; users type shortcuts *or* tap the icon for the Material modal:

- Date shortcuts: `today` / `tomorrow` / `yesterday` / `now`; signed offsets `+1`, `-7`; bare day `14`; short slash `5/14` (current year, US/EU order from the active pattern); compact `051426` (two-digit year, below); plus ISO `2026-05-14`, the company's active format, and short/long fallbacks.
- Day / month order is the active pattern's *field* order (`_monthBeforeDay`: the first `M` against the first `d`), never its first letter — id 7, `EEE MMM d, yyyy`, opens with the weekday but is month-first. It orders the `d/M/yyyy` vs `M/d/yyyy` fallbacks, so `5/11/26` typed on a `dd.MM.yyyy` company (whose own pattern cannot read slashes) is 5 November, not 11 May, and it orders the short D/M shortcuts (`3/4`, `0304`, `040326`) — except that a year-first pattern (`yyyy-MM-dd`, id 8) keeps those shortcuts day-first (`_shortcutMonthFirst`), as they always were: for an ISO / Swedish user `3/4` is 3 April, and reading it month-first would silently move every date they type that way. With no pattern the shortcuts stay day-first and the fallbacks month-first, as before.
- A numeric date typed with commas or dots is read as the same date with slashes (`_commasAsSeparators`): `30,11,2026`, `1,12,26`, `1,12`, `1.12`. It then follows the day / month order above, and a leading four-digit year takes dashes instead, the ISO path (`2026,11,30`). A German numeric keypad has a comma where the dot would be, and people type dates on it (invoiceninja/app#223); without this, `1.12` with no year parsed nowhere either. Only digits and those separators qualify, so `Nov 30, 2026` keeps its comma. In the `date:` list filter a dot form now works too (`date:1.12`), but its gate (`_unambiguousDate`) still turns away a comma-only date, because a comma there separates a window's two dates.
- Time shortcuts: bare hour `9` → `9:00`; compact `930` → `9:30`; AM/PM suffix `9p` / `9am`; plus `HH:mm`, `H:mm`, `h:mm a`.

**A one- or two-digit year is this century's, in a sliding window; a three-digit year is not a date.** Every server `format_dart` spells the year `yyyy`, and intl reads a `yyyy` field literally — it guesses a century only for `yy` — so `14.11.26` on a `dd.MM.yyyy` company committed 14.11.0026 (invoiceninja/app#200; admin-portal had the same bug for every non-slash format). Each strict parse now goes through `expandTwoDigitYear`: 00–99 lands in the 100 years from 79 before today's year to 20 after it (in 2026, `00`–`46` → 2000–2046 and `47`–`99` → 1947–1999) — intl's own `yy` window, and unlike the old compact shortcut's fixed `< 30` pivot it never expires (that pivot read `051435` as 1935). A year of 100–999 (`14.11.202`, a blur mid-typing) is rejected and the field silently reverts; a typed `0026` reads as 2026. The ISO pattern is tried first only when the input opens with four digits and a dash (`^\d{4}-`): `parseStrict('yyyy-MM-dd')` takes `14-11-26` as the year 14, November 26th, which on a `dd-MM-yyyy` company is the wrong day and month, not just the wrong century. A year-first company still reads `26-11-14` through its own active pattern; anywhere else that short form is not a date. The `date:` list filter goes through the same parser and writes a four-digit year. Pinned by `formatting_test` (groups "two-digit years" and "slash fallbacks"), `in_date_field_test` (typed input), `custom_field_input_test` and `typed_filter_values_test`.

Commit-on-blur + Enter; silent revert on parse failure (the picker icon is the fallback — no red-border noise). Display format comes from the active company `Formatter` (`formatter.settings.dateFormatId`, `.enableMilitaryTime`); without one the field falls back to ISO date and 24-hour time. **Parsing of typed input is locale-independent** — `9` always means `9:00`, `9p` always `21:00`; only display rendering switches between 24-hour and 12-hour.

**Don't use `showDatePicker` / `showTimePicker` directly** for form fields — only one-tap *range* filters still warrant it (`DateRangePickerButton`, `lib/ui/features/dashboard/widgets/filters/`). Reference call sites for typed single-date / single-time inputs: time-log table (`lib/ui/features/tasks/widgets/edit/time_entry_table.dart`), time-entry editor sheet, project due-date field. Parsing rules live in `parseDateInput` / `parseTimeInput` (`lib/utils/formatting.dart`) — reuse those for the same shortcuts without the field chrome.

## Related fields share a row

**An edit form pairs related fields two to a row with `FormFieldPair` (or `pairFields` for a run whose length depends on settings), and splits a long card with `FormGroupHeading`; both live in `lib/ui/core/widgets/`.** Eight full-width fields in one card read as eight long empty boxes and pushed the rest of the form off the first screen. Pair what belongs together (Price beside Cost, Client beside Project, City beside State), not whatever happens to be adjacent, and leave an odd one half width so it lines up with the column above. Below `minPairWidth` (default `Breakpoints.wide`) the pair stacks; a 360–400 px sidebar card does not pair a picker whose value is a name (a task's Status beside its Number cut the status to a word). `ClientEditFieldPair` and `VendorEditFieldPair` are aliases of `FormFieldPair`.

Card order follows what the user came to enter: the key figure first (an expense's Amount, with its currency and date beside it), then what identifies the record, then where it goes (an expense's Client and Project sit in the Invoicing card above the switch that bills it on), then the optional and the collapsible.

The expense forms (`ExpenseInvoicingCard`, shared with Recurring Expense) carry two more conventions. **A switch that reveals fields says what it does in one line under it, and its fields appear only while it is on** — Should be invoiced reveals Invoice Documents and the currency conversion (`mark_invoiceable_help`); Mark paid reveals the payment date, type and reference (`mark_paid_help`); both are Transifex keys React shows too. Turning one off hides its fields but keeps their values. **A value the user cannot set is text, not a disabled box**: the Banking card appears only for an expense linked to a bank transaction, naming it with a View button, because the link is made from the transaction; the raw bank and transaction ids were inputs nobody could fill.

## A field is raised a step off its card, 44 px tall

**A field is filled with `surfaceAlt` inside a `borderStrong` outline (`theme.dart`, `inFieldBorder`), 44 px tall at Comfortable, with `kFieldVerticalGap` (8) above and below and `kLabelGap` (6) between label and box (`field_label.dart`).** Measured from the form designs: page `#141413`, card `#1B1B1A`, field `#222220` with a `#33332F` outline, 44 px boxes about 20 px apart. The field was the page colour, a darker well, which in the dark themes read as a hole; and the desktop theme's compact density took 8 px off every box (36 px), cramped once the label moved above. `LabeledField` gives its child `VisualDensity.standard` at Comfortable; Compact keeps the app's density with the label inside. A suffix icon must not set the height: give it `suffixIconConstraints` with `minHeight: 0`, or a 48 px icon box makes one picker taller than its neighbours. Form cards (`DashboardCardShell` off the dashboard and record column, `FormSection`) draw no rule under the title, and size a `ListTile` / `SwitchListTile` title like the fields (`formCardListTileTheme`).

## An edit screen's fields sit in the shared card

**Every create / edit screen puts its fields in the shared card — `DashboardCardShell` on an entity's own route, `FormSection` (inside `SettingsFormShell`) on a settings-hosted one — never bare on the page, never in a hand-drawn twin (a `Container` / `Material` with `surface` + border + `r3`), never a card inside a card; the scroll view around the cards carries the page gutter (`InSpacing.lg` / `formPagePadding`, 12 px on a phone), so no card runs edge to edge.** The phone invoice editor's Details tab is the reference (`billing_doc_edit_layout.dart`'s `_DetailsTab`: a `SingleChildScrollView` padded `InSpacing.lg`, one `DashboardCardShell`, labels above the fields). Group a long form into several titled cards (a client: details / address / shipping / contacts / settings / notes); a section whose title row carries a control (the payment's Apply to invoices and its Auto-apply button) passes `padding:` and draws its own title in `titleSmall` w600, the card's title style. A tab body of a tabbed editor is a card of its own too (the recurring invoice's Schedule tab). A list row inside a card (a payment allocation, a time-log entry) is a row, not a card.

Why one widget: the twins drifted. The payment editor's `_Section` was a `Material` with a 16 px title, `lg` all round and no shadow, beside `DashboardCardShell`'s `titleSmall`, `md` bottom padding and `shadow1`; the refund screen had two such cards with its mode switch, date and email / gateway switches bare on the canvas between them; the task timer and time-log cards and the recurring invoice's phone Schedule tab (fields bare on the canvas) were the same. `DashboardCardShell` also gives the card a transparent `Material`, so a `SwitchListTile` in it paints its hover and splash — under a coloured `Container` they were hidden. The settings-hosted screens keep `SettingsFormShell`'s 24 px gutter (§ Settings screens — Width cap), which is the one gutter that differs.

Pinned by `test/ui/core/edit/edit_screen_card_chrome_test.dart`: every wired entity module's create builder, and the edit screens the settings tree hosts directly, on a 390 px and a 1280 px window, through every top-level tab — each text input has exactly one shared-card ancestor and no hand-drawn card, a phone card keeps a gutter on both sides, and a field that sets `labelText` is in a `LabeledField` (and vice versa, § Labels sit above the field). It covers create mode only, and only inputs a fresh draft shows. A second pass walks the phone billing editor of all five documents with a client (or vendor) picked and e-invoicing on, so the tabs that hold no `InputDecorator` are checked too: the Contacts tab's rows, the Notes tab's four markdown editors and the E-Invoice tab's fields each sit in one shared card inside the gutter. The Items tab's line-item tiles are rows of their own and are left out, like the wide line-item table.

**The billing editor's tab bodies are cards like the Details tab's, and the E-Invoice body is carded only as a tab.** The narrow Contacts tab draws its checkbox rows in a `DashboardCardShell` with only `sm` above and below (each row pads itself and paints its own hover); the Notes tab puts its four editors in one card. The E-Invoice body is built by each document's wrapper (`BillingDocEditSlots.eInvoiceTab`) and shown both as a narrow tab and as a sub-tab inside the wide notes card, so `BillingDocEditLayout` marks only the narrow tab (`EInvoiceTabInCard`) and the body wraps itself in the card there; inside the notes card it stays bare, never a card in a card, and its document-type read-out takes the field fill (`surfaceAlt`) when it sits in the card. The wide editor's cards — the three details cards, the notes card, the totals card and the PDF pane — are `FormSection`s with their shadow, like every other edit form's (§ An edit screen's fields sit in the shared card; docs/list-density.md: only the dashboard's cards drop it). They were all `elevated: false`, a holdover from 5.1.30 with no recorded reason; the line-item table alone stays flat, a grid with React's hairline and no shadow.

## A blank cascade field names what it inherits, and from where

**A client's blank cascade field (currency, language, payment terms, quote valid until, task rate, send reminders) shows the value it inherits — "Default (Euro)" — and, under the field, where from: "From group Wholesale" or "From company".** The resolver is `inheritedClientSetting` (`lib/ui/features/clients/widgets/edit/client_inherited_settings.dart`), the server's `Client::getSetting` cascade: the client's group if it holds the key at all, else the company. The edit VM carries only the group's id, so the settings card streams the company and the groups itself (archived groups included — a client can still belong to one). It says a plain "Default" whenever the answer is not known: the client names a group that has not loaded or no longer exists, the group holds the key blank, or nothing up the cascade sets a value. "From company" for a client whose group might set the value would be a guess. A day-count field already ends in "days", so its inherited value is the bare number ("Default (30)").

**A task's blank Rate does the same over the task-rate cascade** — "Default ($75.00)" in the field, "From project" / "From client" / "From group Wholesale" / "From company" under it — from `resolveTaskRateWithSource` (`lib/domain/tasks/task_rate.dart`), the one walk `resolveTaskRate` is built on, so the figure and its source cannot disagree. The levels are whatever `TaskRateContextBuilder` has loaded from the local database; a level not yet loaded is skipped and the line corrects itself when it lands. The field ends in `rate_per_hour_suffix` ("/ hr") and, once the task has a rate of its own, starts with the client's currency symbol (`Formatter.currencySymbolFor`, never a hard-coded `$`) — not while it is blank, when the hint already names the currency and the prefix would say it twice (at Comfortable `LabeledField` floats the hidden label, so a prefix shows even on an empty field).

## A website field opens what was typed

**A website field ends in an open-link button (`OpenWebsiteButton` through `EntityEditField.suffixIcon`), enabled only when the value is a web address safe to open — `openableWebsiteUrl`, which assumes `https://` when no scheme was typed and then requires `isSafeWebUrl`.** The button is 44 px on a touch-primary device and 32 px with a pointer, with explicit constraints, `shrinkWrap` and no compact density (`docs/touch-targets.md` traps 2 and 3), and `EntityEditField` gives a suffix icon `minHeight: 0` constraints so it never makes the field taller than its neighbours. Client and vendor share it.

## An edit screen says Unsaved beside its title

**A wide edit screen shows "Unsaved" (a warning dot and word, `UnsavedLabel`) beside its title while the form is dirty, as a live region; there is no "Saved" state, and the narrow header never shows it.** It is drawn by `EntityEditScaffold`, so every entity edit screen has it. The word is in `warning` ink on the bar, not on `warningSoft`, because that pair measures about 4.2:1 in the light themes, short of AA at 12 px. A save pops the screen, so a "Saved" state would only flash; the narrow header has no room beside the title, and its Save button is the cue there.

## A billing document's status sits between its title and Unsaved

**A saved billing document's wide edit header reads title · status · Unsaved: the document's own rounded status pill with the SAVED record's calculated status (past due, expired, viewed included), through `EntityEditScaffold.titleTrailing` and `billingDocEditStatus`.** It reads `vm.original`, not the draft — a due date typed into the form does not make the document past due until it is saved — and draws nothing on a create. Wide only, like the Unsaved label.

## A billing document's dates are checked in order as they are picked

**On the invoice and the quote (`BillingDocType.validatesDateOrder`), a due date before the document date, or a partial due date before the document date or not strictly before the due date, is an inline field error the moment it is picked, and blocks Save with the same words.** The rule is the server's: `Update{Invoice,Quote}Request` has `due_date` `after_or_equal:date` and `partial_due_date` `after_or_equal:date` + `before:due_date` — a strict before, so a partial due ON the due date is refused too (the review brief said "≤"; the server says "<"). The partial due date is checked only while a partial is set (`exclude_if:partial,0`), and a blank date checks nothing (the server fills it from the terms). The credit and purchase order requests carry no such rule. One predicate, `billingDocDateOrderErrors` (`billing_doc_date_order.dart`), feeds both the live error (a server 422 for the field wins) and `validate()`; the messages are app-local (`date_cannot_be_earlier_than`, `date_must_be_earlier_than`) filled with the document's own labels.

## A billing document's details are one panel, its totals one card

Superseded 2026-11-17: the details are three cards again — § A billing document's details are three cards across the top. **The totals card holds the document taxes and surcharges inside its breakdown; the inclusive-tax switch is on the Settings tab, as in React (beta feedback, 2026-11-20: seeded from the company's `inclusive_taxes`, it rarely changes and was a full-width row beside the totals).** A contact list of two or more says how many are ticked ("3 of 4 selected") above its 240 px scroll. The discount switch reads `%` and the document's currency symbol (`Formatter.currencySymbolFor` over the party currency), with `percent` / `amount` as tooltips and screen-reader names, 44 px on touch. A document tax tier shows once the document carries it or "+ Add tax" opens it, up to the company's `enabled_tax_rates` (none at 0). Paid to date shows while it is not zero; Balance Due (`BillingDocType.balanceLabelKey`) shows — leading, on its own band — only while the live balance (total less paid to date; the server recomputes on save) is open by the standing card's rule (`billingDocLeadsWithBalance`), and the slim bottom bar adds it beside Total when the two differ.

## A billing document's details are three cards across the top

**The wide billing edit layout opens with three equal-width cards side by side, top-aligned, each at its own height — the party (client or vendor picker and its contacts); the dates (document date, due date with the invoice's payment-terms button, or the recurring invoice's schedule in their place, then the partial and, once one is set, its due date, then custom fields 1 / 3); the number (number, PO number except on a purchase order, discount with its % / amount switch, the recurring invoice's auto-bill, then custom fields 2 / 4) — every field one box under its label at one height, so the n-th field of each card shares a top.** This is 5.1.30's arrangement, restored after a release that merged it into one two-column panel (Hillel, 2026-11-17: "keep 3 panels at the top"). The panel is built only from a 1024 px body (below it the editor is the tabbed layout, whose Details tab stacks the same fields), so each card has at least ~320 px and the three never need a narrower fallback. It is a plain `Row` of `Expanded` cards, `CrossAxisAlignment.start`. For a few hours the cards were stretched to the tallest one's height (a custom two-pass row), which left the dates and number cards mostly empty beside a long contact list; Hillel asked for them "shorter as before" the same day, so the dates and number cards end just after their last field.

**A field that is a row (the discount and its switch) passes `LabeledField(padded: true)`.** `LabeledField` adds its 8 px above and below (`kFieldVerticalGap`) only to a child it recognises as a bare Material field (`TextField`, `TextFormField`, `DropdownButtonFormField`, `InputDecorator`); the discount's child is a row, so it went unpadded and sat 8 px above the partial beside it ("partial and deposit aren't aligned"). The label stays over the pair.

**A control beside a field takes the field's measured height (`FieldWithSideControl`), and a `SegmentedButton` gets it through its segments' labels — never by stretching it, never from `minimumSize` / `fixedSize`.** The field's box is not one height: 44 px at Comfortable on every platform, 36 px at Compact list density on macOS (label inside, compact density), 54 px at 1.5x text. A `SegmentedButton` sizes its segments from their intrinsic height and ignores a taller constraint, so under `IntrinsicHeight` + stretch its render box measured 44 px while the segments it paints stayed 32 on macOS (TextButton's 40 px floor less compact density's 8) — the gap under the `$` ("there's a gap under the $ symbol by discount"). It also passes only padding, density, tap target and colours from `style` through to the segments (`segmentStyleFor` in `material_ui`'s `segmented_button.dart`), so `minimumSize` and `fixedSize` silently do nothing; the old touch-only `minimumSize: 44` never applied either. So `FieldWithSideControl` (`field_with_side_control.dart`) reports the height of the field's input box (`InputDecorator.containerOf`, so a helper or 422 error line under it never counts) after the frame and rebuilds the control with it, and when the field would keep less than `textScaler.scale(64)` px beside the control it stacks the control under the field at full width (`billing_doc_discount_switch_fit_test` sweeps all five documents over 390–1440 px at 1x / 1.5x / 2x text); and the switch sets the vertical density to its minimum (a 24 px floor) and wraps each label in a `SizedBox` of that height. `billing_doc_edit_desktop_details_test` pins the three cards (same top and width for all five documents, each field card ending the same distance under its own last field, the dates card taller than the number card once a partial due date is added), which field sits in which card, the Client / date / number, due / PO and partial / discount boxes sharing a top at 44 px, and — on macOS and Android, light and dark, Comfortable and Compact, text at 1x and 1.5x — the `SegmentedButton` and both painted segments sharing the discount box's top and bottom. `billing_doc_edit_layout_characterization_test` pins the paint order.

## An invoice's due date offers the company's payment terms

**On an invoice (`BillingDocType.offersPaymentTermPresets` — `dueDaysCascadeKey == 'payment_terms'`) a small "Payment Terms" icon inside the due date field, beside its calendar button (`InDateField.trailingAction`; on a narrow field, at the end of the label's line — § A narrow date field holds one icon), opens a menu of the company's terms, and a pick sets the due date to the invoice date plus that term's days.** `BillingDocPaymentTermsButton` (`billing_doc_payment_terms_button.dart`) lists each distinct `num_days` once, shortest first (`paymentTermPresetDays`), worded as the due date's own cascade hint words them — "Due on Receipt" for 0, else "Net N" (`due_on_receipt`, `net`) — with the resulting date beside each through the company `Formatter`. It is disabled while the invoice date is blank, absent when the company has no terms, and never on a quote (valid-until is a different setting). It opens its Drift watch once, in state, because the edit layout rebuilds on every keystroke. The menu is a `BackDismissibleMenuAnchor`, so Android back closes it. It was a labelled button under the field until Hillel found it took a row of its own and got in the way (2026-11-17).

## A narrow date field holds one icon

**An `InDateField` with a `trailingAction` (the invoice due date's payment terms) keeps it inside the box only while the box, by its measured width, fits the longer of its hint and value beside every icon (the clear button counted whenever the field is clearable, so picking a date never moves it); narrower, the box holds one icon — at Comfortable the action moves to the end of the label's line (`LabeledField.trailing`), at Compact it takes the calendar's place as a menu of "Select date" and the terms.** Two icons in a phone's half-width due date cut its hint to "e.g. 31/Ja…" (Hillel, 2026-11-17). The decision is width, never platform: a narrow desktop window gets the same, a tablet's half-width field keeps both icons inside. The builder gets an `InDateFieldActionSlot` (`inField` / `labelLine` / `replacesCalendar`, plus the field's `openPicker`), so the action draws itself for the place.

The label-line button costs the line no height, so the due date's box stays level with the invoice date's beside it: `LabeledField` lays it over the line in a square of the platform's target size (44 px on touch, 28 with a pointer), starting at the top of the field's own space, and centres its 16 px icon on the label's line through an `IconButtonTheme` alignment, keeping the label clear of the square. On touch the square therefore reaches about 15 px into the top of the box below it, over the top few pixels of the calendar button — the price of a full target with no extra row. At Compact there is no label line, and the terms cannot ride in the calendar flow: `showDatePicker` has no slot for them. So the one icon is the calendar, opening a menu whose first item is "Select date" (the picker) and whose rest are the presets: every preset stays one tap away, the picker costs one tap more. With no terms the icon is just the calendar. `in_date_field_test` (trailing action) pins the three placements at 360 / 165 / 140 px, in LTR, RTL, dark and at 2x text with no overflow; `billing_doc_edit_mobile_details_test` pins the phone due date (one icon in the box, the terms at the label line's end, icon on the label, boxes level), the wide one (both inside), and Compact (the calendar menu sets Net 30).

## A phone's deposit fields start behind "Add deposit"

**On the narrow billing editor the partial (deposit) amount and its due date start collapsed to an "Add deposit" link (`add_deposit`) while both are empty; a value on the draft — however it got there — or a server error on either field shows them, and once opened they stay open.** Most documents never take a deposit, and on a phone the two fields cost a full row of the Details tab. The tap focuses the amount on the next frame. The wide dates card keeps both fields (it has the room), and the Items tab of the narrow strip carries the draft's line count (`BillingDocEditTab.count`, blank lines excluded) through the shared `TabCountBadge`.

## A focused field never changes its place in the tree on state

**A focused field never changes its place in the tree on state — vary a wrapper's value, never add or drop it: a remounted `EditableText` opens no input connection, so later keys are lost.** Swapping `cond ? Wrapper(child: body) : body` changes the parent's child type, so everything under it — `TextField`, `EditableText`, a `RawAutocomplete` — is unmounted and inflated again. A `FocusNode` the caller owns survives that: it is re-attached in the same frame and still reports `hasFocus`. But `EditableText.dispose` closes the old text-input connection (`_closeInputConnectionIfNeeded`), and a new `EditableText` opens one only from `_handleFocusChanged` → `_openOrCloseInputConnectionIfNeeded`, on a focus *change* (`packages/flutter/lib/src/widgets/editable_text.dart`, Flutter 3.50: `dispose` ~3657, `_openOrCloseInputConnectionIfNeeded` ~4195, `_handleFocusChanged` ~4989). Mounting on a node that is already focused is not a change, so the field looks focused, keeps its caret and text, and the platform has no client to deliver keys to. Nothing throws; clicking out and back in recovers it.

This shipped as invoiceninja/app#203 ("only the first typed letter will be shown"), reported from the Flatpak but true on every platform. The wide line-item table's trailing "Add an item" row commits on a 250 ms debounce, and that commit promotes it from ghost to real (`_applyRow`). Two wrappers keyed off `isGhost` then changed shape: the ghost-only `Opacity(opacity: 0.55)` around the whole row body, and the tab-forward `Focus` that `_NumericCell` mounted only on the ghost's last numeric cell. Anyone who paused for 250 ms after the first letter — to look at the product search, say — lost the rest of the word, in the Item, Description, Cost, Discount and custom text cells alike; a fast typist kept the word and was left with a deaf field. The fix keeps both wrappers mounted: `Opacity(opacity: isGhost ? 0.55 : 1.0)` (1.0 paints the child directly, with no layer), and an inert `Focus(canRequestFocus: false, skipTraversal: true)` whose `onKeyEvent` ignores everything when there is no tab-forward — which also removes the invisible Tab stop the old wrapper's own focus node added. Keeping the cell mounted exposed one more thing the remount had hidden: `RawAutocomplete._onChangedField` runs `optionsBuilder` on every controller change, focused or not, so a row reseeded under an unfocused Item cell (a line removed ahead of it, the row turning back into the ghost) started the product search's 200 ms debounce and a server fetch for a cell nobody was looking at. `_ProductCell` now answers an unfocused rebuild from the cache alone (`billing_doc_items_tabs_tasks_tab_test`'s "bills only hours" case caught it as a pending timer).

The same rule covers a wrapper that comes and goes for any other reason; `_CutOffNameTooltip` holds its field under a `GlobalKey` for exactly this, because `Tooltip` with nothing to say builds its child bare. Pinned by the `typing into the ghost row keeps every key` group in `test/ui/features/billing_shared/line_item_table_row_state_test.dart`, which types one character at a time with pauses past the commit and asserts `tester.testTextInput.hasAnyClients` — the text alone misses the fast-typist case.

## A save the server would refuse is refused on the device

A save no longer waits for the server (docs/after-saving.md § Save never waits for the server), so a 422 now usually arrives after the user has moved on, as a toast. What the server's `Store*Request` / `Update*Request` rules decide from the draft alone is therefore checked before the local write, and shown inline under the key the server's 422 would use, through the same `fieldErrors` path. Keys no field renders (`invoices.0.amount`, `contacts.1.email`, `custom_surcharge2`) show in `SaveFailedBanner`, which lists every field error.

The rules are pure functions in `lib/domain/validation/server_save_rules.dart`, each returning `{apiKey: SaveRuleError}`. A view model lists the ones that apply in `GenericEditViewModel.serverRuleErrors()`, and `saveRuleMessage` words them through `translate`, which `EntityEditScreenScaffold` sets from its context. `validate()` still runs and wins on a shared key. A rule that has to read a stored record goes in `serverRuleErrorsWithLookups(EditLookups)` and runs at Save only.

| Entity | Rule (server source) | Key |
|---|---|---|
| Invoice, quote, credit, recurring invoice, purchase order | `max:99999999999999` on `amount` (recomputed as the sum of cost × quantity), `discount`, `custom_surcharge1..4` | the field |
| Invoice, quote (update only) | `due_date` `required_if` a partial due date is set; the server fills a blank one on create, and on an invoice update when the stored invoice has none either (`UpdateInvoiceRequest::prepareForValidation`, from the payment terms) — so only clearing a due date the invoice has is refused there (`partialNeedsDueDate(serverFillsBlank:)`, `invoice_partial_due_date_rule_test`) | `due_date` |
| Invoice (both), quote (create), recurring invoice (both) | `ValidProjectForClient`: the project's client is the document's (lookup) | `project_id` |
| Recurring invoice | `next_send_date` `after_or_equal:yesterday`, server clock (UTC) | `next_send_date` |
| Payment (create) | `client_id` required; no invoice row above that invoice's open amount (`withValidator`, a draft held to its amount) | `client_id`, `invoices.N.amount` |
| Payment, expense | `amount` `max:99999999999999` | `amount` |
| Client, vendor | `contacts.*.email` `nullable\|distinct\|email`: exact duplicates flag every row; the format check is deliberately loose (Laravel's RFC check accepts `a@b`) | `contacts.N.email` |

Already checked before this, and left alone: billing document client / vendor, date order and partial range; quote expiry; task time-log overlaps (`timeLogProblem`); project name and client; payment balance and credits (`validateForSave`).

Deliberately not checked:
- `invitations.*.client_contact_id` `distinct`. `setContactInvitation` cannot produce a duplicate.
- Anything that needs server-only state: `exists`, plan limits, locked statuses, e-invoice and Verifactu rules, credit balances, a payment's apply / refund totals. The apply and refund dialogs already cap their amounts.
- Client and vendor contact password strength. The client portal password is not on these forms.
- Product numerics: the server sets no max on them.

React checks almost none of this on the client (the client-name guard and task overlaps only). Tests: `test/domain/validation/server_save_rules_test.dart`.

## A number the server holds unique is checked before the save

Every numbered entity's `Store*Request` / `Update*Request` carries `Rule::unique('<table>')->where('company_id', …)->ignore($id)` on `number`, and a client's on `id_number` too. Entities: invoice, quote, credit, purchase order, recurring invoice, payment, client, vendor, expense, recurring expense, project and task. The rule counts every row of the company, archived and soft-deleted included. "Number already taken" was the most common server rejection a save met.

`NumberAvailabilityRepository` (`Services.numberAvailability`) answers `taken`, `free` or `unknown` (`NumberLookup`):
- **Drift** first, for records the server has not seen: `BaseEntityDao.anotherRecordHolds(onlyUnsynced: true)`, an exact match on the column in any state among dirty and `tmp_` rows, excluding the record itself. A `tmp_` id also excludes the real id its create landed under.
- **The server**, when online, decides for everything else: `GET /api/v1/<entities>?number=<n>&status=active,archived,deleted&page=1&per_page=2`, under the company's `RequestScope`, bounded at 4 s. Every entity's `number` filter (and `ClientFilters::id_number`) is an exact `where`. `QueryFilters::status` with all three states matches every row. Two rows come back so the record itself cannot hide another. A stored copy does not outvote it: a number changed on another device leaves a stale row until the next refresh, and a local hit used to block Save before the server was asked.
- Offline, a timeout or an error falls back to every stored record: a hit is `taken`, none is `unknown`, which never blocks. The outbox's 422 stays the backstop.
- **A deleted invoice never counts locally.** Its server delete renames the number to `<n>_deleted` (`MarkInvoiceDeleted::cleanup`, so it can be used again), while the local row keeps `<n>` — "delete INV-0042, create INV-0042" was refused until a refresh. A delete still queued goes ahead of the save. Only invoices (`NumberAvailabilityRepository.kNumberFreedOnDelete`): every other entity's delete keeps the number, and the unique rule counts it.

On the form, `GenericEditViewModel.uniqueNumbersOf` names the fields. Typing in one starts a 500 ms debounced lookup. A `taken` answer shows inline through `fieldErrorFor`, but not in `fieldErrors`, so the banner stays quiet until Save. Save blocks on a value already known taken. A value nobody has asked about yet (⌘S straight after typing) is looked up at Save, bounded at 2 s, and a slower answer does not block. A blank number is the server's to assign, and an unchanged one is the record's own, so neither is looked up. The message uses the server's words where Transifex has them (`invoice_number_taken`, `quote_number_taken`, `credit_number_taken`, `expense_number_taken`, `recurring_invoice_number_taken`). Elsewhere it is the app's `number_already_taken` / `id_number_already_taken`. Tests: `test/data/repositories/number_availability_repository_test.dart`, `test/ui/core/edit/generic_edit_view_model_number_check_test.dart`.
