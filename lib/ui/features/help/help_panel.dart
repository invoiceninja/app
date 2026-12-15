import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/help_panel_controller.dart';
import 'package:admin/data/models/help/help_answer.dart';
import 'package:admin/data/repositories/help_repository.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/in_scrollbar.dart';
import 'package:admin/ui/features/help/guide_look.dart';
import 'package:admin/ui/features/help/help_blocks.dart';

/// Stable keys for the panel's parts (tests, the guide's screenshots).
abstract final class HelpPanelKeys {
  static const panel = ValueKey('help_panel');
  static const close = ValueKey('help_panel_close');
  static const back = ValueKey('help_panel_back');
  static const search = ValueKey('help_panel_search');
  static const openGuide = ValueKey('help_panel_open_guide');
  static const helpfulYes = ValueKey('help_panel_helpful_yes');
  static const helpfulNo = ValueKey('help_panel_helpful_no');
  static const notExact = ValueKey('help_panel_not_exact');
}

/// The help panel: the guide's answer for the screen's topic, "Common on this
/// screen", a search, "Open the full guide" and "Was this helpful?". The same
/// widget docks at a wide window's end edge and fills a phone's sheet
/// (`mockups/help.html`).
class HelpPanel extends StatefulWidget {
  const HelpPanel({
    super.key,
    required this.controller,
    required this.onClose,
    this.sheet = false,
    this.offlineReady,
  });

  final HelpPanelController controller;
  final VoidCallback onClose;

  /// In a phone's bottom sheet: a grab handle, no title row.
  final bool sheet;

  /// Whether the offline copy is stored, for the footer's "Saved for
  /// offline". Null hides it.
  final ValueListenable<bool>? offlineReady;

  @override
  State<HelpPanel> createState() => _HelpPanelState();
}

