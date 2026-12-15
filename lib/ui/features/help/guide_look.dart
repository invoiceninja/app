import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/color_hex.dart';
import 'package:admin/app/docs_links.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/services.dart';

/// The accent every palette ships with; an accent equal to it is not sent.
const Color kGuideDefaultAccent = Color(0xFF2F7DC3);

/// The reader's look for links into the guide (`GuideLook`): this device's
/// app, the palette showing now, the accent when the user picked one, and
/// whether the session is on invoicing.co. Nothing about the user, the
/// company or a self-hosted server's address.
GuideLook guideLookOf(BuildContext context) {
  final services = context.read<Services?>();
  final dark = Theme.of(context).brightness == Brightness.dark;
  final theme = services?.theme;
  final palette = theme == null
      ? (dark ? 'espresso' : 'sand')
      : dark
      ? theme.darkVariant.name
      : theme.lightVariant.name;
  final accent = services?.accentColor.value;
  return GuideLook(
    app: guideAppForDevice(),
    palette: palette,
    accent:
        accent == null || accent.toARGB32() == kGuideDefaultAccent.toARGB32()
        ? null
        : formatHexColor(accent).substring(1),
    hosted: services?.auth.session.value?.isHosted ?? true,
  );
}

/// `mobile` on a phone or tablet build, `desktop` on Mac, Windows, Linux and
/// the web build.
GuideApp guideAppForDevice() =>
    Env.isMobile ? GuideApp.mobile : GuideApp.desktop;

/// [guideUrl] for [topic] with this reader's look, or null while the new
/// guide is off.
String? guideUrlFor(BuildContext context, String topic) =>
    guideUrl(topic, guideLookOf(context));

/// The link a help button opens: [topic] in the new guide while it is on,
/// else today's [legacy] page.
String docsLinkFor(BuildContext context, String topic, String legacy) =>
    guideUrlFor(context, topic) ?? legacy;
