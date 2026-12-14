# Rich text editing

Companion to CLAUDE.md § Rich text editing. `MarkdownTextField` is the shared WYSIWYG editor for the note-shaped fields. The main file carries one line per rule; this doc carries the evidence — what the stored value actually is and what converts in each direction, the read-only surfaces, the inbound-HTML fold, the sliver pointer gate, and the caret theming. Template-variable chips live in `docs/template-variables.md`.

## The shared editor and its dependency pin

`lib/ui/core/widgets/markdown_text_field.dart` is the shared WYSIWYG editor for every markdown-bearing field — the four billing-doc notes fields on all five entities, the 8 Defaults terms/footers, email settings, reminder templates, the user signature. It wraps `super_editor`, pinned in `dependency_overrides` to a monorepo SHA; the markdown serializer lives inside that package (the separate `super_editor_markdown` dependency is gone).

## One-way data flow

**One-way data flow.** Parent owns the stored string and feeds `initialValue` + `externalValueKey`; the widget debounces edits and emits HTML via `onChanged`. Changing `externalValueKey` forces a reseed after an external write — see `overridable_markdown_field.dart`.

## Server content is safe by construction

**Server content is safe by construction.** `super_editor` deserializes markdown into Flutter's widget AST — no HTML/JS execution context.

## `height` is a floor, not a size

**`height` is a floor, not a size.** The field grows with its content up to `maxHeight` (half the viewport, capped 480) and only then scrolls internally; a contradiction resolves in favour of the floor (asserted). `expand: true` opts out — the parent bounds it, which is what the desktop notes pane does.

## No new editor instances

**No new editor instances.** Don't reach for `TextField` + markdown post-processing for a free-text field that needs formatting — reuse `MarkdownTextField`.

## Inbound HTML is folded to markdown, never handed to the deserializer raw

