import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/assistant_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/feature_trials.dart';
import 'package:admin/app/hang_watchdog.dart';
import 'package:admin/app/review_prompt_controller.dart';
import 'package:admin/app/screenshot_window_controller.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/domain/assistant/assistant_availability.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/domain/terminal/terminal_eligibility.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/review_prompt/review_prompt_host.dart';
import 'package:admin/ui/features/settings/views/advanced/debug_panel_window_controls.dart';
import 'package:admin/ui/features/settings/widgets/card_reader_section.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// The Debug Panel's Options tab: everything the panel can switch or do, one
/// labelled row each, in cards — a row is as easy to hit and to read on a phone
/// as with a mouse, where a strip of bare icons was neither. Two columns where
/// the band has room.
class DebugOptionsTab extends StatelessWidget {
  const DebugOptionsTab({
    super.key,
    required this.windowController,
    required this.onScreenshot,
    this.forceRtl,
    this.simulateFold,
    this.trials,
    this.assistant,
  });

  final ScreenshotWindowController windowController;
  final VoidCallback onScreenshot;
  final ValueNotifier<bool>? forceRtl;
  final ValueNotifier<bool>? simulateFold;
  final FeatureTrials? trials;
  final AssistantController? assistant;

  /// From this width the cards sit in two columns.
  static const double _twoColumnWidth = 840;

