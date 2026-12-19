import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../_localization_helper.dart';

/// CI lint: every entity list's search field names what it searches.
///
/// The placeholder is a single localization key threaded verbatim through
/// `EntityTokenSearchField` → `TokenSearchField` → `FilterEntrySheet`. It used
/// to be one shared "Search or try is:archived" on every list: filter syntax
/// as the first words a new user read. Now each list has its own app-local
/// `search_<entity>_list_hint` ("Search invoices"), and the `is:` tip is the
/// filter button's tooltip (docs/list-search-field.md).
///
/// History worth keeping: Payments once kept a plain Transifex
/// `search_payments` when every other list used the shared hint, and nothing
/// caught it — `shared_list_widgets_test` checks that a list screen *uses* the
/// shared field, not which key it hands over.
void main() {
  final fields = Directory('lib/ui/features')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('_token_search_field.dart'))
      .toList();

  // Otherwise a directory move or a renamed suffix turns each test below into
  // `expect([], isEmpty)` — green, and guarding nothing.
  test('the search-field scan still matches', () {
    expect(
      fields.length,
      greaterThan(10),
      reason:
          'only ${fields.length} *_token_search_field.dart found — the glob is '
          'no longer matching',
    );
  });

  final hintKey = RegExp(r"hintKey:\s*'([a-z0-9_]+)'");

  /// Fields with no `is:` key to advertise, which keep a Transifex
  /// `search_<entity>` label and the plain Add filter tooltip. Documents: the server never archives or
  /// soft-deletes a file, so the list has no state filter at all
  /// (`buildDocumentFilterKeys`). Still checked for resolving to a string.
  const noFilterHint = {'document_token_search_field.dart'};

  /// `<file basename>` → the key it passes.
  Map<String, String> declaredHintKeys() => {
    for (final f in fields)
      if (hintKey.firstMatch(f.readAsStringSync()) case final m?)
        f.uri.pathSegments.last: m.group(1)!,
  };

  test('every entity search field declares a hint key', () {
    final declared = declaredHintKeys();
    final missing = [
      for (final f in fields)
        if (!declared.containsKey(f.uri.pathSegments.last))
          f.uri.pathSegments.last,
    ];
    expect(
      missing,
      isEmpty,
      reason:
          'hintKey is a required parameter on both TokenSearchField and '
          'EntityTokenSearchField, so a file with none means the regex above '
          'no longer matches how it is written:\n  ${missing.join('\n  ')}',
    );
  });

  test('every entity search field uses the *_list_hint convention', () {
    final offenders = [
      for (final e in declaredHintKeys().entries)
        if (!noFilterHint.contains(e.key))
          if (!RegExp(r'^search_[a-z_]+_list_hint$').hasMatch(e.value))
            '${e.key}: ${e.value}',
    ];
    expect(
      offenders,
      isEmpty,
      reason:
          'each list names what it searches through an app-local '
          'search_<entity>_list_hint in assets/i18n/_app_pending.json (and '
          'every _app_pending_<locale>.json):\n  ${offenders.join('\n  ')}',
    );
  });

  test('every hint key resolves to its own string, with no filter syntax', () {
    // Lookup is active locale → en.json → _app_pending.json → the raw key, so
    // an unresolved key paints its own name into the search box. Go through
    // the real Localization rather than re-deriving that precedence (and its
    // blank-counts-as-missing rule) here.
    final l10n = bundledLocalization();
    final rendered = {
      for (final e in declaredHintKeys().entries) e.key: l10n.lookup(e.value),
    };

    final unresolved = [
      for (final e in declaredHintKeys().entries)
        if (rendered[e.key] == e.value ||
            (rendered[e.key] ?? '').trim().isEmpty)
          '${e.key}: ${e.value}',
    ];
    expect(
      unresolved,
      isEmpty,
      reason:
          'these hint keys are in neither en.json nor _app_pending.json, so '
          'the search field renders the raw key:\n  ${unresolved.join('\n  ')}',
    );

    // Each list says what it searches: no two alike, none teaching syntax.
    expect(
      rendered.values.toSet(),
      hasLength(rendered.length),
      reason:
          'two lists share a placeholder:\n  '
          '${rendered.entries.map((e) => '${e.key}: "${e.value}"').join('\n  ')}',
    );
    expect(
      [
        for (final e in rendered.entries)
          if (e.value.contains(':')) '${e.key}: "${e.value}"',
      ],
      isEmpty,
      reason:
          'the is: tip is the filter button\'s tooltip, not the placeholder',
    );
  });

  test('the app-local hint keys live in _app_pending.json, not en.json', () {
    // en.json is generated: tools/transifex_importer/bin/import.dart parses the
    // upstream PHP and writes each <locale>.json wholesale. A hand-added key
    // there is deleted by the next routine import, and the field then falls
    // through to the raw key. search_transactions_or_filter_hint shipped that
    // way for exactly this reason.
    final en = enStrings();
    final stranded = [
      for (final e in declaredHintKeys().entries)
        if (e.value.endsWith('_list_hint') &&
            (en[e.value] ?? '').trim().isNotEmpty)
          '${e.key}: ${e.value}',
    ];
    expect(
      stranded,
      isEmpty,
      reason:
          'move these to assets/i18n/_app_pending.json — en.json is overwritten '
          'by the Transifex importer:\n  ${stranded.join('\n  ')}',
    );
  });
}