class _HelpPanelState extends State<HelpPanel> {
  late final TextEditingController _search = TextEditingController(
    text: widget.controller.query,
  );
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
  }

  @override
  void didUpdateWidget(HelpPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onController);
      widget.controller.addListener(_onController);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  String? _lastTopic;

  void _onController() {
    // The box follows a search cleared from the controller (back, a new topic).
    if (_search.text != widget.controller.query) {
      _search.text = widget.controller.query;
    }
    final topic = widget.controller.topic;
    if (topic != _lastTopic) {
      _lastTopic = topic;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _onSearchChanged(String words) {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(widget.controller.search(words)),
    );
  }

  /// Opens a link from the guide: an `open` block's route in the app, a page
  /// of the guide in the browser with the reader's look.
  void _openLink(String url, {String? route}) {
    if (route != null && route.isNotEmpty) {
      // The guide names the app's own route, with or without its slash.
      final path = route.startsWith('/') ? route : '/$route';
      final router = GoRouter.maybeOf(context);
      if (router != null &&
          !router.configuration.findMatch(Uri.parse(path)).isError) {
        if (widget.sheet) widget.onClose();
        router.go(path);
        return;
      }
    }
    // An app link (`invoiceninja://…`) is not a page to open in a browser.
    if (!url.startsWith('http')) return;
    if (url.isEmpty) return;
    unawaited(
      openExternalUrl(context, withGuideLook(url, guideLookOf(context))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Material(
      key: HelpPanelKeys.panel,
      color: theme.surface,
      child: ListenableBuilder(
        listenable: widget.controller,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            Divider(height: 1, color: theme.border),
            Expanded(child: _body(context)),
            if (!widget.sheet) _footer(context),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final theme = context.inTheme;
    final c = widget.controller;
    final field = TextField(
      key: HelpPanelKeys.search,
      controller: _search,
      onChanged: _onSearchChanged,
      onSubmitted: (words) {
        _debounce?.cancel();
        unawaited(c.search(words));
      },
      textInputAction: TextInputAction.search,
      keyboardType: TextInputType.text,
      autocorrect: false,
      style: TextStyle(color: theme.ink, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        hintText: context.tr('search_help'),
        prefixIcon: Icon(Icons.search, size: 18, color: theme.ink3),
        prefixIconConstraints: const BoxConstraints(minWidth: 36),
        filled: true,
        fillColor: theme.surfaceAlt,
        contentPadding: const EdgeInsetsDirectional.symmetric(
          horizontal: 10,
          vertical: 9,
        ),
        border: InFieldOutlineBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
          borderSide: BorderSide(color: theme.border),
        ),
        enabledBorder: InFieldOutlineBorder(
          borderRadius: BorderRadius.circular(InRadii.r2),
          borderSide: BorderSide(color: theme.border),
        ),
      ),
    );
    if (widget.sheet) {
      return Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 18, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 5,
                margin: const EdgeInsetsDirectional.only(bottom: 10),
                decoration: BoxDecoration(
                  color: theme.border,
                  borderRadius: BorderRadius.circular(InRadii.r0),
                ),
              ),
            ),
            Row(
              children: [
                if (c.canGoBack)
                  IconButton(
                    key: HelpPanelKeys.back,
                    tooltip: context.tr('back'),
                    icon: const Icon(Icons.arrow_back, size: 20),
                    onPressed: c.back,
                  ),
                Expanded(child: field),
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (c.canGoBack)
                IconButton(
                  key: HelpPanelKeys.back,
                  tooltip: context.tr('back'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.chevron_left, color: theme.ink3),
                  onPressed: c.back,
                ),
              Expanded(
                child: Semantics(
                  header: true,
                  headingLevel: 1,
                  child: Text(
                    context.tr('help'),
                    style: TextStyle(
                      color: theme.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              IconButton(
                key: HelpPanelKeys.close,
                tooltip: context.tr('close'),
                icon: Icon(Icons.close, size: 18, color: theme.ink3),
                onPressed: widget.onClose,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 6, end: 8),
            child: field,
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final c = widget.controller;
    final pad = widget.sheet
        ? const EdgeInsetsDirectional.fromSTEB(18, 4, 18, 18)
        : const EdgeInsetsDirectional.fromSTEB(16, 14, 16, 16);
    final Widget content;
    if (c.hits != null || c.searching) {
      content = _results(context);
    } else {
      content = switch (c.lookup) {
        null => const _Loading(),
        HelpFound(:final answer) => _answer(context, answer),
        HelpNotFound() => _Message(
          text: context.tr('no_article_for_this_screen'),
          action: null,
        ),
        HelpUnavailable() => _Message(
          text: context.tr('help_unavailable'),
          action: TextButton(
            onPressed: c.retry,
            child: Text(context.tr('retry')),
          ),
        ),
      };
    }
    return InScrollbar(
      controller: _scroll,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: pad,
        child: content,
      ),
    );
  }

  Widget _answer(BuildContext context, HelpAnswer answer) {
    final theme = context.inTheme;
    final c = widget.controller;
    final title = answer.section?.title.isNotEmpty ?? false
        ? answer.section!.title
        : answer.page.title;
    final feedbackPage = answer.feedbackPage;
    final given = c.feedbackFor(feedbackPage);
    final look = guideLookOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!answer.exact)
          Container(
            key: HelpPanelKeys.notExact,
            margin: const EdgeInsetsDirectional.only(bottom: 12),
            padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: theme.surfaceAlt,
              borderRadius: BorderRadius.circular(InRadii.r1),
              border: Border.all(color: theme.border),
            ),
            child: Row(
              children: [
                Icon(Icons.info_outline, size: 16, color: theme.ink3),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('no_article_for_this_screen'),
                    style: TextStyle(color: theme.ink2, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Text(
          '${context.tr('user_guide')} › ${answer.page.title}',
          style: TextStyle(color: theme.ink3, fontSize: 11.5),
        ),
        const SizedBox(height: 4),
        // The guide is written in English: its words read left to right
        // whatever the app's language (the panel's own chrome follows it).
        Directionality(
          textDirection: TextDirection.ltr,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                headingLevel: 2,
                child: Text(
                  title,
                  style: TextStyle(
                    color: theme.ink,
                    fontSize: widget.sheet ? 21 : 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              HelpBlocks(
                blocks: answer.blocks,
                pageUrl: answer.page.url,
                onLink: _openLink,
                hosted: look.hosted,
                skipLeadingHeading: answer.section?.id,
              ),
            ],
          ),
        ),
        if (answer.related.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(top: 8, bottom: 6),
            child: Semantics(
              header: true,
              headingLevel: 2,
              child: Text(
                context.tr('common_on_this_screen'),
                style: TextStyle(
                  color: theme.ink,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          // The guide's titles, in its own direction (above).
          Directionality(
            textDirection: TextDirection.ltr,
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final r in answer.related)
                  _Chip(label: r.title, onTap: () => _openLink(r.url)),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        _Helpful(
          given: given,
          onAnswer: (yes) =>
              unawaited(c.sendFeedback(page: feedbackPage, helpful: yes)),
        ),
        if (widget.sheet) ...[
          const SizedBox(height: 14),
          _OpenGuideLink(onTap: () => _openLink(answer.page.url)),
        ],
      ],
    );
  }

  Widget _results(BuildContext context) {
    final theme = context.inTheme;
    final c = widget.controller;
    if (c.searching && c.hits == null) return const _Loading();
    final hits = c.hits ?? const <HelpSearchHit>[];
    if (c.searchFailed) {
      return _Message(text: context.tr('help_unavailable'), action: null);
    }
    if (hits.isEmpty) {
      return _Message(text: context.tr('no_results'), action: null);
    }
    // The guide's own words: left to right, as in the answer.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final hit in hits)
            InkWell(
              borderRadius: BorderRadius.circular(InRadii.r1),
              onTap: () => _openLink(hit.url),
              child: Padding(
                padding: const EdgeInsetsDirectional.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      hit.heading.isEmpty
                          ? hit.title
                          : '${hit.title} › ${hit.heading}',
                      style: TextStyle(
                        color: theme.accentInk,
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                      ),
                    ),
                    if (hit.snippet.isNotEmpty)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(top: 2),
                        child: Text(
                          hit.snippet,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: theme.ink2, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final theme = context.inTheme;
    final answer = switch (widget.controller.lookup) {
      HelpFound(:final answer) => answer,
      _ => null,
    };
    final ready = widget.offlineReady;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.border)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: ready == null
                  ? const SizedBox.shrink()
                  : ValueListenableBuilder<bool>(
                      valueListenable: ready,
                      builder: (context, saved, _) => Text(
                        [
                          if (saved) context.tr('saved_for_offline'),
                          if (answer?.page.verified case final v?) v,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: theme.ink3, fontSize: 12),
                      ),
                    ),
            ),
            if (answer != null)
              _OpenGuideLink(onTap: () => _openLink(answer.page.url)),
          ],
        ),
      ),
    );
  }
}

class _OpenGuideLink extends StatelessWidget {
  const _OpenGuideLink({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        key: HelpPanelKeys.openGuide,
        style: TextButton.styleFrom(
          foregroundColor: theme.accentInk,
          minimumSize: const Size(64, 36),
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 6),
        ),
        onPressed: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.tr('open_full_guide'),
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.north_east, size: 14),
          ],
        ),
      ),
    );
  }
}

/// A related link, as a soft accent chip.
class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Semantics(
      link: true,
      child: Material(
        color: theme.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r1),
        child: InkWell(
          borderRadius: BorderRadius.circular(InRadii.r1),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 9,
              vertical: 5,
            ),
            child: Text(
              label,
              style: TextStyle(
                color: theme.accentInk,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Helpful extends StatelessWidget {
  const _Helpful({required this.given, required this.onAnswer});

  final bool? given;
  final ValueChanged<bool> onAnswer;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final style = TextStyle(color: theme.ink2, fontSize: 12.5);
    if (given != null) {
      return Text(context.tr('thanks_for_your_feedback'), style: style);
    }
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        Text(context.tr('was_this_helpful'), style: style),
        OutlinedButton(
          key: HelpPanelKeys.helpfulYes,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 32)),
          onPressed: () => onAnswer(true),
          child: Text(context.tr('yes')),
        ),
        OutlinedButton(
          key: HelpPanelKeys.helpfulNo,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 32)),
          onPressed: () => onAnswer(false),
          child: Text(context.tr('no')),
        ),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 40),
    child: Center(
      child: SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _Message extends StatelessWidget {
  const _Message({required this.text, required this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Column(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.ink2, fontSize: 13),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// Reads the controller from the tree, for the entry points.
HelpPanelController? helpPanelOf(BuildContext context) =>
    context.read<HelpPanelController?>();