  @override
  Widget build(BuildContext context) {
    // Stripe's simulated card reader (docs/in-person-payments.md), in every
    // build so a Play or TestFlight build can be tested without a card; the
    // controller honours it only on a test-mode gateway.
    final terminal = cardReaderSectionShown()
        ? context.read<Services?>()?.terminal
        : null;
    final gallery = context.read<GalleryRepository?>();
    return ListenableBuilder(
      listenable: Listenable.merge([
        windowController,
        forceRtl,
        simulateFold,
        trials?.assistant,
        trials?.gallery,
        assistant,
        gallery?.available,
        terminal,
      ]),
      builder: (context, _) {
        final trials = this.trials;
        final assistant = this.assistant;
        // Only where the server has them: anywhere else these switches would
        // do nothing.
        final newFeatures =
            trials != null &&
                assistant != null &&
                assistant.serverKnowsAssistant
            ? _newFeatures(context, trials, assistant, gallery)
            : const <Widget>[];
        final testing = <Widget>[
          if (terminal != null)
            SettingRow.toggle(
              // Never the Material contactless icon on iOS (App Review 5.5).
              icon: Icon(
                isIPhonePlatform()
                    ? Icons.point_of_sale_outlined
                    : Icons.contactless_outlined,
              ),
              title: context.tr('simulated_card_reader'),
              subtitle: context.tr(
                isIPhonePlatform()
                    ? 'trial_card_reader_help_iphone'
                    : 'trial_card_reader_help',
              ),
              value: terminal.simulated,
              onChanged: (on) => terminal.simulated = on,
            ),
          if (forceRtl case final rtl?)
            SettingRow.toggle(
              icon: const Icon(Icons.format_textdirection_r_to_l),
              title: context.tr('force_right_to_left'),
              value: rtl.value,
              onChanged: (on) => rtl.value = on,
            ),
          // A half-open fold down the middle of the window, so the
          // book-posture layout can be reviewed where no device reports one
          // (docs/foldables.md).
          if (simulateFold case final fold?)
            SettingRow.toggle(
              icon: const Icon(Icons.vertical_split_outlined),
              title: context.tr('simulate_fold'),
              value: fold.value,
              onChanged: (on) => fold.value = on,
            ),
          // Windows: block the UI isolate for 20 s, past the freeze
          // watchdog's 12, so a report can be watched being written and sent
          // (docs/windows-hang-reports.md). In release too — the watchdog
          // runs only there.
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows)
            SettingRow(
              icon: const Icon(Icons.hourglass_bottom),
              title: context.tr('simulate_freeze'),
              onTap: () => simulateUiFreeze(const Duration(seconds: 20)),
            ),
          ..._reviewRows(context),
        ];
        final cards = [
          if (newFeatures.isNotEmpty)
            _card(context, 'trial_new_features', newFeatures),
          if (testing.isNotEmpty) _card(context, 'debug_testing', testing),
          _card(context, 'debug_screenshots', [
            SettingRow(
              icon: const Icon(Icons.photo_camera_outlined),
              title: context.tr('take_screenshot'),
              onTap: onScreenshot,
            ),
            if (Env.isDesktop) ...[
              SettingRow(
                icon: const Icon(Icons.aspect_ratio),
                title: context.tr('screenshot_size'),
                stackWhenNarrow: false,
                control: ScreenshotSizeMenuButton(controller: windowController),
              ),
              SettingRow.toggle(
                icon: const Icon(Icons.visibility_off_outlined),
                title: context.tr('hide_window_buttons'),
                value: windowController.windowButtonsHidden,
                onChanged: windowController.setWindowButtonsHidden,
              ),
            ],
          ]),
        ];
        return LayoutBuilder(
          builder: (context, constraints) {
            final gap = InSpacing.lg(context);
            Widget column(List<Widget> cards) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, card) in cards.indexed) ...[
                  if (i > 0) SizedBox(height: gap),
                  card,
                ],
              ],
            );
            return SingleChildScrollView(
              padding: EdgeInsets.all(gap),
              child: constraints.maxWidth < _twoColumnWidth || cards.length < 2
                  ? column(cards)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: column([cards.first])),
                        SizedBox(width: gap),
                        Expanded(child: column(cards.sublist(1))),
                      ],
                    ),
            );
          },
        );
      },
    );
  }

  Widget _card(BuildContext context, String titleKey, List<Widget> rows) =>
      FormSection(
        title: context.tr(titleKey),
        flush: true,
        children: withSettingDividers(rows),
      );

  /// What this server already has and the app doesn't offer everyone yet
  /// ([FeatureTrials]). Each row says where to find the feature once it is on,
  /// or why it still isn't there.
  List<Widget> _newFeatures(
    BuildContext context,
    FeatureTrials trials,
    AssistantController assistant,
    GalleryRepository? gallery,
  ) {
    final assistantOn = trials.assistant.value;
    final galleryOn = trials.gallery.value;
    final galleryLive = gallery?.available.value;
    return [
      SettingRow.toggle(
        icon: const Icon(Icons.auto_awesome_outlined),
        title: context.tr('assistant'),
        subtitle: context.tr(
          assistantOn && assistant.entry == AssistantEntry.hidden
              ? 'trial_assistant_unavailable'
              : 'trial_assistant_help',
        ),
        value: assistantOn,
        onChanged: (on) => unawaited(trials.assistant.set(on)),
      ),
      if (gallery != null)
        SettingRow.toggle(
          icon: const Icon(Icons.dashboard_customize_outlined),
          title: context.tr('trial_gallery'),
          subtitle: context.tr(
            galleryOn && galleryLive == false
                ? 'trial_gallery_unavailable'
                : 'trial_gallery_help',
          ),
          value: galleryOn,
          onChanged: (on) => unawaited(trials.gallery.set(on)),
        ),
      if (galleryOn && galleryLive == true)
        SettingRow(
          icon: const Icon(Icons.arrow_forward),
          title: context.tr('gallery_browse'),
          onTap: () => context.go(kGalleryRoute),
        ),
    ];
  }

  /// The review prompt (docs/review-prompt.md): open it now, skipping every
  /// gate — on a store build only in a debug build, since the panel ships in
  /// release and Play forbids a button that calls the OS sheet — and start its
  /// schedule over.
  List<Widget> _reviewRows(BuildContext context) {
    final reviewPrompt = context.read<ReviewPromptController?>();
    if (reviewPrompt == null) return const [];
    return [
      if (canForceReviewPrompt(reviewPrompt.channel))
        SettingRow(
          icon: const Icon(Icons.star_outline),
          title: context.tr('force_review_prompt'),
          onTap: () => unawaited(forceReviewPrompt(context)),
        ),
      SettingRow(
        icon: const Icon(Icons.restart_alt),
        title: context.tr('reset_review_schedule'),
        onTap: () => unawaited(reviewPrompt.reset()),
      ),
    ];
  }
}
