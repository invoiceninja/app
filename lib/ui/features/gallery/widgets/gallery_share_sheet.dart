import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company_settings.dart';
import 'package:admin/data/repositories/gallery_repository.dart';
import 'package:admin/data/services/gallery/gallery_client.dart';
import 'package:admin/domain/gallery/gallery_content.dart';
import 'package:admin/domain/gallery/gallery_share.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// Whether this user may share the company's work to the gallery: sharing
/// publishes it under CC0, so only someone who can change company settings
/// may (PLAN 3g).
bool mayShareToGallery(BuildContext context) {
  final company = context.read<Services?>()?.auth.session.value?.currentCompany;
  return company != null && (company.isAdmin || company.isOwner);
}

/// "Share to gallery" (PLAN 3g, UX review §11): the share sheet, the privacy
/// check, the upload of a private draft to invoiceninja.org, and the hand-off
/// to the website to finish (docs/template-gallery.md). [onOpenEditor] opens
/// the thing being shared for a fix the app doesn't make itself — a template
/// is code, and the gallery's rules may find something.
Future<void> showGalleryShareSheet(
  BuildContext context, {
  required GalleryShareDraft draft,
  VoidCallback? onOpenEditor,
}) async {
  final services = context.read<Services>();
  final repo = context.read<GalleryRepository?>();
  if (repo == null) return;
  final session = services.auth.session.value;
  final companyId = session?.currentCompanyId;
  // The company's own details, to find them in the content; the user's email
  // only pre-fills the website's sign-in, in a fragment no server sees.
  CompanySettings? company;
  if (companyId != null) {
    try {
      company = (await services.company.get(companyId))?.settings;
    } catch (_) {
      // The check then finds only shapes (emails, bank accounts, images).
      company = null;
    }
  }
  String? email;
  if (companyId != null && session != null) {
    try {
      email =
          (await services.user
                  .watch(companyId: companyId, id: session.userId)
                  .first)
              ?.email;
    } catch (_) {
      email = null;
    }
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => GalleryShareSheet(
      draft: draft,
      company: company ?? const CompanySettings(),
      repository: repo,
      email: email,
      serverHost: session == null ? null : Uri.tryParse(session.baseUrl)?.host,
      onOpenEditor: onOpenEditor,
    ),
  );
}

enum _Step { intro, check, sending, rejected, failed, done }

/// The sheet itself; [showGalleryShareSheet] gathers what it needs.
class GalleryShareSheet extends StatefulWidget {
  const GalleryShareSheet({
    super.key,
    required this.draft,
    required this.company,
    required this.repository,
    required this.email,
    required this.onOpenEditor,
    this.serverHost,
    this.openUrl,
  });

  final GalleryShareDraft draft;
  final CompanySettings company;
  final GalleryRepository repository;
  final String? email;
  final VoidCallback? onOpenEditor;

  /// This server's host, looked for in the content too.
  final String? serverHost;

  /// Opens the website; the platform browser when null.
  final Future<void> Function(String url)? openUrl;

  @override
  State<GalleryShareSheet> createState() => _ShareSheetState();
}

class _ShareSheetState extends State<GalleryShareSheet> {
  _Step _step = _Step.intro;
  late final List<PrivacyFinding> _findings = checkPrivacy(
    widget.draft,
    widget.company,
    serverHost: widget.serverHost,
  );

  /// Findings fixed; the shared draft is the original with these applied, so
  /// an Undo just drops one.
  final Set<String> _fixed = {};
  final Set<String> _kept = {};
  List<GalleryRuleFinding> _ruleFindings = const [];
  String? _failure;
  String? _url;

  GalleryShareDraft get _draft {
    var d = widget.draft;
    // In the check's order, never the order they were tapped: one detail can
    // sit inside another (the website's host in the logo's URL).
    for (final f in _findings) {
      if (_fixed.contains(f.id)) d = applyPrivacyFix(d, f);
    }
    return d;
  }

