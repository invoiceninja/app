import 'dart:async';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/data/services/templates_api.dart';
import 'package:admin/domain/assistant/assistant_card_spec.dart';
import 'package:admin/domain/assistant/assistant_doc.dart';
import 'package:admin/domain/assistant/assistant_write_plan.dart';
import 'package:admin/domain/assistant/assistant_writes.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/assistant/assistant_card_body.dart';
import 'package:admin/ui/features/assistant/assistant_view_model.dart';
import 'package:admin/ui/features/settings/views/advanced/templates_reminders/widgets/template_preview_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Shows the emails a card would send, one record at a time, as the server
/// renders them (docs/ai-assistant.md § Confirm cards). Nothing here sends,
/// saves or approves; [settled] closes it, once the card is no longer waiting.
Future<void> showAssistantEmailPreview(
  BuildContext context, {
  required AssistantCardSpec spec,
  required AssistantCardData data,
  required AssistantEmailReader read,
  required ValueListenable<bool> settled,
}) {
  final body = _EmailPreview(
    spec: spec,
    data: data,
    read: read,
    settled: settled,
  );
  if (MediaQuery.sizeOf(context).width >= Breakpoints.wide &&
      !Breakpoints.isPhone(context)) {
    return showDialog<void>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (_) => Dialog(
        clipBehavior: Clip.antiAlias,
        backgroundColor: context.inTheme.surface,
        child: SizedBox(width: 680, height: 800, child: body),
      ),
    );
  }
  return showModalBottomSheet<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.94,
      child: SafeArea(top: false, child: body),
    ),
  );
}

class _EmailPreview extends StatefulWidget {
  const _EmailPreview({
    required this.spec,
    required this.data,
    required this.read,
    required this.settled,
  });

  final AssistantCardSpec spec;

  /// The card's records as they were when this was opened.
  final AssistantCardData data;
  final AssistantEmailReader read;
  final ValueListenable<bool> settled;

  @override
  State<_EmailPreview> createState() => _EmailPreviewState();
}

class _EmailPreviewState extends State<_EmailPreview> {
  late final AssistantBulkPlan _plan = widget.data.plan!;

  /// The records that are emailed, and the one shown.
  late final List<AssistantDocFacts> _records = [
    for (final row in _plan.rows)
      if (row.isSent) row.record,
  ];
  int _at = 0;

  /// Each record's email once read, or why it couldn't be. Only what is
  /// stepped to is read, and only once.
  final Map<int, TemplatePreview> _emails = {};
  final Map<int, Object> _failures = {};
  final Set<int> _reading = {};

  @override
  void initState() {
    super.initState();
    widget.settled.addListener(_onSettled);
    unawaited(_read(_at));
  }

  @override
  void dispose() {
    widget.settled.removeListener(_onSettled);
    super.dispose();
  }

