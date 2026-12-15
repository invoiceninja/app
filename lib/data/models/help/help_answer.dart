/// One answer from the user guide's help API, as the help panel renders it.
///
/// The wire shape is the guide's `GET /docs/api/v1/help/schema.json`
/// (version 1): a section of a page as **blocks** with a small inline tree.
/// The guide adds types over time, so parsing never fails on one it doesn't
/// know: an unknown block becomes [HelpUnknownBlock] (the panel shows "Read
/// on the web"), an unknown inline its `text`, else its `content`, else
/// nothing — the schema's own forward-compatibility rule.
///
/// Hand-parsed rather than `freezed`: the blocks are an open, recursive union
/// and every field is optional to a reader that must not throw.
library;

/// The page that answered.
class HelpPage {
  const HelpPage({
    required this.path,
    required this.title,
    required this.description,
    required this.kind,
    required this.url,
    this.verified,
  });

  factory HelpPage.fromJson(Map<String, Object?> json) => HelpPage(
    path: _str(json['path']),
    title: _str(json['title']),
    description: _str(json['description']),
    kind: _str(json['kind']),
    url: _str(json['url']),
    verified: json['verified'] is String ? json['verified']! as String : null,
  );

  /// Under `/docs/` (`tasks`, `invoice-design/edit-html-css`).
  final String path;
  final String title;
  final String description;

  /// `how-to`, `hub`, `reference`, … (shown nowhere; kept for the record).
  final String kind;

  /// The full page, for "Open the full guide".
  final String url;

  /// The app version the steps were checked against, or null.
  final String? verified;

  Map<String, Object?> toJson() => {
    'path': path,
    'title': title,
    'description': description,
    'kind': kind,
    'url': url,
    'verified': verified,
  };
}

/// The section of [HelpPage] that answered; null for a whole page.
class HelpSection {
  const HelpSection({required this.id, required this.title});

  final String id;
  final String title;
}

/// A related link ("Common on this screen").
class HelpLinkItem {
  const HelpLinkItem({required this.title, required this.url});

  final String title;
  final String url;
}

/// What the guide answered for a topic.
class HelpAnswer {
  const HelpAnswer({
    required this.topic,
    required this.resolved,
    required this.exact,
    required this.app,
    required this.page,
    required this.section,
    required this.blocks,
    required this.related,
  });

  /// Parses a `/docs/api/v1/help/<app>/<topic>.json` body. Throws a
  /// [FormatException] only when it is not an answer at all (no `page`).
  factory HelpAnswer.fromJson(Map<String, Object?> json) {
    final page = json['page'];
    if (page is! Map) throw const FormatException('Not a help answer');
    return HelpAnswer(
      topic: _str(json['topic']),
      resolved: _str(json['resolved']),
      exact: json['exact'] == true,
      app: _str(json['app']),
      page: HelpPage.fromJson(page.cast<String, Object?>()),
      section: _section(json['section']),
      blocks: parseHelpBlocks(json['blocks']),
      related: _related(json['related']),
    );
  }

  /// A section from the offline bundle (`sections[path#anchor]`), answering
  /// [topic] by way of [resolved].
  factory HelpAnswer.fromBundleSection(
    Map<String, Object?> json, {
    required String topic,
    required String resolved,
    required String app,
  }) {
    final page = json['page'];
    if (page is! Map) throw const FormatException('Not a bundle section');
    return HelpAnswer(
      topic: topic,
      resolved: resolved,
      exact: topic == resolved,
      app: app,
      page: HelpPage.fromJson(page.cast<String, Object?>()),
      section: _section(json['section']),
      blocks: parseHelpBlocks(json['blocks']),
      related: _related(json['related']),
    );
  }

  /// The topic the app asked for.
  final String topic;

  /// The topic that answered: the same, an alias's target, or a broader one.
  final String resolved;

  /// False when [resolved] is a broader topic than [topic]: the panel says
  /// there is no article for this exact screen yet.
  final bool exact;

  final String app;
  final HelpPage page;
  final HelpSection? section;
  final List<HelpBlock> blocks;
  final List<HelpLinkItem> related;