  Future<void> _send() async {
    setState(() => _step = _Step.sending);
    try {
      final link = await widget.repository.createDraft(_draft.toJson());
      if (!mounted) return;
      final email = widget.email?.trim() ?? '';
      // The fragment pre-fills the website's sign-in and never reaches a
      // server (gallery-api.md, POST /drafts) — and is added only to a link
      // on the gallery's own site.
      final ours =
          Uri.tryParse(link.url)?.host ==
          Uri.tryParse(widget.repository.websiteUrl)?.host;
      _url = email.isEmpty || !ours
          ? link.url
          : '${link.url}#email=${Uri.encodeComponent(email)}';
      setState(() => _step = _Step.done);
      unawaited(_openWebsite());
    } on GalleryException catch (e) {
      if (!mounted) return;
      setState(() {
        if (e.code == GalleryException.failsRules) {
          _ruleFindings = e.findings;
          _step = _Step.rejected;
        } else {
          _failure = switch (e.code) {
            GalleryException.network => 'gallery_offline_title',
            'rate_limited' => 'gallery_share_rate_limited',
            'unavailable' => 'gallery_share_unavailable',
            _ => 'gallery_error_title',
          };
          _step = _Step.failed;
        }
      });
    }
  }

  Future<void> _openWebsite() async {
    final url = _url;
    if (url == null) return;
    final open = widget.openUrl;
    if (open != null) {
      await open(url);
    } else {
      await openExternalUrl(context, url);
    }
  }

  void _openEditor() {
    Navigator.of(context).pop();
    widget.onOpenEditor?.call();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final title = _step == _Step.done
        ? context.tr('gallery_share_done_title')
        : context.tr('gallery_share_title');
    // While the draft is being created a back or a tap outside would only
    // hide it: the request goes on.
    return PopScope(
      canPop: _step != _Step.sending,
      child: AlertDialog(
        title: Semantics(header: true, headingLevel: 1, child: Text(title)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, minWidth: 320),
          child: SingleChildScrollView(
            child: DefaultTextStyle.merge(
              style: TextStyle(color: t.ink2, height: 1.45),
              child: _body(context),
            ),
          ),
        ),
        actions: [_actions(context)],
      ),
    );
  }

  Widget _body(BuildContext context) {
    final t = context.inTheme;
    switch (_step) {
      case _Step.intro:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('gallery_share_intro')),
            const SizedBox(height: 14),
            _ItemSummary(draft: widget.draft),
            const SizedBox(height: 14),
            _Disclosure(kind: widget.draft.kind),
          ],
        );
      case _Step.check:
        final open = _findings
            .where((f) => !_fixed.contains(f.id) && !_kept.contains(f.id))
            .length;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_findings.isEmpty)
              _Note(
                icon: Icons.check_circle_outline,
                color: t.paid,
                text: context.tr('gallery_privacy_none'),
              )
            else
              Text(
                context.tr(
                  widget.draft.kind.isCode
                      ? 'gallery_privacy_found_code'
                      : 'gallery_privacy_found',
                  {'count': '${_findings.length}'},
                ),
              ),
            for (final f in _findings)
              _FindingCard(
                finding: f,
                fixed: _fixed.contains(f.id),
                kept: _kept.contains(f.id),
                onFix: () => setState(() {
                  _kept.remove(f.id);
                  _fixed.add(f.id);
                }),
                onKeep: () => setState(() => _kept.add(f.id)),
                onUndo: () => setState(() {
                  _fixed.remove(f.id);
                  _kept.remove(f.id);
                }),
                onOpenEditor: widget.onOpenEditor == null ? null : _openEditor,
              ),
            if (open > 0) ...[
              const SizedBox(height: 10),
              Text(
                context.tr('gallery_privacy_never_blocks'),
                style: TextStyle(fontSize: 12.5, color: t.ink3),
              ),
            ],
          ],
        );
      case _Step.sending:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(context.tr('gallery_share_sending'))),
            ],
          ),
        );
      case _Step.rejected:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Note(
              icon: Icons.error_outline,
              color: t.warning,
              text: context.tr('gallery_share_fix_first', {
                'count': '${_ruleFindings.length}',
              }),
            ),
            for (final f in _ruleFindings)
              _Card(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.rule, size: 18, color: t.warning),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.message, style: TextStyle(color: t.ink)),
                          if (f.field.isNotEmpty)
                            Text(
                              _sectionLabel(context, f.field),
                              style: TextStyle(fontSize: 12.5, color: t.ink3),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      case _Step.failed:
        return _Note(
          icon: Icons.cloud_off_outlined,
          color: t.ink3,
          text: context.tr(_failure ?? 'gallery_error_title'),
        );
      case _Step.done:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.tr('gallery_share_done_body')),
            const SizedBox(height: 10),
            Text(
              context.tr('gallery_share_done_expiry'),
              style: TextStyle(fontSize: 12.5, color: t.ink3),
            ),
          ],
        );
    }
  }

  Widget _actions(BuildContext context) {
    final cancel = OutlinedButton(
      style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
      onPressed: () => Navigator.of(context).pop(),
      child: Text(context.tr(_step == _Step.done ? 'done' : 'cancel')),
    );
    Widget row(List<Widget> children) => Wrap(
      alignment: WrapAlignment.end,
      spacing: InSpacing.md(context),
      runSpacing: 8,
      children: children,
    );
    switch (_step) {
      case _Step.intro:
        return row([
          cancel,
          PrimaryDialogAction(
            label: context.tr('gallery_share_check'),
            icon: Icons.arrow_forward,
            onPressed: () => setState(() => _step = _Step.check),
          ),
        ]);
      case _Step.check:
        return row([
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => setState(() => _step = _Step.intro),
            child: Text(context.tr('back')),
          ),
          PrimaryDialogAction(
            label: context.tr('gallery_share_continue'),
            icon: Icons.open_in_new,
            onPressed: _send,
          ),
        ]);
      case _Step.sending:
        // No Cancel: the draft is being created; closing wouldn't stop it.
        return const SizedBox.shrink();
      case _Step.rejected:
        return row([
          cancel,
          if (widget.onOpenEditor != null)
            PrimaryDialogAction(
              label: context.tr('gallery_share_open_editor'),
              icon: Icons.edit_outlined,
              onPressed: _openEditor,
            ),
        ]);
      case _Step.failed:
        return row([
          cancel,
          PrimaryDialogAction(label: context.tr('retry'), onPressed: _send),
        ]);
      case _Step.done:
        return row([
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: _openWebsite,
            child: Text(context.tr('gallery_share_open_again')),
          ),
          PrimaryDialogAction(
            label: context.tr('done'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]);
    }
  }
}

