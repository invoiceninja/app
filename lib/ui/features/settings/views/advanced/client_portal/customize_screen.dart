import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/domain/gallery/gallery_share.dart';
import 'package:admin/domain/gallery/gallery_links.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/gallery/widgets/gallery_links.dart';
import 'package:admin/ui/core/widgets/empty_state.dart';
import 'package:admin/ui/features/settings/view_models/settings_draft_view_model.dart';
import 'package:admin/ui/features/settings/state/settings_level_controller.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/overridable_text_field.dart';
import 'package:admin/ui/features/settings/widgets/settings_form_shell.dart';

/// Searchable label keys rendered by the Customize tab. Mirrors the field
/// list below; aggregated into `kSettingsSearchCatalog['client_portal']`.
const kClientPortalCustomizeSearchKeys = <String>[
  'header',
  'footer',
  'custom_css',
  'custom_javascript',
];

const _kMonospace = TextStyle(fontFamily: kMonoFontFamily, fontSize: 13);

/// Customize tab — Header / Footer (HTML), plus Custom CSS / Custom JS
/// (self-hosted only). Only rendered at company scope; per-client custom
/// code is a UX anti-pattern. All four are code, so LTR in every language.
class ClientPortalCustomizeScreen extends StatelessWidget {
  const ClientPortalCustomizeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final level = context.watch<SettingsLevelController>().level;
    if (level != SettingsLevel.company) {
      return EmptyState(
        icon: Icons.code,
        title: context.tr('customize'),
        subtitle: context.tr('company_settings_only'),
      );
    }
    final isHosted =
        context.read<Services>().auth.session.value?.isHosted ?? false;
    return SettingsFormShell(
      sections: [
        FormSection(
          title: context.tr('html'),
          children: [
            OverridableTextField(
              label: context.tr('header'),
              apiKey: 'portal_custom_head',
              maxLines: 8,
              style: _kMonospace,
              textDirection: TextDirection.ltr,
              hintText: '<!-- HTML allowed -->',
            ),
            SizedBox(height: InSpacing.md(context)),
            OverridableTextField(
              label: context.tr('footer'),
              apiKey: 'portal_custom_footer',
              maxLines: 8,
              style: _kMonospace,
              textDirection: TextDirection.ltr,
              hintText: '<!-- HTML allowed -->',
            ),
          ],
        ),
        if (!isHosted)
          FormSection(
            title: context.tr('customize'),
            children: [
              // One slot with its link: a hidden link is no gap of its own.
              // Portal styles are CSS, which this section shows only on a
              // self-hosted server (PLAN 3: hosted portal CSS is PR B).
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  OverridableTextField(
                    label: context.tr('custom_css'),
                    apiKey: 'portal_custom_css',
                    maxLines: 8,
                    style: _kMonospace,
                    textDirection: TextDirection.ltr,
                    hintText: '/* CSS */',
                  ),
                  Wrap(
                    alignment: WrapAlignment.end,
                    children: [
                      // Rebuilt as the CSS is typed, so the link appears and
                      // goes with it.
                      ListenableBuilder(
                        listenable: context.read<SettingsDraftHost>(),
                        builder: (context, _) => GalleryShareLink(
                          labelKey: 'gallery_share_portal_style',
                          // The CSS only: the header, footer and JavaScript
                          // are never shared.
                          draft: () {
                            final css =
                                context
                                    .read<SettingsDraftHost>()
                                    .settings
                                    .portalCustomCss
                                    ?.trim() ??
                                '';
                            return css.isEmpty
                                ? null
                                : shareDraftFromPortalCss(css);
                          },
                        ),
                      ),
                      const GalleryFindMoreLink(
                        category: kGalleryPortalStylesCategory,
                        labelKey: 'gallery_find_portal_styles',
                      ),
                    ],
                  ),
                ],
              ),
              SizedBox(height: InSpacing.md(context)),
              OverridableTextField(
                label: context.tr('custom_javascript'),
                apiKey: 'portal_custom_js',
                maxLines: 8,
                style: _kMonospace,
                textDirection: TextDirection.ltr,
                hintText: '// JavaScript',
              ),
            ],
          ),
      ],
    );
  }
}