  /// The `page` of a Yes / No answer: `<path>#<section id>`.
  String get feedbackPage =>
      section == null ? page.path : '${page.path}#${section!.id}';
}

/// One hit from the guide's search.
class HelpSearchHit {
  const HelpSearchHit({
    required this.title,
    required this.heading,
    required this.url,
    required this.snippet,
  });

  /// The page's title.
  final String title;

  /// The section's heading, or empty for the page itself.
  final String heading;

  /// Absolute.
  final String url;

  /// Plain text (the guide marks matches with HTML; the client strips it).
  final String snippet;
}

// ── Blocks ─────────────────────────────────────────────────────────────────

sealed class HelpBlock {
  const HelpBlock();
}

class HelpHeading extends HelpBlock {
  const HelpHeading({
    required this.level,
    required this.id,
    required this.text,
  });

  final int level;
  final String id;
  final String text;
}

class HelpParagraph extends HelpBlock {
  const HelpParagraph(this.content);

  final List<HelpInline> content;
}

/// Numbered steps.
class HelpSteps extends HelpBlock {
  const HelpSteps(this.items);

  final List<List<HelpInline>> items;
}

class HelpList extends HelpBlock {
  const HelpList({required this.ordered, required this.items});

  final bool ordered;
  final List<List<HelpInline>> items;
}

/// `tip`, `note`, `warning`, `under-the-hood` or `only-in-new-app`.
class HelpCallout extends HelpBlock {
  const HelpCallout({
    required this.kind,
    required this.title,
    required this.blocks,
  });

  final String kind;
  final String? title;
  final List<HelpBlock> blocks;
}

/// Blocks that apply only to `hosted` or `self-hosted`.
class HelpEdition extends HelpBlock {
  const HelpEdition({required this.edition, required this.blocks});

  final String edition;
  final List<HelpBlock> blocks;
}

class HelpCodeBlock extends HelpBlock {
  const HelpCodeBlock(this.text);

  final String text;
}

/// A screenshot: shown as its caption with a link, never as an image.
class HelpShot extends HelpBlock {
  const HelpShot({
    required this.name,
    required this.caption,
    required this.alt,
    required this.url,
  });

  final String name;
  final String? caption;
  final String? alt;
  final String url;
}

/// "Open this screen": the app's own [route], with a [url] that opens it.
class HelpOpen extends HelpBlock {
  const HelpOpen({required this.route, required this.url});

  final String route;
  final String? url;
}

/// A part of the page that only the web can show.
class HelpWeb extends HelpBlock {
  const HelpWeb(this.url);

  final String url;
}

/// A block type this build doesn't know: "Read on the web".
class HelpUnknownBlock extends HelpBlock {
  const HelpUnknownBlock(this.type);

  final String type;
}

// ── Inline ─────────────────────────────────────────────────────────────────

sealed class HelpInline {
  const HelpInline();
}

class HelpText extends HelpInline {
  const HelpText(this.text);

  final String text;
}

class HelpStrong extends HelpInline {
  const HelpStrong(this.content);

  final List<HelpInline> content;
}

class HelpEm extends HelpInline {
  const HelpEm(this.content);

  final List<HelpInline> content;
}

class HelpInlineCode extends HelpInline {
  const HelpInlineCode(this.text);

  final String text;
}

/// A key to press, drawn as a cap.
class HelpKbd extends HelpInline {
  const HelpKbd(this.text);

  final String text;
}

/// A menu path (`Settings › Tasks`).
class HelpPath extends HelpInline {
  const HelpPath(this.parts);

  final List<String> parts;
}

class HelpLink extends HelpInline {
  const HelpLink({required this.url, required this.content});

  final String url;
  final List<HelpInline> content;
}

/// A control's label: [key] is its translation key, so the app shows its own
/// (translated, Custom-Labelled) label; [text] is the guide's English.
class HelpUi extends HelpInline {
  const HelpUi({required this.key, required this.text});

  final String key;
  final String text;
}

// ── Parsing ────────────────────────────────────────────────────────────────

String _str(Object? v) => v is String ? v : (v == null ? '' : '$v');

