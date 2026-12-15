import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';

/// What a help block does when a link in it is tapped: open [url] (in the
/// browser, or, for an `open` block's [route], in the app).
typedef HelpLinkHandler = void Function(String url, {String? route});

/// Renders the guide's blocks (`HelpBlock`) in the panel.
///
/// The guide's schema promises old app builds never break on new types: an
/// unknown block is a "Read on the web" link to the page, an unknown inline
/// its text (already folded in by the parser). A screenshot is its caption
/// with a link, never an image (the panel stays text-only, and so does the
/// offline copy).
class HelpBlocks extends StatelessWidget {
  const HelpBlocks({
    super.key,
    required this.blocks,
    required this.pageUrl,
    required this.onLink,
    required this.hosted,
    this.skipLeadingHeading,
  });

  final List<HelpBlock> blocks;

  /// The full page, for "Read on the web".
  final String pageUrl;
  final HelpLinkHandler onLink;

  /// Shows a `hosted` edition block, else a `self-hosted` one.
  final bool hosted;

  /// A first heading with this id is left out: the panel already shows the
  /// section's title above the blocks.
  final String? skipLeadingHeading;

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    for (var i = 0; i < blocks.length; i++) {
      final block = blocks[i];
      if (i == 0 &&
          block is HelpHeading &&
          skipLeadingHeading != null &&
          block.id == skipLeadingHeading) {
        continue;
      }
      final widget = _block(context, block);
      if (widget != null) children.add(widget);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget? _block(BuildContext context, HelpBlock block) {
    final theme = context.inTheme;
    final body = TextStyle(color: theme.ink2, fontSize: 13, height: 1.5);
    switch (block) {
      case HelpHeading(:final level, :final text):
        return Padding(
          padding: const EdgeInsetsDirectional.only(top: 14, bottom: 6),
          child: Semantics(
            header: true,
            headingLevel: 2,
            child: Text(
              text,
              style: TextStyle(
                color: theme.ink,
                fontSize: level <= 2 ? 16 : 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      case HelpParagraph(:final content):
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: HelpInlineText(content: content, style: body, onLink: onLink),
        );
      case HelpSteps(:final items):
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++)
                _Step(
                  number: i + 1,
                  child: HelpInlineText(
                    content: items[i],
                    style: body.copyWith(fontSize: 12.5, height: 1.45),
                    onLink: onLink,
                  ),
                ),
            ],
          ),
        );
      case HelpList(:final ordered, :final items):
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < items.length; i++)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        width: 18,
                        child: Text(ordered ? '${i + 1}.' : '•', style: body),
                      ),
                      Expanded(
                        child: HelpInlineText(
                          content: items[i],
                          style: body,
                          onLink: onLink,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      case HelpCallout(:final kind, :final title, :final blocks):
        final warning = kind == 'warning';
        return Container(
          margin: const EdgeInsetsDirectional.only(bottom: 10),
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 12, 2),
          decoration: BoxDecoration(
            color: warning ? theme.warningSoft : theme.surfaceAlt,
            borderRadius: BorderRadius.circular(InRadii.r2),
            border: BorderDirectional(
              start: BorderSide(
                color: warning ? theme.warning : theme.accent,
                width: 3,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null && title.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(bottom: 4),
                  child: Text(
                    title,
                    style: TextStyle(
                      color: theme.ink,
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                  ),
                ),
              HelpBlocks(
                blocks: blocks,
                pageUrl: pageUrl,
                onLink: onLink,
                hosted: hosted,
              ),
            ],
          ),
        );
      case HelpEdition(:final edition, :final blocks):
        final applies = hosted ? edition == 'hosted' : edition != 'hosted';
        if (!applies) return null;
        return HelpBlocks(
          blocks: blocks,
          pageUrl: pageUrl,
          onLink: onLink,
          hosted: hosted,
        );
      case HelpCodeBlock(:final text):
        return Container(
          margin: const EdgeInsetsDirectional.only(bottom: 10),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.surfaceAlt,
            borderRadius: BorderRadius.circular(InRadii.r1),
            border: Border.all(color: theme.border),
          ),
          // Code reads left to right in every language.
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Text(
                text,
                style: TextStyle(
                  color: theme.ink,
                  fontFamily: kMonoFontFamily,
                  fontSize: 12,
                ),
              ),
            ),
          ),
        );
      case HelpShot(:final caption, :final alt, :final url):
        final words = (caption?.isNotEmpty ?? false) ? caption! : (alt ?? '');
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: _LinkRow(
            icon: Icons.image_outlined,
            label: words.isEmpty ? context.tr('read_on_the_web') : words,
            onTap: () => onLink(url),
          ),
        );
      case HelpOpen(:final route, :final url):
        if (route.isEmpty && url == null) return null;
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: _LinkRow(
            icon: Icons.open_in_new,
            label: context.tr('help_open_this_screen'),
            onTap: () => onLink(url ?? '', route: route),
          ),
        );
      case HelpWeb(:final url):
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: _LinkRow(
            icon: Icons.public,
            label: context.tr('read_on_the_web'),
            onTap: () => onLink(url.isEmpty ? pageUrl : url),
          ),
        );
      case HelpUnknownBlock():
        return Padding(
          padding: const EdgeInsetsDirectional.only(bottom: 10),
          child: _LinkRow(
            icon: Icons.public,
            label: context.tr('read_on_the_web'),
            onTap: () => onLink(pageUrl),
          ),
        );
    }
  }
}