/// A gallery field (`design.body`) in words ("Body").
String _sectionLabel(BuildContext context, String field) => switch (field) {
  'design.includes' => context.tr('gallery_section_includes'),
  'design.header' => context.tr('header'),
  'design.body' => context.tr('body'),
  'design.footer' => context.tr('footer'),
  'design.product' => context.tr('products'),
  'design.task' => context.tr('tasks'),
  'email_style_custom' => context.tr('email_style'),
  'portal_custom_css' || 'customCss' => context.tr('custom_css'),
  'name' => context.tr('name'),
  _
      when field.startsWith('blocks') ||
          kGalleryBlockSettings.contains(field.split('.').first) =>
    context.tr('visual_designer'),
  _ => field,
};

class _ItemSummary extends StatelessWidget {
  const _ItemSummary({required this.draft});

  final GalleryShareDraft draft;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final (icon, kindKey) = switch (draft.kind) {
      GalleryShareKind.design => (
        Icons.description_outlined,
        'gallery_kind_invoice_design',
      ),
      GalleryShareKind.template => (Icons.code, 'template'),
      GalleryShareKind.emailStyle => (
        Icons.mail_outline,
        'gallery_kind_email_style',
      ),
      GalleryShareKind.portalStyle => (
        Icons.web_outlined,
        'gallery_kind_portal_style',
      ),
    };
    return _Card(
      color: t.surfaceAlt,
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: t.accentSoft,
              borderRadius: BorderRadius.circular(InRadii.r2),
            ),
            child: Icon(icon, color: t.accentInk),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (draft.name.isNotEmpty)
                  Text(
                    draft.name,
                    style: TextStyle(
                      color: t.ink,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                Text(
                  context.tr(kindKey),
                  style: TextStyle(fontSize: 12.5, color: t.ink3),
                ),
                const SizedBox(height: 4),
                Text(
                  context.tr('gallery_share_previews_note'),
                  style: TextStyle(fontSize: 12.5, color: t.ink3),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Disclosure extends StatelessWidget {
  const _Disclosure({required this.kind});

  final GalleryShareKind kind;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Text(
      [
        context.tr('gallery_share_what_we_send'),
        if (kind == GalleryShareKind.portalStyle)
          context.tr('gallery_share_portal_css_only'),
      ].join(' '),
      style: TextStyle(fontSize: 12.5, color: t.ink3),
    );
  }
}

class _FindingCard extends StatelessWidget {
  const _FindingCard({
    required this.finding,
    required this.fixed,
    required this.kept,
    required this.onFix,
    required this.onKeep,
    required this.onUndo,
    required this.onOpenEditor,
  });

  final PrivacyFinding finding;
  final bool fixed;
  final bool kept;
  final VoidCallback onFix;
  final VoidCallback onKeep;
  final VoidCallback onUndo;
  final VoidCallback? onOpenEditor;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final f = finding;
    final label = context.tr(f.labelKey);
    final what = fixed
        ? context.tr(
            f.fix == PrivacyFix.remove
                ? 'gallery_privacy_removed'
                : 'gallery_privacy_replaced',
            {'label': label},
          )
        : kept
        ? context.tr('gallery_privacy_kept', {'label': label})
        : f.count > 1
        ? context.tr('gallery_privacy_times', {
            'label': label,
            'count': '${f.count}',
          })
        : label;
    final lines = {for (final l in f.locations) l.line}.take(5).join(', ');
    final where = f.fix == PrivacyFix.none
        ? context.tr('gallery_privacy_where', {
            'section': _sectionLabel(context, f.locations.first.section),
            'lines': lines,
          })
        : null;
    final detail = [
      f.shown,
      if (f.fix == PrivacyFix.placeholder && f.placeholder != null)
        '→ ${f.placeholder}',
      if (f.fix == PrivacyFix.none && f.placeholder != null)
        context.tr('gallery_privacy_use', {'placeholder': f.placeholder!}),
    ].join(' ');
    final fixLabel = switch (f.fix) {
      PrivacyFix.placeholder when f.labelKey == 'gallery_privacy_image' =>
        context.tr('gallery_privacy_use_logo'),
      PrivacyFix.placeholder => context.tr('gallery_privacy_replace'),
      PrivacyFix.remove => context.tr('gallery_privacy_remove'),
      PrivacyFix.none => null,
    };
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                fixed || kept
                    ? Icons.check_circle_outline
                    : Icons.error_outline,
                size: 18,
                color: fixed ? t.paid : (kept ? t.ink3 : t.warning),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      what,
                      style: TextStyle(
                        color: t.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (!kept)
                      Text(
                        detail,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: t.ink3,
                          fontFamily: kMonoFontFamily,
                        ),
                      ),
                    if (where != null && !kept)
                      Text(
                        where,
                        style: TextStyle(fontSize: 12.5, color: t.ink3),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 28),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (fixed || kept)
                  _SmallButton(
                    label: context.tr('gallery_privacy_undo'),
                    onPressed: onUndo,
                  )
                else ...[
                  if (fixLabel != null)
                    _SmallButton(
                      label: fixLabel,
                      onPressed: onFix,
                      primary: true,
                    )
                  else if (onOpenEditor != null)
                    _SmallButton(
                      label: context.tr('gallery_share_open_editor'),
                      onPressed: onOpenEditor!,
                      primary: true,
                    ),
                  _SmallButton(
                    label: context.tr('gallery_privacy_keep'),
                    onPressed: onKeep,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SmallButton extends StatelessWidget {
  const _SmallButton({
    required this.label,
    required this.onPressed,
    this.primary = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(64, 36),
      backgroundColor: primary ? t.accentSoft : null,
      foregroundColor: primary ? t.accentInk : t.ink,
      side: primary ? BorderSide.none : null,
    );
    return OutlinedButton(
      style: style,
      onPressed: onPressed,
      child: Text(label),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.color});

  final Widget child;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.inTheme;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color ?? t.surface,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      child: child,
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 18, color: color),
      const SizedBox(width: 10),
      Expanded(child: Text(text)),
    ],
  );
}
