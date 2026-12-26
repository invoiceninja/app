/// The sign drawn before a record's number: `#0042`.
///
/// German doesn't write one: a document's number stands alone there, and
/// "#RE-0042" reads as a mistake (invoiceninja/invoiceninja discussion 13632).
/// `Localization` sets the language as it loads, so a label built where there
/// is no `BuildContext` follows it too.
library;

const Set<String> _languagesWithoutSign = {'de'};

String _sign = '#';

/// Called by `Localization` each time a language loads.
void setNumberLabelLanguage(String languageCode) =>
    _sign = numberSignFor(languageCode);

/// `#`, or nothing in a language that writes no sign before a number.
String numberSignFor(String languageCode) =>
    _languagesWithoutSign.contains(languageCode) ? '' : '#';

/// [number] as a label: `#0042`, or `0042` in German. A display string only;
/// never what is stored, searched for or compared with the server's.
String numberLabel(String number) => '$_sign$number';

final RegExp _signBeforePlaceholder = RegExp(r'#\s?(?=:)');

/// A translation's own sign before a number's placeholder
/// (`Zahlungsbeleg #:number`), dropped to match [numberLabel].
Map<String, String> withoutNumberSigns(Map<String, String> strings) => {
  for (final MapEntry(:key, :value) in strings.entries)
    key: value.contains('#')
        ? value.replaceAll(_signBeforePlaceholder, '')
        : value,
};