/// A numbered step: the number in a small rounded box, as the mockup draws.
class _Step extends StatelessWidget {
  const _Step({required this.number, required this.child});

  final int number;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsetsDirectional.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.surfaceAlt,
              borderRadius: BorderRadius.circular(InRadii.r1),
              border: Border.all(color: theme.border),
            ),
            child: Text(
              '$number',
              style: TextStyle(
                color: theme.ink,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: const EdgeInsetsDirectional.only(top: 1),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Semantics(
      link: true,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(InRadii.r1),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 16, color: theme.accentInk),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: theme.accentInk,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A run of the guide's inline nodes as one paragraph: bold controls (named
/// in this app's own words when the guide gives a key), key caps, menu paths
/// and links.
class HelpInlineText extends StatefulWidget {
  const HelpInlineText({
    super.key,
    required this.content,
    required this.style,
    required this.onLink,
  });

  final List<HelpInline> content;
  final TextStyle style;
  final HelpLinkHandler onLink;

  @override
  State<HelpInlineText> createState() => _HelpInlineTextState();
}

class _HelpInlineTextState extends State<HelpInlineText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    return Text.rich(
      TextSpan(children: _spans(context, widget.content, widget.style)),
      style: widget.style,
    );
  }

  List<InlineSpan> _spans(
    BuildContext context,
    List<HelpInline> nodes,
    TextStyle style,
  ) {
    final theme = context.inTheme;
    final strong = style.copyWith(
      color: theme.ink,
      fontWeight: FontWeight.w700,
    );
    final spans = <InlineSpan>[];
    for (final n in nodes) {
      switch (n) {
        case HelpText(:final text):
          spans.add(TextSpan(text: text));
        case HelpStrong(:final content):
          spans.add(
            TextSpan(children: _spans(context, content, strong), style: strong),
          );
        case HelpEm(:final content):
          final em = style.copyWith(fontStyle: FontStyle.italic);
          spans.add(
            TextSpan(children: _spans(context, content, em), style: em),
          );
        case HelpInlineCode(:final text):
          spans.add(
            TextSpan(
              text: text,
              style: style.copyWith(
                fontFamily: kMonoFontFamily,
                fontSize: (style.fontSize ?? 13) - 1,
                color: theme.ink,
                backgroundColor: theme.surfaceAlt,
              ),
            ),
          );
        case HelpKbd(:final text):
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: KeyCap(label: text, dense: true),
            ),
          );
        case HelpPath(:final parts):
          spans.add(TextSpan(text: parts.join(' › '), style: strong));
        case HelpUi(:final key, :final text):
          // The control in this app's words (translated, Custom Labels);
          // the guide's English when the key is not one of ours.
          final own = key.isEmpty ? key : context.tr(key);
          spans.add(
            TextSpan(
              text: own.isEmpty || own == key ? text : own,
              style: strong,
            ),
          );
        case HelpLink(:final url, :final content):
          final recognizer = TapGestureRecognizer()
            ..onTap = () => widget.onLink(url);
          _recognizers.add(recognizer);
          final link = style.copyWith(
            color: theme.accentInk,
            fontWeight: FontWeight.w600,
          );
          spans.add(
            TextSpan(
              children: _spans(context, content, link),
              style: link,
              recognizer: recognizer,
              mouseCursor: SystemMouseCursors.click,
            ),
          );
      }
    }
    return spans;
  }
}
