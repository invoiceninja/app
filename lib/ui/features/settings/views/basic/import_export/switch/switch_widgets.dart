import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/switch_import/switch_import.dart';
import 'package:admin/l10n/localization.dart';

/// The route of the "Switch to Invoice Ninja" source picker.
const String kSwitchRoute = '/settings/import_export/switch';

/// The route of [source]'s own step.
String switchSourceRoute(SwitchSource source) => '$kSwitchRoute/${source.slug}';

/// Xero comes in through the server's generic CSV import with a proposed
/// column map. Until that has been run end to end against a real server its
/// tile is left off the picker, its route opens the picker, and a Xero file
/// is pointed to Another app.
const bool kSwitchXeroReady = false;

/// Whether [source] is offered in this flow.
bool switchSourceLive(SwitchSource source) =>
    kSwitchXeroReady || source != SwitchSource.xero;

/// The note saying how [source] comes over and what does not, on its tile
/// and over its export steps.
String switchSourceNoteKey(SwitchSource source) => switch (source) {
  SwitchSource.quickbooks => 'switch_quickbooks_note',
  SwitchSource.freshbooks => 'switch_freshbooks_tile_note',
  SwitchSource.xero => 'switch_xero_tile_note',
  SwitchSource.wave => 'switch_wave_note',
  SwitchSource.other => 'switch_another_app_body',
};

/// Who may import: the server's `ImportRequest` authorizes admins only (an
/// owner is one), so the flow is hidden from anyone else.
bool maySwitchImport({required bool isAdmin, required bool isOwner}) =>
    isAdmin || isOwner;

/// [text] with its first character in upper case when it is a lower-case
/// letter: a translated file kind ("export de clients FreshBooks") reads
/// mid-sentence in lower case, but here it starts a line. A capital, a digit
/// and a script without case are left as they are.
String capitalizeFirstLetter(String text) {
  if (text.isEmpty) return text;
  final first = String.fromCharCode(text.runes.first);
  final upper = first.toUpperCase();
  if (upper == first) return text;
  return upper + text.substring(first.length);
}

/// A product's mark: its initials on a neutral tile (no brand colours, which
/// would be colour constants outside `InTheme`).
class SwitchBrandMark extends StatelessWidget {
  const SwitchBrandMark(this.source, {super.key, this.size = 40});

  final SwitchSource source;
  final double size;

  String get _initials => switch (source) {
    SwitchSource.quickbooks => 'qb',
    SwitchSource.freshbooks => 'F',
    SwitchSource.xero => 'x',
    SwitchSource.wave => 'W',
    SwitchSource.other => 'CSV',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: tokens.surfaceAlt,
          borderRadius: BorderRadius.circular(InRadii.r2),
          border: Border.all(color: tokens.border),
        ),
        child: FittedBox(
          child: Padding(
            padding: const EdgeInsets.all(InSpacing.xs),
            child: Text(
              _initials,
              style: TextStyle(
                color: tokens.ink,
                fontWeight: FontWeight.w700,
                fontSize: size * 0.4,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The flow's steps as segments: Source, Your files, Check, Import. On a
/// narrow pane the labels give way to "Step 2 of 4 · Your files".
class SwitchStepBar extends StatelessWidget {
  const SwitchStepBar({super.key, required this.current});

  /// Zero-based: 0 Source, 1 Your files, 2 Check, 3 Import.
  final int current;

  static const _labels = [
    'switch_step_source',
    'switch_step_files',
    'switch_step_check',
    'import',
  ];

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 560;
        Widget segment(int i) => Container(
          height: 4,
          decoration: BoxDecoration(
            color: i <= current ? tokens.accent : tokens.border,
            borderRadius: BorderRadius.circular(InRadii.r0),
          ),
        );
        return Semantics(
          label: context.tr('switch_step_of', {
            'step': '${current + 1}',
            'count': '${_labels.length}',
            'name': context.tr(_labels[current]),
          }),
          container: true,
          child: ExcludeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < _labels.length; i++) ...[
                      if (i > 0) const SizedBox(width: InSpacing.xs),
                      Expanded(child: segment(i)),
                    ],
                  ],
                ),
                const SizedBox(height: InSpacing.sm),
                if (wide)
                  Row(
                    children: [
                      for (var i = 0; i < _labels.length; i++) ...[
                        if (i > 0) const SizedBox(width: InSpacing.xs),
                        Expanded(
                          child: Text(
                            context.tr(_labels[i]),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: i == current ? tokens.ink : tokens.ink3,
                              fontWeight: i == current
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ],
                  )
                else
                  Text(
                    context.tr('switch_step_of', {
                      'step': '${current + 1}',
                      'count': '${_labels.length}',
                      'name': context.tr(_labels[current]),
                    }),
                    style: TextStyle(fontSize: 13, color: tokens.ink2),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A quiet line with a leading icon: an info note, or a [warning].
class SwitchNote extends StatelessWidget {
  const SwitchNote({
    super.key,
    required this.text,
    this.icon = Icons.info_outline,
    this.warning = false,
    this.trailing,
  });

  final String text;
  final IconData icon;
  final bool warning;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(top: 1),
          child: Icon(
            warning ? Icons.warning_amber_rounded : icon,
            size: 18,
            color: warning ? tokens.warning : tokens.ink3,
          ),
        ),
        const SizedBox(width: InSpacing.sm),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 13,
              color: warning ? tokens.ink : tokens.ink2,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
    final body = trailing == null
        ? row
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row,
              const SizedBox(height: InSpacing.sm),
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 26),
                child: trailing,
              ),
            ],
          );
    if (!warning) return body;
    return Container(
      padding: const EdgeInsets.all(InSpacing.sm + InSpacing.xs),
      decoration: BoxDecoration(
        color: tokens.warningSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: body,
    );
  }
}

/// A heading inside a card, read as a section heading.
class SwitchHeading extends StatelessWidget {
  const SwitchHeading(this.text, {super.key, this.level = 2});

  final String text;
  final int level;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      headingLevel: level,
      child: Text(
        text,
        style: TextStyle(
          fontSize: level <= 2 ? 18 : 15,
          fontWeight: FontWeight.w600,
          color: context.inTheme.ink,
        ),
      ),
    );
  }
}

/// The plain bordered card the flow's bodies sit in.
class SwitchCard extends StatelessWidget {
  const SwitchCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      padding: padding ?? EdgeInsets.all(InSpacing.lg(context)),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(InRadii.r3),
        border: Border.all(color: tokens.border),
      ),
      child: child,
    );
  }
}

/// A small spinner for a busy button.
class SwitchButtonSpinner extends StatelessWidget {
  const SwitchButtonSpinner({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox(
    width: 16,
    height: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}
