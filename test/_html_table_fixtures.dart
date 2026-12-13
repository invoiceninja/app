/// Stored footers shared by the HTML-source tests (invoiceninja/app#174).
library;

/// The footers `MarkdownTextField` used to destroy, by what happened to each
/// (invoiceninja/app#174). Every one is a three-column table; they differ
/// only in who wrote the markup.
///
/// What the web app's TipTap editor writes: flattened to three paragraphs.
const kTipTapTable =
    '<table style="min-width: 75px"><colgroup><col style="min-width: 25px">'
    '<col style="min-width: 25px"><col style="min-width: 25px"></colgroup>'
    '<tbody><tr><td colspan="1" rowspan="1"><p>Company GmbH</p></td>'
    '<td colspan="1" rowspan="1"><p>Bank: ACME</p></td>'
    '<td colspan="1" rowspan="1"><p>VAT: DE123</p></td></tr></tbody></table>';

/// The legacy TinyMCE editor, which pretty-prints: flattened the same way.
const kTinyMceTable =
    '<table style="border-collapse: collapse; width: 100%;" border="1">'
    '<colgroup><col style="width: 33.3333%;"><col style="width: 33.3333%;">'
    '<col style="width: 33.3333%;"></colgroup>\n<tbody>\n<tr>\n'
    '<td>Company GmbH</td>\n<td>Bank: ACME</td>\n<td>VAT: DE123</td>\n'
    '</tr>\n</tbody>\n</table>';

/// Hand-written and indented: everything after the first line became one
/// code block.
const kIndentedTable =
    '<table width="100%">\n  <tr>\n    <td>\n      Company GmbH<br>\n'
    '      Street 1\n    </td>\n    <td>\n      Bank: ACME<br>\n'
    '      IBAN: DE00\n    </td>\n    <td>\n      VAT: DE123\n    </td>\n'
    '  </tr>\n</table>';

/// Hand-written with a valueless attribute, an unquoted value holding a
/// space, and smart quotes — three shapes the fold's tag pattern refuses.
/// Each reached the editor as a **blank document**: the report's "appears
/// empty".
const kBlankingTables = <String>[
  '<table><tr><td nowrap>Company GmbH</td><td nowrap>Bank: ACME</td>'
      '<td nowrap>VAT: DE123</td></tr></table>',
  '<table width=100%><tr><td style=width:33%; text-align:left>Company</td>'
      '<td style=width:33%; text-align:center>Bank</td>'
      '<td style=width:33%; text-align:right>VAT</td></tr></table>',
  '<table><tr><td style=“width: 33%”>Company</td>'
      '<td style=“width: 33%”>Bank</td><td style=“width: 33%”>VAT</td>'
      '</tr></table>',
];

/// A table the editor still can't hold, because it sits inside a list item:
/// it opens as HTML source, as every table did before tables were lifted out
/// whole (`splitTopLevelTables`). The source box's tests use it to get there.
const kTableInAList = '<ul><li>$kTipTapTable</li></ul>';

/// The pretty-printed TinyMCE table, inside a list item likewise.
const kTinyMceTableInAList = '<ul><li>$kTinyMceTable</li></ul>';