HelpSection? _section(Object? v) {
  if (v is! Map) return null;
  final id = v['id'];
  if (id is! String) return null;
  return HelpSection(id: id, title: _str(v['title']));
}

List<HelpLinkItem> _related(Object? v) => [
  if (v is List)
    for (final r in v)
      if (r is Map && r['url'] is String)
        HelpLinkItem(title: _str(r['title']), url: r['url'] as String),
];

/// Parses a `blocks` array; never throws.
List<HelpBlock> parseHelpBlocks(Object? raw) => [
  if (raw is List)
    for (final b in raw)
      if (b is Map) _block(b.cast<String, Object?>()),
];

HelpBlock _block(Map<String, Object?> b) {
  final type = _str(b['type']);
  switch (type) {
    case 'heading':
      return HelpHeading(
        level: b['level'] is int ? b['level']! as int : 2,
        id: _str(b['id']),
        text: _str(b['text']),
      );
    case 'paragraph':
      return HelpParagraph(parseHelpInline(b['content']));
    case 'steps':
      return HelpSteps(_items(b['items']));
    case 'list':
      return HelpList(ordered: b['ordered'] == true, items: _items(b['items']));
    case 'callout':
      return HelpCallout(
        kind: _str(b['kind']),
        title: b['title'] is String ? b['title']! as String : null,
        blocks: parseHelpBlocks(b['blocks']),
      );
    case 'edition':
      return HelpEdition(
        edition: _str(b['edition']),
        blocks: parseHelpBlocks(b['blocks']),
      );
    case 'code':
      return HelpCodeBlock(_str(b['text']));
    case 'shot':
      return HelpShot(
        name: _str(b['name']),
        caption: b['caption'] is String ? b['caption']! as String : null,
        alt: b['alt'] is String ? b['alt']! as String : null,
        url: _str(b['url']),
      );
    case 'open':
      return HelpOpen(
        route: _str(b['route']),
        url: b['url'] is String ? b['url']! as String : null,
      );
    case 'web':
      return HelpWeb(_str(b['url']));
    default:
      return HelpUnknownBlock(type);
  }
}

List<List<HelpInline>> _items(Object? raw) => [
  if (raw is List)
    for (final item in raw) parseHelpInline(item),
];

/// Parses an inline array; never throws. An unknown type is its `text`, else
/// its `content`, else nothing.
List<HelpInline> parseHelpInline(Object? raw) {
  final out = <HelpInline>[];
  if (raw is! List) return out;
  for (final n in raw) {
    if (n is! Map) continue;
    final type = _str(n['type']);
    switch (type) {
      case 'text':
        out.add(HelpText(_str(n['text'])));
      case 'strong':
        out.add(HelpStrong(parseHelpInline(n['content'])));
      case 'em':
        out.add(HelpEm(parseHelpInline(n['content'])));
      case 'code':
        out.add(HelpInlineCode(_str(n['text'])));
      case 'kbd':
        out.add(HelpKbd(_str(n['text'])));
      case 'path':
        out.add(
          HelpPath([
            if (n['parts'] is List)
              for (final p in n['parts']! as List) _str(p),
          ]),
        );
      case 'link':
        out.add(
          HelpLink(url: _str(n['url']), content: parseHelpInline(n['content'])),
        );
      case 'ui':
        out.add(HelpUi(key: _str(n['key']), text: _str(n['text'])));
      default:
        if (n['text'] is String) {
          out.add(HelpText(n['text']! as String));
        } else if (n['content'] is List) {
          out.addAll(parseHelpInline(n['content']));
        }
    }
  }
  return out;
}

/// Every word of [inline], flattened (a screen reader's label, a test).
String helpInlinePlainText(List<HelpInline> inline) {
  final b = StringBuffer();
  for (final n in inline) {
    switch (n) {
      case HelpText(:final text) ||
          HelpInlineCode(:final text) ||
          HelpKbd(:final text) ||
          HelpUi(:final text):
        b.write(text);
      case HelpStrong(:final content) ||
          HelpEm(:final content) ||
          HelpLink(:final content):
        b.write(helpInlinePlainText(content));
      case HelpPath(:final parts):
        b.write(parts.join(' › '));
    }
  }
  return b.toString();
}