**Inbound HTML is folded to markdown by `markdownFromLegacyHtml` (`lib/utils/legacy_html_markdown.dart`) — never handed to the deserializer raw, and never with a hand-rolled `replaceAll`.** HTML is a **permanent** inbound shape for these fields, not legacy Quill residue: the React client edits the very same `public_notes` / `terms` / `footer` with TinyMCE. Raw, it is destroyed two ways, both silent. A **block** tag makes `markdown`'s `HtmlBlockSyntax` treat the line as a raw HTML block *running to the next blank line*, and super_editor's block visitor drops raw text — so a `<ul>` deleted the list **and everything after it** (invoiceninja/app#107). An **inline** tag survives as literal text, because `InlineHtmlSyntax` isn't in `markdown`'s default set and super_editor's `defaultInlineHtmlSyntaxes` only ever see `md.Element`s (from `**bold**` / `[t](u)`), so `<strong>` is painted to the user verbatim. Either way the loss **persists**: `_seedDocument` baselines `_lastEmitted` on the round-tripped value, so the first keystroke writes the mangled document back. Three traps if you extend the converter: (1) the tag regex must require `<` to abut the name **and** attributes to carry `=value` — a permissive tail (`[^<>]*`) turns `'qty < table rate > 10'` and `'mail <form@x.com> now'` into tags and eats the text between the brackets; (2) merge line breaks *as they are emitted* (`_MarkdownWriter`), never with a `\n{3,}` sweep at the end — a sweep can't tell a run it created from a blank line the user typed, which super_editor preserves as an empty paragraph node; (3) it must stay **idempotent**, since its own output is what gets re-parsed on the next open. Entities are deliberately untouched — `markdown`'s `DecodeHtmlSyntax` resolves them downstream against the full WHATWG table.

## A read-only editor blocks pointers at the sliver, not around the host

**A read-only editor blocks pointers at the *sliver*, never around the scroll host.** `_EditorHost` nests a `CustomScrollView` so `SuperEditor`/`SuperReader` gets a viewport of its own, and an `IgnorePointer` wrapped around **that** switches the viewport off too: content past the box could not be scrolled into view by drag or by wheel, it was simply cut off — the other half of #107, and it applied to every unfocused field, plus disabled ones (`enabled: false`) and, via `OverridableField`'s own `IgnorePointer`, every inherited value at client/group scope. Use `SliverIgnorePointer` (a sliver-to-sliver proxy, so the sliver protocol survives) and pass `blockPointerWhenInactive: false` from `OverridableMarkdownField`, which goes inert via `readOnly` instead — the one mode that leaves the reader live. A tap still promotes to editing because `ScrollView` hit-tests opaquely, so its drag recognizer joins the arena first and rejects on a movement-free pointer up.

## The editor's own scroll host is `primary: false`, or the form cannot be dragged

**The editor's own scroll host is `primary: false`, or the form around it cannot be dragged.** A vertical `ScrollView` built with no `controller` and no `primary` counts as primary, and a primary one defaults to `AlwaysScrollableScrollPhysics` (Flutter `scroll_view.dart`, the `physics` initializer). `_EditorHost`'s nested `CustomScrollView` hit that default, so every field claimed every vertical drag that started on it, overflowing or not, and with nothing to scroll the drag went nowhere. On the phone's invoice Notes tab four 200 px boxes left only the labels and gaps to scroll the page by. The tester reported it as the touch screen lacking "broad sensitivity across the area". `primary: false` takes the platform physics, which bid for a drag only when the content overflows, so a short field hands it to the enclosing list and a long one still scrolls itself (#107). super_editor is not involved: its Android touch interactor accepts a pan only over the caret or after a long press. Pinned by `markdown_text_field_test.dart` › *a drag on a field whose content fits scrolls the form around it*, for both the reader and the live editor.

## The editor reveals its caret in the enclosing form itself

`EditableText` scrolls every ancestor `Scrollable` to keep its caret clear of the soft keyboard; super_editor does not. Its iOS / Android touch interactors (`_ensureSelectionExtentIsVisible`) move the caret into view only inside the field's own `CustomScrollView` (see the previous section), so a field low in a form opened its keyboard over itself and the user typed blind. The report was the phone's invoice Notes tab: Private Notes sat just under the fold, and after the tap the Scaffold shrank (invoiceninja/app#105 is fixed) but the tab's `ListView` never moved, which left the field behind the sticky totals and the keyboard.

`_MarkdownTextFieldState._revealCaret` makes up for it. It runs post-frame, at most once a frame, on the editor gaining focus, on every composer selection change (typing included, and typing is also what grows the field) and on `didChangeMetrics` when the bottom inset grows (the keyboard opening; a window resize must not pull the form back). It reads the caret rect from the editor's `documentLayoutKey`, converts it into the field's **own** box, which sits outside the inner scroll view so super_editor's inner offset is left alone, clamps it to that box and calls `showOnScreen` with `EditableText`'s 20 px padding and 100 ms animation. The pin is `the soft keyboard scrolls the form to the caret, not just the field` in `markdown_text_field_test.dart`. Without the reveal the outer offset stays at 0.

## The mobile caret is themed through `primaryColor`

**The mobile caret is themed through `Theme.of(context).primaryColor`, and the `DefaultCaretOverlayBuilder` sitting right next to it is desktop-only.** `CaretDocumentOverlay` returns an empty box on Android/iOS unless `displayOnAllPlatforms` is set, so the file's explicit caret override never reached a phone; there the caret comes from `AndroidHandlesDocumentLayer` / `IosHandlesDocumentLayer`, which — along with all three Android drag handles, the iOS handles, the iOS magnifier border, and `SuperReader`'s own handles — fall back to `Theme.of(context).primaryColor`. `buildInTheme` leaves `primaryColor` unset, and Flutter derives it as `isDark ? colorScheme.surface : colorScheme.primary`: in dark mode that is the markdown field's **own background**, so the caret was painted invisible on every dark palette while light mode looked perfect (invoiceninja/app#108). The editor sliver therefore carries a scoped `Theme(data: Theme.of(context).copyWith(primaryColor: t.accent))` — one seam, because the per-builder `caretColor` / `handleColor` params reach the caret but not the Android handles (those read the controls controller, whose `controlsColor` is `final`) and `SuperReader` consults no controls scope at all. `Theme` builds only `InheritedWidget`s and no `RenderObject`, which is the only reason it may sit inside the sliver host. The regression test must be **dark-themed** — every light-mode test passes either way.

## These fields are HTML on the wire, so the editor emits HTML

**The value is HTML in and HTML out; markdown is only how `MarkdownTextField` thinks.** `public_notes` / `private_notes` / `terms` / `footer` — and the settings templates behind the same widget — are HTML to every other participant, and this app was the only one writing something else. React edits all of them with `components/forms/MarkdownEditor.tsx`, which despite the name is TipTap (or legacy TinyMCE) and saves `editor.getHTML()`; every one of its read-only views injects the stored string with `dangerouslySetInnerHTML` into a `white-space: normal` container; the client portal renders `{!! html_entity_decode(e($public_notes)) !!}`; and the server sanitizes each field through `Purify::clean` on write (`app/Http/Requests/Request.php:212`), whose whitelist (`app/Services/Pdf/Purify.php`) keeps every block and inline tag an editor writes, the whole table family (`table thead tbody tfoot tr th td caption colgroup col`) and attributes such as `style`, `width`, `align`, `colspan` and `rowspan`, but drops `colwidth` and `nowrap` (measured with the real `Purify::clean`, 2026-12-13). Markdown is honoured only when a company sets `markdown_enabled`, which defaults to **false** (`CompanyFactory.php:50`) and is sniffed heuristically even then — so the `\n\n` this app used to send collapsed to one run-on line and `**bold**` printed its asterisks (invoiceninja/app#159). `htmlFromEditorDocument` (`lib/utils/editor_html.dart`) is the outbound half; `markdownFromLegacyHtml` is still the inbound one, and together they close the loop. Only `_valueFor` converts: the markdown still drives every *internal* comparison (`_lastSerialized`, `_defaultSerialized`, the chip-undo staleness guard), so opening a record — or saving one untouched — emits nothing and rewrites nothing. A legacy plain-text or markdown note becomes HTML on the user's first real edit and not before.

**The output must never contain a newline.** `HtmlEngine.php` runs `nl2br()` over these fields on the PDF path, so a `\n` between two block tags renders as an extra blank line on the invoice. The server gives React the same guarantee from the other side, by deleting every `\n` from a payload carrying `X-REACT` (`StoreInvoiceRequest.php:160-175`, duplicated across the invoice / quote / credit / PO / recurring / client requests). We don't send that header, so the guarantee has to hold here; `editor_html_test.dart` asserts it over every construct the editor can produce.

**It is a document walker, not `serializeDocumentToMarkdown` + `markdownToHtml`.** super_editor's markdown serializer escapes nothing (`document_to_markdown_serializer.dart:406-547`), so a paragraph whose plain text is `5 * 3 * 2`, `# 1 priority`, `- see below` or `a_b_c` serializes verbatim — and re-parsing that as markdown would promote the user's own words to emphasis, a heading or a list, then *persist* the result. Reading the document's node types and attributions directly means nothing in the text can become markup. It also keeps super_editor's private dialect (`¬underline¬`, `~strike~`, `:---:` alignment rows, `![a](u =100x50)` size notation) out of a value three other clients have to read. The inline writer mirrors `AttributedTextMarkdownSerializer` step for step — same visitor, link outside the style marks — plus a stack that closes and reopens tags around *partially* overlapping spans, which markdown tolerates as `**a*b**c*` and HTML does not. One ordering differs: `<code>` is always the **innermost** tag (`<strong><code>`), and a mark that starts inside a code span closes and reopens the code around it. Code holds only text, so the serializer's code-first order wrote `<code><strong>&lt;b&gt;</strong></code>`, which the fold read as a code span holding `**`: the second save printed the asterisks and an `&amp;` more.

**Byte-stability across the server is not the invariant; the fixed point is.** `Purify::clean` reparses with `DOMDocument` and re-serializes with `saveHTML`, so `<br>` and attribute order are the server's call. What must hold is that `htmlFromEditorDocument(deserialize(markdownFromLegacyHtml(v)))` is stable — otherwise every open-and-save churns the record. `editor_html_test.dart` pins that over ~23 stored shapes, including the ones that degrade **once** and then hold. A `<pre>` block used to be one of them, the app's own Preformatted included; it now keeps its block (§ Code is taken out of the fold before anything else runs). A `<table>` flattens if it gets this far — but in `MarkdownTextField` it never does: a top-level table is cut out whole before the fold runs (§ A top-level table is cut out whole and written back as stored), and any other is shown as its own HTML (§ A value the document cannot hold is shown as HTML source). The one place a table still reaches the fold is `htmlFromEditableValue`, i.e. the Custom gateway `text` field, which has no editor; editing a stored table there flattens it, a known gap.

Closing that loop needed four fixes on the inbound side, each of which was a leak before: `<img>` now maps to `![alt](src)` (it used to fall through as an unmapped inline tag and be painted at the user as raw markup); `<blockquote>` keeps its `>` marker (a quote used to degrade to a plain paragraph on the next save); an *interior* `<p></p>` asks for four newlines, which is exactly one empty `ParagraphNode` to `_EmptyLinePreservingParagraphSyntax`, so a blank line somebody typed survives; and a link destination's entities are decoded, since nothing downstream decodes inside one and `?a=1&amp;b=2` would otherwise gain an `&amp;` every trip.

**An inline tag with no markdown equivalent is now dropped, keeping its text.** `<span style="color:red">`, `<font>` and `<mark>` used to be left in place as literal text. That round-tripped only by accident — the literal tag went back to the server and the browser re-parsed it — while the user stared at raw markup inside the editor the whole time. With an escaping writer it would be strictly worse: the tag would reach the web app as a visible `&lt;span …&gt;`. The span's own colour or size is the price; the words are what matter, and the tag pattern is conservative enough (a real tag name abutting `<`, attributes requiring `=value`) that prose is never eaten.

## The notes are in the app's font, set on the editor's own text style

**The field's all-block rule names `kSansFontFamily` and `kScriptFallbackFonts`, as the theme does for every other text.** super_editor does not inherit the ambient `DefaultTextStyle` (`inheritDefaultTextStyle` is off), so a style with no family fell through to the platform's system font (San Francisco, Roboto, the browser's default), the one place in the app not in Inter Tight, and past the bundled Arabic / Hebrew / Thai / Lao / Khmer fallbacks CLAUDE.md requires. It also made every note a row of black boxes in a widget-test render, where text with no family draws in the test font. Pinned by `markdown_text_field_test.dart`, "the text is in the app's font".

## The format menu is the web app's, and its headings are styled after the all-block rule

**The toolbar's format menu offers exactly the web app's list (`TipTapEditor.tsx` `formatItems`): Paragraph, Heading 1–4, Preformatted, and every heading level is styled by a rule added *after* the field's all-block rule.** That rule (`_buildStylesheet`'s `addRulesAfter`) merges `fontSize: 14` and its padding over every block, super_editor's own `header1`–`header3` rules included, so before the menu existed a heading typed with `# ` drew as body text in bold. The sizes are the web app's ems over the field's 14 px (2em, 1.5em, 1.17em rounded to 16.5, 1em). h5 and h6 (`##### ` still makes one, and the server keeps both) draw and read as Heading 4. Preformatted is a super_editor code block (`codeAttribution`), drawn in `kMonoFontFamily`; a paragraph block can't take a background, so there is no grey box as in the web app.

As in the web app, a heading picked again turns back into a paragraph (`toggleHeading`), and a list item becomes a plain block. Code is plain text, as in the web app's code block: a block going into Preformatted loses its marks (the writer saves none of them, so the editor shows none), and since code holds no variable chips (`templateVariableNodeHoldsChips`) its `$tokens` come back as text, and its chips come back when it leaves: the text changes length, so the node is replaced rather than retyped, and the selection is clamped. The toolbar repaints on composer changes only, and a block's type is not one, so the field rebuilds after a style change: the trigger names the style.

On macOS the web app's (TipTap's) block shortcuts work in the editor and are shown in the menu: ⌘⌥0 Paragraph, ⌘⌥1–4 the headings, ⌘⌥C Preformatted (`_editorKeys`, by physical key, since ⌥ changes what a digit types). Not as Ctrl+Alt elsewhere: on Windows that is AltGr, and AltGr+0 types `}` on a German keyboard. The menu's title and tooltip are `text_format`, not the bundle's `format`, which is untranslated in many locales and means a *file* format in others.

On a touch screen the trigger is an icon (its name is read out), tinted like B / I / U when the style is not Paragraph, and the menu a bottom sheet. Its route takes the focus, which drops the field to its reader, so the selection is captured before it opens and the editor re-entered on it afterwards, picked or not: the same dance as Insert variable. The toolbar scrolls sideways rather than overflowing, and on touch every button is a full 44 px target. Pinned by `markdown_text_field_format_menu_test.dart`.

## A toolbar menu must not take the focus from the editor

**A menu on the editor's toolbar passes the editor's focus node as `childFocusNode` and sets `requestFocusOnHover: false` on its items.** A blurred `MarkdownTextField` drops back to its reader at once, which unmounts the toolbar and the menu with it, and super_editor clears the selection on blur: the pick then lands on nothing. A `MenuAnchor` takes the focus twice by default. On open, `MenuAnchor._open` sets the menu's scope as the first focus in a post-frame callback, unless the anchor has a `childFocusNode`; then `RawMenuAnchor` asks *that* node for the focus instead, a no-op when it is the editor's own. On hover, `MenuItemButton.requestFocusOnHover` defaults to true. `BackDismissibleMenuAnchor` passes `childFocusNode` through for this. Nothing is lost by it: the toolbar exists only while the editor has the focus, so it was pointer-only already. Pinned by the format menu test's hover case.

## Code is taken out of the fold before anything else runs

**`markdownFromLegacyHtml` first replaces every `<pre>` and every markdown fence, in document order, with a placeholder (`_protectCode`), and only the tag loop puts them back, as a fenced code block holding the decoded text.** Code is the one place where text that looks like markup is content. Left in, every rule of the fold rewrote it: `<code>` became a backtick, a `<div>` written as code a paragraph break, and the block itself plain paragraphs, the editor's own `<pre><code>a<br>b</code></pre>` included. These details hold it together:

- **Entities are decoded inside the code.** A fenced block is literal to the parser, so nothing downstream decodes in it, and `&lt;` would gain an `&amp;` on every save.
- **A fence already in the input is protected too, and whichever comes first wins.** The fold's own output is fenced code holding *decoded* text, so on its next run `<pre>x</pre>` written as code would otherwise be read as a tag and the fold would stop being idempotent. `foldLeftRawHtmlBlock` skips fence bodies for the same reason: a `<div>` written as code is not a raw block about to be deleted, and must not force the field to source.
- **Only a literal newline right after `<pre>` (or its `<code>`) is dropped,** as an HTML parser drops it. A leading `<br>` is a blank first line somebody typed; stripping after the `<br>` conversion lost it on every open.
- **Inside a list item a `<pre>` keeps only its words** (escaped back to entities), as every `<pre>` used to, since a fence there would end the list. An empty `<pre>` leaves nothing. A `<pre>` holding an image or a link is left to the old path, since code keeps only text, and a `<pre>` inside a blockquote or heading loses that wrapper (its text survives).
- **Any tag inside a `<pre>` is dropped with a permissive pattern (`_kTagInPre`), not `kHtmlTagPattern`.** A `<pre>`'s brackets are entities, so `<` before a letter is a tag there; the strict pattern kept `<span nowrap>` as code text. Bounded: an attribute can't hold a bare `<`, so a near miss ends at the next bracket.
- **Inline `<code>` holding an entity or a style mark is taken out too (`_protectInlineCode`), decoded, and put back as a code span after the tag rules,** so `&lt;` gains no `&amp;` and a `<b>` written as code stays text. A mark inside it (what 5.1.44's writer stored for bold code) goes *between* the spans: `<code>a<strong>b</strong></code>` is `` `a`**`b`** ``. Backticks already in the HTML are left as text: pairing them would take the prose between two spans for code. The slot is two private-use characters chosen per call from those the input does not hold; a fixed pair switched the protection off for a note that held it.

A menu that keeps its focus on the editor never sees Esc, since the anchor's dismiss shortcut wraps only its own subtree. The editor's own first keyboard action (`_editorKeys`) closes it through the controller the field passes `BackDismissibleMenuAnchor`, and halts the key. A `HardwareKeyboard` handler was tried first: returning true from one does not stop the key, so the same Esc went on and closed a dialog behind the field.

TipTap writes literal newlines and a `language-` class; both read as the editor's own form. Pinned by `legacy_html_markdown_test.dart` (code blocks) and `editor_html_test.dart` (the format menu blocks come back as they went in).

## A read-only render of a notes field goes through `plainTextFromHtml`

**Every read-only render of one of these fields — and every "is it empty" gate in front of one — goes through `plainTextFromHtml` (`lib/utils/notes_html.dart`).** They carry markup no matter who wrote it, so a `Text` widget handed the raw value prints tags; that was already happening for anything authored on the web, and making this app write HTML would have made it universal. The call sites are the client and vendor detail notes cards, the billing-doc overview's Notes / Terms block, the recurring-invoice and purchase-order detail strips, and the notes columns of the seven HTML-bearing registries (via `cellNotes` / `colNotes(html: true)`). `valueBuilder` strips too, because it is the copy-to-clipboard value — multi-line there, `singleLine: true` in a cell that has one line to spend. The emptiness gates matter as much as the rendering: `<p></p>` is what an HTML editor stores for an empty body, and gating on the raw string reserves a card with nothing in it — so `ClientDetailNotesCard.hasContent` and `VendorDetailNotesCard.hasContent` exist and both layouts call them (a card that hides itself still costs its caller a gap).

Expense, project, product, payment, task description and line-item description are **not** in this set: React edits those in a plain `<textarea>` and the portal `nl2br`s them, so they are plain text everywhere and must stay that way.

## A field with no editor converts at its seams, and which converter depends on where its value came from

**A field seeded from a stored value inverts the fold with `htmlFromEditableValue`; a field that is always typed from scratch uses `htmlFromPlainText`.** Three surfaces are HTML on the wire but have no editor behind them, and getting this pair wrong is silent and destructive. A Custom gateway's **`text`** config is *seeded*: it shows `markdownFromLegacyHtml`'s output so the user reads words instead of tags, which means whatever comes back is markdown, so the way out has to be the fold's inverse. (The **Send Email body** used to be the other seeded one; it is a `MarkdownTextField` now — invoiceninja/app#139 — so it owns both conversions itself.) Pairing the fold with `htmlFromPlainText` instead shipped for a day and degraded any formatted template that was merely customised and sent — `<strong>Bob</strong>` came back as `**Bob**`, a `<ul>` as `<p>- One<br>- Two</p>`, and an `<a href>` as a literal `[label](url)`, i.e. a dead link. `htmlFromEditableValue` folds *before* it parses, so it is total: markdown, HTML the user pasted, and plain text all normalise to the same canonical output, and `editor_html_test.dart`'s fixed-point corpus is what proves it. The **Send Email sheet** and the **client bulk-update note** are the other kind — they start empty and are typed — so `htmlFromPlainText` is right there, and it deliberately does not interpret markdown: a note reading `5 * 3 * 2` must stay `5 * 3 * 2`.

## Report cells are flattened at the parse, not at the widget

**A report's string cells are flattened by `plainTextFromHtml` in `report_preview_api_model.dart`, because five surfaces read the same string.** `public_notes` / `private_notes` are selectable report columns on every one of these entities (`app/Export/CSV/BaseExport.php`), and the server only strips tags for some of them — `InvoiceDecorator` strips `terms` / `footer` / `public_notes`, `ClientDecorator` strips both notes, `CreditDecorator` strips only `terms`, and `QuoteDecorator` / `PurchaseOrderDecorator` / `RecurringInvoiceDecorator` / `VendorDecorator` define no notes methods at all, so those arrive with their markup. Stripping at the single `ReportColumnType.string` construction covers the table cell, the narrow card list, the column filter (`filterText`), the sort (`sortKey`) and the group key that feeds the group rows, the drill-down crumb and the chart's axis labels — all of which derive from the same two strings. Doing it at `_CellText` instead would fix one of the five.

## Local list search matches the markup, and that is a known cost

**Searching an invoice / quote / credit / purchase-order / recurring-invoice list matches the *raw* notes value, tags included.** `payloadJsonLike` (`lib/data/db/dao/_payload_search.dart`) runs `lower(json_extract(payload,'$.public_notes')) LIKE '%needle%'`, so a search for `p`, `em`, `li` or `href` now matches every row that has a note. It was already true for anything authored on the web; storing HTML from here broadens it. It is a false-positive widening rather than lost results — the notes clause sits on top of number, PO number, custom values and client name — and the honest fixes are both disproportionate: a denormalized plain-text search column means a migration on a shipped database, and dropping notes from search costs a real capability (clients and vendors already don't search theirs). Left as is, deliberately.

## A typed break accumulates, a block boundary merges

`_MarkdownWriter` (`lib/utils/legacy_html_markdown.dart`) *requests* breaks rather than writing them,
and resolves the request when real text arrives. `requestBreak` takes the **larger** of two pending
requests, which is right for block tags: `</p><p>` asks twice for the one boundary it describes, and
summing would open an empty paragraph between every pair.

Consecutive `<br>`s are the opposite — each is a break the author typed — and taking the max collapsed
`a<br><br>b` to `a\nb`, byte-identical to what `a<br>b` folds to. The corpus in
`test/utils/editor_html_test.dart` pins `'<p>a<br>b</p>'` as a fixed point, i.e. one newline ↔ one
`<br>`, so the second break was simply gone by the next save.

That was not an edge case. **Every** Invoice Ninja default email body is
`'<p>$client<br><br>' . <message> . '</p><div>$view_button</div>'`
(`app/DataMapper/EmailTemplateDefaults.php`), and that string is exactly what
`OverridableMarkdownField(defaultValue: defaults.body)` feeds the editor. So changing one word in
Settings → Templates & Reminders dropped the blank line after the greeting from the saved template and
from every mail that company sent thereafter. The same loss hit the Send Email body, notes/terms/
footer pasted from an email, and the app's own output: two Shift+Enters produce `a\n\nb` in one
`ParagraphNode`, which `editor_html.dart` emits as `<p>a<br><br>b</p>`, and the next open deleted one.

`requestHardBreak` now counts consecutive `<br>`s in `_pendingBreaks`, separately from `_pending`, and
`writeText` flushes `max(_pending, _pendingBreaks)`. Two counters, not one, because a `<br>` that merely
decorates a boundary the block tags already asked for (`</p><br><p>`) must not push it a line wider —
which a naive "always sum" does, and which `'<P>one</P><BR>two'` in the fold's own test catches.
Capped at 4, the most the encoding distinguishes (1 = soft break, 2 = paragraph boundary, 4 = paragraph
plus one deliberately blank one).

Neither the fold's tests nor the fixed-point corpus had a `<br><br>` case. **Note the corpus asserts
`cycle(cycle(x)) == cycle(x)` — stability, not identity** — so adding the shape there would have passed
vacuously; the fix is pinned by explicit expectations in both files instead. Still open, same root
cause, lesser: Gmail's `<div><br></div>` blank line yields a plain paragraph break rather than an empty
paragraph, because `openParagraphIsEmpty` is tracked for `p` only.

## An empty marker construct must release the break hold

`holdBreaks()` suppresses break requests between a list/heading/blockquote marker and the text that
belongs to it — TinyMCE writes `<li><p>One</p></li>`, and honouring that `<p>` would strand the marker
on a line of its own, which CommonMark reads as an empty item plus an unrelated paragraph.

The **only** thing that cleared the flag was `writeText`, and only when the text had a non-whitespace
character. A construct containing no text had nothing to clear it, and since `requestBreak` is a no-op
while held, the suppression then ran to the **end of the document**: its own `</li>`, the `</ul>`, and
every later block's request was discarded, and the next real text was appended straight onto the
stranded marker.

```
<ul><li></li></ul><p>Next</p>              ->  '- Next'
<ul><li>One</li><li></li><li>Two</li></ul> ->  '- One\n- - Two'
<h2></h2><p>Next</p>                       ->  '## Next'
<blockquote></blockquote><p>Next</p>       ->  '> Next'
```

So a note whose list ended with a blank bullet had **the following paragraph turned into a bullet**, and
a blank bullet between two items made the next one **change nesting depth** — both persisted by the save
and both visible in the rendered PDF. `<li><p></p></li>` is what TinyMCE writes for an emptied item, and
`editor_html.dart` writes `<li></li>` for a `ListItemNode` with empty text, so the app produced its own
trigger.

`releaseBreaks()` now runs at all three closers. It is called **before** the closing `requestBreak` in
the heading and blockquote arms, not after: those arms request their break unconditionally, and while
the flag is still set that request is dropped too.

## A value the document cannot hold is shown as HTML source

**A value with a table the document can't cut out cleanly — or one the fold would delete text
from — is shown as its own HTML, verbatim, in a plain source box; any other field can be switched to
its source from the formatting toolbar, and back from the strip above the box
(invoiceninja/app#174).** A table at the top level of the value opens in the document now, whole
(§ A top-level table is cut out whole and written back as stored); a table inside a list item, a
quote or another element, and unbalanced table markup, still come here.

The report was a three-column company footer, written in the web app, that "appears empty" in
Settings → Company Details → Defaults. The fold has no rule for a table and cannot have a faithful
one, and what it did instead depended on who typed the markup. `test/_html_table_fixtures.dart`
holds one of each:

| Stored shape | What the editor showed | What the first keystroke stored |
|---|---|---|
| TipTap / TinyMCE output | three stacked paragraphs | `<p>` per cell — the table is gone |
| Hand-written, cell text on its own indented line | one paragraph, then a code block | `<pre><code>` holding the rest |
| A cell tag `kHtmlTagPattern` refuses — `<td nowrap>`, `style=width:33%; text-align:left`, `style=“width: 33%”` | **nothing** | `''` plus whatever was typed |

The third row is the report. A refused tag is left as literal text at the start of its line;
`markdown` 7.3.1's `HtmlBlockSyntax` takes that line through the next blank one as a raw HTML block
(condition 6, and it can interrupt a paragraph); and super_editor's block visitor has a no-op
`visitText`, so the block is dropped. When every cell opens with such a tag, every line goes. It is
reachable from React without anyone doing anything odd: the source-code modal calls
`onValueChange(htmlCode)` with the textarea's string (`TipTapEditor.tsx:1146`) and the sync effect
then sets `currentValue` back to it, so pasted HTML is stored as typed until the user next edits in
the WYSIWYG. Opening and saving untouched was always safe — nothing is emitted until a real edit —
but an empty box invites the edit.

**Why not super_editor's own table.** It has a `TableBlockNode` and a GFM table syntax, and
`editor_html.dart` can write one. Neither carries a cell width, an alignment, a `colspan`, or block
content inside a cell (`<td><p>…</p><p>…</p></td>` is what TipTap writes), so the footer would still
be rewritten on the first edit — just into a prettier wrong thing. That is why a table is now held as
its stored string instead (§ A top-level table is cut out whole and written back as stored).

**Two detectors, permissive on purpose.** They are asked of the HTML *around* the tables
`splitTopLevelTables` cut out, and of the whole value when it found one it couldn't.
`hasTableMarkup` (`lib/utils/html_source.dart`) matches a table-family tag on its **name alone**. `kHtmlTagPattern` is strict because it *rewrites* — matching
prose eats the user's words — but this one only *routes*: a false positive opens a field as source
with the value exactly as stored, a false negative hands a table to an editor that flattens it. So
`<td nowrap>` is caught here even though the fold refuses it. (`<` must still abut the name:
`qty < table rate > 10` is not a table.) `foldLeftRawHtmlBlock` (`legacy_html_markdown.dart`) is the
other half and is not a table check: it asks whether a line of the fold's *output* still opens with
a block-level tag, which is exactly the precondition for the deletion above —
`<p hidden>Gone</p><p>Kept</p>` trips it, and a "did the document come out blank?" check alone would
not, since "Kept" survives. It mirrors CommonMark condition 6 rather than "any `<`", because
`<john@x.com>` at the start of a line is not a block to the parser and must not flip a plain note
into source. `richEditorCannotHold` (`editor_html.dart`) combines them with two backstops — a blank
document from a value that has words in it, and a deserialize that throws (which used to take the
whole field down).

**It is not a formatting check.** `<span style="color:red">`, `text-align`, a font size: still
dropped on the first edit, still opening in the rich editor. Every one of those is a button on the
web app's toolbar, and showing each such note as raw tags to people who have never seen one was
judged worse than the loss. `<style>` / `<script>` blocks on their own are not caught either (the
fold drops the tag and keeps the CSS as a paragraph). The manual toggle is the way to the source for
all of these, and the choice lasts for the visit, not across visits — a value is not *forced* unless
one of the detectors says so.

**The source box holds the stored string, and so does the baseline.** In rich mode `_lastEmitted` is
baselined to the document's *canonical re-serialization* so that opening a record emits nothing.
For a table that is the flattened value, which means the `next != _lastEmitted` guard in
`didUpdateWidget` was true on every rebuild that bumped `externalValueKey` —
`OverridableMarkdownField` hashes the value into the key, so that is every emit. In HTML mode the
baseline is therefore the raw value, and a separate `_held` (the seed value until the first emit,
then the emitted one) is what rich → HTML shows, so a look at the source of an untouched field can
change nothing. `MarkdownFieldController.flush()` returns **null** from an untouched source box,
which is its documented contract and which every caller already falls back from; "Save as default"
on a document footer then hands company settings the stored string rather than a re-serialization.

**Line breaks are the one thing converted, and only on the way out.** The server runs `nl2br()` over
these fields on the PDF path (`HtmlEngine.php:823`) and deletes newlines only for a request carrying
`X-REACT` (`UpdateInvoiceRequest.php:191`), which this app does not send. A line break between two
tags — the first thing anyone does in a source box — would print as a blank line on the invoice, and
between two table rows as a blank line *above* the table, where the browser hoists the stray `<br>`.
`wireHtmlFromSource` decides by where the break sits: inside a tag it is one space; beside a
block-level tag or a `<br>` it is source formatting and is dropped (what the server does for React);
between words **or beside an inline tag** it becomes `<br>`, because that is what the PDF already
renders for it and what the rich path writes for the same value — collapsing it would join two lines
of an address the first time `Company\nStreet` was edited as source. Two consequences, both accepted:
source indented by hand comes back as one wrapped line on the next visit (React's source view shows
`getHTML()`, also one line), and the first edit of a value stored *with* breaks between tags (legacy
TinyMCE output) stops the PDF adding a blank line for each — which the rich editor already did to
such a value.

**Where the controls live, and why not in the label row.** Rich → HTML is a `</>` button at the end
of the formatting toolbar, under the web app's own name for it (`source_code`): a resting field
gains no chrome, and there are eight of them on the Defaults page. HTML → rich is a strip above the
box, shown whether or not the box is focused, because a field full of tags has to say why at rest.
While the value is forced the strip shows the reason instead of the button. Both sit **inside the
frame**: the billing notes tabs pass `showLabel: false, expand: true`, which takes the early return
at the top of the label-row code, and a label-row action there would put the `Expanded` frame into
a Column with no bounded height.

**What the mode has to keep its hands off.** The document, composer and editor are still built on
every seed — `dispose`, the chip summary and the way back all need them — but nothing may write to
them while they are hidden: `_onDocumentChange`, `_insertVariable`, the chip Undo closure (a toast
outlives the switch) and `_applyPendingCaret` all check the mode first. `_editing` follows focus in
HTML mode, since there is no reader to promote from; without that the blur block never ran, an
emptied box never got its default back, and a default that arrived mid-edit was never adopted. And
rich → HTML does **not** reseed: the toolbar is only up while a `SuperEditor` is mounted, and it is
still holding the composer a reseed would dispose.

**A consequence on the email surfaces.** A *customised* template with a table at its top level
opens in the document, the table drawn and the chips live around it; one with a table it can't cut
out opens as source in Templates & Reminders and in Send Email, without chips. That is the right trade — one
edited word there used to send the flattened table — and it is not the common case: none of the
server's default templates contains a table (`EmailTemplateDefaults.php`), and Send Email's default
body is the template's own body, not the wrapped email (`TemplateEngine.php:169`). "Insert variable"
there writes the raw `$token` at the caret.

**The source box is `readOnly`, never `enabled: false`.** A disabled `TextField` wraps itself in an
`IgnorePointer` and takes its own scrolling with it — #107 again, for a footer longer than the box.
Smart quotes, smart dashes, autocorrect, suggestions and spell check are all off, and the first is
load-bearing: iOS would turn `style="width: 33%"` into the curly-quoted shape in the table above.

**The box's text is not quite the source: embedded image data is shown as a placeholder.** The web
app's image button embeds an upload as a `data:` URI (TipTap's `allowBase64`), so a footer with a
logo in one cell is a single unbreakable word several hundred KB long. Measured under
`flutter test` with a 300 KB payload: **~2.1 s to mount the box and ~2.0 s per keystroke**, all of it
text layout — the emit itself (the wire rule plus the detectors) is 3 ms — and the markup the user
came to edit is somewhere under a wall of `AAAA…`. `elideDataPayloads` swaps each payload of 512+
characters for `[base64-data-1-300KB]` and `restoreDataPayloads` puts it back before anything leaves
the box; with that the same value shows 104 characters and a keystroke costs what any other does.
So `_htmlController.text` may only be compared with itself (`_lastHtmlText`, `_isPristine`);
everything that reads it for its *meaning* — the emitted value, the detectors — goes through
`_htmlSourceOf`. A deleted placeholder takes its image with it, a copied one brings it along, and a
number with no payload behind it (pasted from another field) is left as typed rather than guessed
at. The placeholder is plain ASCII on purpose: it has to render in the bundled mono face, and it
must not read as markup, a `$variable`, or Twig. An image the user pastes in *while* editing is not
elided until the next seed — rewriting the text under a live caret is the worse trade.

**Ligatures are off in the box.** JetBrains Mono draws `</` and `/>` as single glyphs (`calt`). In
a box whose whole content is tags that makes every closing tag look like a character nobody typed.

Pinned by `test/utils/html_source_test.dart` (the detectors, the wire rule and its fixed point, the
placeholders) and `test/ui/core/widgets/markdown_text_field_html_mode_test.dart` (verbatim seed with
no emission, the three blanking shapes, the key-bump and late-default cases, the toggle, `expand`,
read-only scrolling, an embedded image intact on the wire, the pending edit surviving teardown).

### The source can be previewed

The strip's **Preview** shows the source formatted, read-only, in place of the box (`_previewing`),
and **HTML** goes back. A beta user with a table in a quote's public notes asked for it: the box was
all they had, and the only way to see the result was the PDF below.

It renders `_held`, not the box's text, in which embedded images are cut short, and always on white:
the colours in pasted HTML are chosen for paper. It is an `HtmlWidget`, not a web view, since several
can sit on one form. Inline styles apply; a `<style>` block does not.

## A top-level table is cut out whole and written back as stored

**`documentFromStoredValue` (`editor_html.dart`) cuts every top-level `<table>…</table>` out of the stored value before anything is folded, and each becomes one `HtmlTableNode` (`lib/utils/html_table.dart`) holding the stored string; `htmlFromEditorDocument` writes it back as `wireHtmlFromSource(stored)`.** No edit anywhere else in the field can rewrite a table, because nothing ever parses it into a model: the only change on the way out is the source box's line-break rule (a `\n` between tags dropped, one between words a `<br>`), which keeps "the output never contains a newline" and is what the server does for the web app anyway. The PDF then prints the same table, minus the blank line `nl2br` used to put above a pretty-printed one.

`splitTopLevelTables` is a scanner, not a regex: quote-aware (`title="a > b"`), nesting-aware (a table in a cell belongs to its outer table), case-insensitive, and it skips comments and `<style>` / `<script>` text at any depth. It stops at the last `>`, so a long value of unclosed brackets is linear, and a value with no table markup never reaches it: `richEditorCannotHold` and `documentFromStoredValue` take their old path for it, unchanged. "Top level" means no element is open around the table, except a `<p>`, which a table closes as every HTML parser closes it. A table inside a list item, a quote, a `<div>` whose attributes would be lost, or unbalanced table markup returns null, and `richEditorCannotHold` (now asked per segment) sends the value to source as before. It never rewrites what it finds, so it accepts any attribute syntax, smart quotes included: the three shapes that used to come out blank (#174) open as tables.

The pieces of the seed that compare or test the value had to learn about the block. `_serialize` passes `HtmlTableMarkdownSerializer`, which writes a one-line stand-in keyed by the table's content, because super_editor's markdown serializer skips a node nobody claims and a table's removal compared equal to nothing having happened. "Blank" (`_isBlankStored`) asks for a liftable table as well as an empty fold, since a fresh table from the web app has only empty cells and folds to `''`. The default template is lifted the same way as the value. An untouched field holding a table answers `MarkdownFieldController.flush()` with null, the documented "nothing to flush", so "Save as default" hands company settings the stored footer rather than one with its line breaks resolved. An empty paragraph sits before a table that opens the document, after one that ends it and between two that touch, so the caret always has somewhere to go; the writer drops a blank paragraph at either end, as it always did, and a padding paragraph anywhere while it is still the node the opener made, so opening and saving adds nothing. The mark is an `Expando` on that node instance, not metadata: super_editor copies a paragraph's metadata on Enter, so a blank line the user typed would have inherited a metadata mark, while any edit makes a new node, which carries no `Expando` entry. Something stored between two tables that folds to nothing (`<p></p>`, `<br>`, the web app's way to keep them apart) opens as an unmarked blank paragraph and is written back as `<p></p>`.

Proven over the shapes the server actually stores. `kStoredTableCorpus` (`test/_html_table_fixtures.dart`) is generated by `tool/purify_check.php`, which runs the real `Purify::clean` out of the server checkout: TipTap with resized columns, TinyMCE pretty-printed, hand-written with `nowrap` and inline styles, a three-column presentation footer, merged cells under a `<thead>`, a list and a paragraph in one cell, a nested table, TipTap 3.35.1's fresh insert, `&nbsp;` cells, a code block in a cell, two adjacent tables. `notes_tables_test.dart` asserts for each: it opens as one block per table, is written back as stored untouched and after an edit around it, open-and-save is a fixed point, and what it writes opens as the same tables (a draft restore). `notes_tables_server_test.dart` sends every output through the same oracle and asserts the server stores exactly what the editor sent; like `totals_parity_test.dart` it reports SKIPPED, never passed, without PHP and the checkout, so CI does not run it.

## A table is deletable, and every removal is offered back

**A table block stays deletable, as a table is in the web app, and `MarkdownTextField` offers each removal back with "Table deleted · Undo", whatever removed it.** Making it non-deletable (`NodeMetadata.isDeletable: false`) was tried and measured: the table then survived every path, but Backspace at the start of the paragraph after it merged that paragraph into the one *above* the table (`mergeTextNodeWithUpstreamTextNode` skips a non-deletable block), on macOS, Android and iOS alike, and a range deletion moved the text after the table above it. Deletable, super_editor behaves as TipTap does: Backspace after a table moves the caret onto it, a second Backspace removes it (replacing it with an empty paragraph that keeps its node id), and nothing jumps. super_editor's history is off in this app, so the safety net is the Undo. `_offerTableUndo` compares the tables before each document change (`_tables`) with the document after it, so every path is covered by one hook: Backspace, a soft keyboard's delete, a range deletion, typing over a selected table, a cut. It does not read the change's events: several of super_editor's paths (the IME delete, a selected block deleted or typed over) replace the block with a paragraph under the same id and report a change, not a removal, and those tables went with no toast. One toast per change, its action marked `undo: true`: the toast controller merges identical toasts and keeps only the newest action, which lost the first of two tables deleted together, and an undo action is never merged. ⌘Z / Ctrl+Z in the editor runs it too while it is up (`_editorKeys`, ahead of super_editor's own undo, which has no history here), and the toast is dismissed when the field goes. Its Undo restores every table the change took, in document order, each under a new id into the empty paragraph super_editor left in its place (it keeps the table's id), else after the nearest node before it that still exists (`_nodeOrder`, a snapshot of the order before each change; a table restored by the same Undo counts), else first. When the change emptied the body and the default came back before the tap, Undo restores the value from before the change, as the chip Undo does. Pinned by `markdown_text_field_tables_test.dart`.

## A table is drawn on paper, from its stored HTML

**`HtmlTableComponentBuilder` (`notes_table_block.dart`) draws a table block with `HtmlWidget`, on white in either theme, with pointers passing through to the editor; it is registered on the `SuperEditor` and the `SuperReader` alike.** White, as the source Preview is and the PDF prints it: a stored table's own colours are chosen for paper. The sheet is rounded with a hairline border, so it has an edge against a dark field, and an accent ring shows a selected table (2 px) or the caret beside it (1 px): a selection tint on white, and a caret at its edge, were close to invisible, and the second Backspace removes what is selected. A screen reader hears "Table:" and the table's words (`notes_table`; the bundles' `table` is "Bàn", furniture, in Vietnamese). It builds synchronously (`buildAsync: false`): past 10 000 characters `HtmlWidget` builds in the background and first lays out as a "Loading" box. `HtmlWidget` lays out `colspan` / `rowspan`, borders, `text-align` and block content in cells; what it leaves out is supplied by a `customStylesBuilder` from the web app editor's own table CSS (`TipTapEditor.tsx`): `width: 100%` for a table that sets no width of its own (TipTap writes `min-width: 75px` on every table nobody resized, which `HtmlWidget` laid out as the width, one letter a line), a 1 px grid with `8px 12px` padding and a filled header, neither for `role="presentation"`, and no margin on the `<p>` TipTap puts in every cell (with one, every row was three lines tall). It does not read a `<colgroup>`; the first row's cells get their column's width from it, and `HtmlWidget` still spreads the columns within the table's own width, so a resized TipTap table shows its total width but even columns. The PDF is the server's render and is unaffected. The table is capped at the field's width (so `%` resolves against it), since a document block cannot scroll sideways: one sized wider than the field in `px` is laid out to the field's width with its text wrapping, which reads better on a phone than the table scaled down. Only content that cannot wrap that far is scaled down to fit. It keeps the stored direction, left to right (`// rtl: physical`), and a screen reader reads its words.

A tap on a table, in the reader (an exact hit in `_enterEditing`) or the editor (`_HtmlTableTapDelegate`), switches the field to its source with that table's markup selected, where the cells can be edited, with the strip's way back open: the document holds the table, so nothing forces source. The table editor replaces that.

## A notes field shows its cascade default only over a value that is truly `''`

A new document's terms, footer and public notes show the settings-cascade default muted, as the value the server fills on create (`InvoiceService::fillDefaults`). The server fills only an `empty()` value, and its `Request` runs every notes field through `Purify::clean` first, which keeps `<p><br></p>`. React saves an emptied field as exactly that, and a clone copies it. So `MarkdownNotesField` hands the editor its `defaultValue` only when the value is `''`, never for markup with no text in it. The editor folds that markup to an empty document and would otherwise show the default over a PDF that prints none. "Save as default" stays disabled over blank markup all the same: saving it would clear the company setting. Test: `markdown_notes_default_test.dart`.

## The editor asks for its focus, it does not wait to be given it

**`MarkdownTextField` calls `requestFocus` once its `SuperEditor` has mounted (`_takeFocusOnMount`); `autofocus: true` alone loses it under a `FocusOwnerKeeper`.** A tap on the reader first unfocuses whatever had the focus, so the last editor is torn down before this one mounts. That parks focus on the route's scope, which is the very thing a keeper repairs: in the same frame it claims its own node, the scope then remembers a focused child, and Flutter drops an autofocus that finds one. The editor mounted with its toolbar and a caret (the tap's own selection), and no input connection. Find in line items put a keeper around every billing document's editor in 5.1.35, so notes, terms and footers took no text there until 2026-12-06 (forum 23690, reproduced on the web demo as an Android tablet). Pinned by `markdown_text_field_test.dart`, "a tap under a FocusOwnerKeeper opens the keyboard on the field".
