import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/home_widgets/timer_surface_settings.dart';
import 'package:admin/data/services/home_widget_bridge.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';

/// Search keys for the settings sidebar search (see
/// `search_catalog_consistency_test`).
const kSiriShortcutsSearchKeys = <String>['siri_shortcuts_title'];

/// Whether [SiriShortcutsSection] renders: where the App Shortcuts are, the
/// iPhone from iOS 17 ([timerIntentsSupported]).
bool siriShortcutsSectionShown() => timerIntentsSupported();

/// Device Settings → Siri and Shortcuts (docs/timer-everywhere.md § Siri's
/// phrases): a few things to say, since Flutter can't show Apple's
/// `SiriTipView` and nothing else in the app says Siri knows it. The phrases
/// come from the native side in the phone's language, the one Siri listens
/// in, which can differ from the app's.
class SiriShortcutsSection extends StatefulWidget {
  const SiriShortcutsSection({super.key, this.bridge, this.shown});

  /// Injected by tests; the app's own channel otherwise.
  final HomeWidgetBridge? bridge;

  /// Injected by tests; [siriShortcutsSectionShown] otherwise.
  final bool? shown;

  @override
  State<SiriShortcutsSection> createState() => _SiriShortcutsSectionState();
}

class _SiriShortcutsSectionState extends State<SiriShortcutsSection> {
  late final bool _shown = widget.shown ?? siriShortcutsSectionShown();
  SiriPhrases _phrases = SiriPhrases.none;

  @override
  void initState() {
    super.initState();
    if (_shown) _load();
  }

  Future<void> _load() async {
    final phrases = await (widget.bridge ?? HomeWidgetBridge()).siriPhrases();
    if (mounted) setState(() => _phrases = phrases);
  }

  @override
  Widget build(BuildContext context) {
    // Always the title once shown, so a settings search that lands here finds
    // it; the phrases follow when the native side answers.
    if (!_shown) return const SizedBox.shrink();
    final ink = context.inTheme.ink2;
    final style = Theme.of(
      context,
    ).textTheme.bodyMedium?.copyWith(color: ink, height: 1.4);
    // The phone's language, which may not be the app's: its own direction,
    // and no quote marks of the app's language around it.
    final language = _phrases.language;
    final direction = language.isEmpty
        ? Directionality.of(context)
        : (Bidi.isRtlLanguage(language)
              ? TextDirection.rtl
              : TextDirection.ltr);
    return FormSection(
      title: context.tr('siri_shortcuts_title'),
      // "Ask Siri, or use these…" only over phrases to follow it.
      description: _phrases.phrases.isEmpty
          ? null
          : context.tr('siri_try_saying'),
      children: [
        for (final p in _phrases.phrases)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(
                  top: InSpacing.xs,
                  end: InSpacing.sm,
                ),
                child: Icon(Icons.mic_none_outlined, size: 18, color: ink),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Directionality(
                      textDirection: direction,
                      child: Text(p.text, style: style),
                    ),
                    // In the app's language: it is the app's note, not a
                    // phrase.
                    if (p.mayAskApp)
                      Text(
                        context.tr('siri_may_ask_app'),
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: ink),
                      ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}