  /// Told while the card is being rebuilt, or is going: leaves after that.
  void _onSettled() {
    if (!widget.settled.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || !route.isActive) return;
      route.isCurrent
          ? Navigator.of(context).pop()
          : Navigator.of(context).removeRoute(route);
    });
  }

  void _go(int to) {
    setState(() => _at = to);
    unawaited(_read(to));
  }

  Future<void> _read(int i) async {
    if (_emails.containsKey(i) || !_reading.add(i)) return;
    _failures.remove(i);
    try {
      final email = await widget.read(_plan, _records[i]);
      // Not a rendered email: never drawn as a blank one.
      if (email.wrapper.trim().isEmpty) throw const FormatException();
      _emails[i] = email;
    } catch (e) {
      _failures[i] = e;
    } finally {
      _reading.remove(i);
      if (mounted) setState(() {});
    }
  }

  /// What this can't show as it will be sent: a draft has no number, and may
  /// have no due date, until it is ([email] naming that date); and the server
  /// fills in the first contact invited, for whoever it goes to.
  List<String> _notes(AssistantDocFacts record, TemplatePreview? email) {
    final quote = _plan.doc == AssistantDoc.quote;
    final contact = _plan.contacts[record.clientId]
        ?.where((c) => c.id == record.contactIds?.firstOrNull)
        .firstOrNull;
    final to = assistantRecipients(record, _plan.contacts);
    return [
      if (record.isDraft)
        for (final (missing, key) in [
          (
            record.number.trim().isEmpty,
            quote ? 'quote_number' : 'invoice_number',
          ),
          (
            record.dueDate == null &&
                email != null &&
                _namesDueDate.hasMatch('${email.rawSubject} ${email.rawBody}'),
            quote ? 'valid_until' : 'due_date',
          ),
        ])
          if (missing)
            '${context.tr(key)}: ${context.tr('assigned_when_sent')}',
      if (to != null &&
          contact != null &&
          (to.length != 1 || to.single.id != contact.id))
        context.tr('assistant_preview_contact', {
          'contact': contact.name.isNotEmpty
              ? contact.name
              : contact.email.isNotEmpty
              ? contact.email
              : context.tr('contact'),
        }),
    ];
  }

  static final _namesDueDate = RegExp(
    r'\$(\w+\.)?(due_?date|payment_due|valid_until)',
    caseSensitive: false,
  );

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final record = _records[_at];
    final title = assistantRowTitle(context, widget.spec, widget.data, record);
    final email = _emails[_at];
    final notes = _notes(record, email);
    return LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(14, 4, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    headingLevel: 1,
                    child: Text(
                      context.tr('preview'),
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (_records.length > 1) ...[
                  _Button(
                    icon: Icons.chevron_left,
                    tooltip: context.tr('previous'),
                    onPressed: _at == 0 ? null : () => _go(_at - 1),
                  ),
                  Semantics(
                    liveRegion: true,
                    label: '$title, ${_at + 1} / ${_records.length}',
                    excludeSemantics: true,
                    child: LtrText(
                      '${_at + 1} / ${_records.length}',
                      style: TextStyle(fontSize: 13, color: theme.ink2),
                    ),
                  ),
                  _Button(
                    icon: Icons.chevron_right,
                    tooltip: context.tr('next'),
                    onPressed: _at == _records.length - 1
                        ? null
                        : () => _go(_at + 1),
                  ),
                  const SizedBox(width: InSpacing.sm),
                ],
                _Button(
                  icon: Icons.close,
                  tooltip: context.tr('close'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          // Many recipients, or large text, never crowd the email out.
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.35),
            child: SingleChildScrollView(
              key: ValueKey(_at),
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(14, 0, 14, 8),
                    child: Text(
                      title,
                      style: TextStyle(fontSize: 13, color: theme.ink2),
                    ),
                  ),
                  ...assistantRowRecipients(
                    context,
                    widget.spec,
                    _plan,
                    record,
                    subject: email?.subject,
                  ),
                  for (final note in notes)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        14,
                        8,
                        14,
                        0,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.info_outline, size: 16, color: theme.ink3),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              note,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: theme.ink2,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: Container(
              // Each record's own: the last one's email never shows under the
              // next one's name.
              key: ValueKey(record.id),
              margin: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.surface,
                borderRadius: BorderRadius.circular(InRadii.r2),
                border: Border.all(color: theme.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: email != null
                  ? TemplatePreviewBody(preview: email)
                  : _failures.containsKey(_at)
                  ? _Failed(
                      error: _failures[_at]!,
                      onRetry: () {
                        unawaited(_read(_at));
                        setState(() {});
                      },
                    )
                  : Center(
                      child: CircularProgressIndicator(
                        semanticsLabel: context.tr('loading'),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon, size: 20),
    constraints: BoxConstraints.tight(
      Size.square(Env.isTouchPrimary ? InSizes.touchTarget : 36),
    ),
    padding: EdgeInsets.zero,
    style: const ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
    onPressed: onPressed,
  );
}

class _Failed extends StatelessWidget {
  const _Failed({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = context.inTheme;
    final offline = error is NetworkException;
    return Center(
      child: SingleChildScrollView(
        primary: false,
        padding: const EdgeInsets.all(14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              offline ? Icons.wifi_off : Icons.error_outline,
              size: 28,
              color: theme.ink3,
            ),
            const SizedBox(height: InSpacing.sm),
            Semantics(
              liveRegion: true,
              child: Text(
                context.tr(
                  offline ? 'no_internet_connection' : 'could_not_load_label',
                ),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: theme.ink2),
              ),
            ),
            const SizedBox(height: InSpacing.sm),
            TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(64, 44),
                foregroundColor: theme.accentInk,
              ),
              onPressed: onRetry,
              child: Text(context.tr('retry')),
            ),
          ],
        ),
      ),
    );
  }
}