/// Table shapes as the server stores them: each was written the way its
/// editor writes it and run through the real `Purify::clean`
/// (`tool/purify_check.php`, invoiceninja `v5-develop` a6b7cea2d4), which
/// leaves every one of them alone on a second pass. Regenerate with that tool
/// rather than editing by hand.
const kStoredTableCorpus = <String, String>{
  'tiptap_widths':
      '<p>Thanks for your business.</p><table style="width: 480px"><colgroup><col style="width: 200px"><col style="width: 160px"><col style="width: 120px"></colgroup><tbody><tr><th colspan="1" rowspan="1"><p>Item</p></th><th colspan="1" rowspan="1"><p>Hours</p></th><th colspan="1" rowspan="1"><p>Rate</p></th></tr><tr><td colspan="1" rowspan="1"><p>Design</p></td><td colspan="1" rowspan="1"><p>12</p></td><td colspan="1" rowspan="1"><p style="text-align: right">€ 95</p></td></tr></tbody></table><p>Kind regards</p>',
  'tinymce':
      '<table style="border-collapse: collapse; width: 100%" border="1"><colgroup><col style="width: 33.3333%"><col style="width: 33.3333%"><col style="width: 33.3333%"></colgroup>\n<tbody>\n<tr>\n<td>Company GmbH</td>\n<td>Bank: ACME</td>\n<td>VAT: DE123</td>\n</tr>\n</tbody>\n</table>',
  'handwritten_nowrap':
      '<table width="100%" cellpadding="4"><tr><td style="width: 33%; text-align: left; font-size: 9pt">Company GmbH<br>Street 1</td><td align="center" valign="top">Bank: ACME<br>IBAN: DE00</td><td style="text-align: right">VAT: DE123</td></tr></table>',
  'three_col_footer':
      '<table role="presentation" style="width: 100%"><tbody><tr><td style="width: 33%; vertical-align: top"><p><strong>Studio Nord GmbH</strong></p><p>Hafenstr. 5, 20457 Hamburg</p></td><td style="width: 33%; vertical-align: top"><p>Sparkasse</p><p>IBAN DE00 1234</p></td><td style="width: 34%; vertical-align: top; text-align: right"><p>USt-IdNr. DE123</p></td></tr></tbody></table>',
  'merged':
      '<table border="1" style="border-collapse: collapse"><thead><tr><th colspan="2" rowspan="1"><p>Phase</p></th><th colspan="1" rowspan="1"><p>Cost</p></th></tr></thead><tbody><tr><td rowspan="2" colspan="1"><p>Concept</p></td><td colspan="1" rowspan="1"><p>Research</p></td><td colspan="1" rowspan="1"><p>500</p></td></tr><tr><td colspan="1" rowspan="1"><p>Sketches</p></td><td colspan="1" rowspan="1"><p>800</p></td></tr></tbody></table>',
  'list_in_cell':
      '<table style="min-width: 50px"><colgroup><col style="min-width: 25px"><col style="min-width: 25px"></colgroup><tbody><tr><td colspan="1" rowspan="1"><p>Included</p></td><td colspan="1" rowspan="1"><ul><li><p>Logo</p></li><li><p>Business cards</p></li></ul><p>Two rounds of changes.</p></td></tr></tbody></table>',
  'nested':
      '<table style="min-width: 50px"><tbody><tr><td colspan="1" rowspan="1"><p>Outer</p></td><td colspan="1" rowspan="1"><table style="min-width: 50px"><tbody><tr><td colspan="1" rowspan="1"><p>Inner A</p></td><td colspan="1" rowspan="1"><p>Inner B</p></td></tr></tbody></table></td></tr></tbody></table>',
  'tiptap_fresh_insert':
      '<table style="min-width: 75px"><colgroup><col style="min-width: 25px"><col style="min-width: 25px"><col style="min-width: 25px"></colgroup><tbody><tr><th><p></p></th><th><p></p></th><th><p></p></th></tr><tr><td><p></p></td><td><p></p></td><td><p></p></td></tr><tr><td><p></p></td><td><p></p></td><td><p></p></td></tr></tbody></table>',
  'nbsp_cells':
      '<table border="1"><tbody><tr><td> </td><td>Total €</td></tr><tr><td>a &amp; b</td><td>&lt;tag&gt;</td></tr></tbody></table>',
  'pre_in_cell':
      '<table><tbody><tr><td><pre><code>IBAN DE00\nBIC NOLA</code></pre></td></tr></tbody></table>',
  'adjacent_tables':
      '<p>Intro</p><table><tr><td>One</td></tr></table><table><tr><td>Two</td></tr></table><p>Outro</p>',
};
