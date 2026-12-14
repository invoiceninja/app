import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/external_url.dart';
import 'package:admin/ui/core/widgets/in_segmented.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';

/// The help pages each tab links to.
const kOutlookForwardingHelpUrl =
    'https://support.microsoft.com/en-us/outlook/mail/use-rules-to-automatically-forward-messages';
const kGmailForwardingHelpUrl = 'https://support.google.com/mail/answer/10957';

enum MailboxRecipeApp { outlook, gmail, other }

/// The address the recipe is for: the saved one, and only while the field
/// still holds it — a recipe built on a half-typed address would send the
/// user's mail nowhere. Null hides the recipe.
String? mailboxRecipeAddress({required String saved, required String typed}) {
  final s = saved.trim();
  return s.isNotEmpty && s == typed.trim() ? s : null;
}

/// What the mailbox does with mail the user forwards: it comes from their own
/// [userEmail], so it is checked as the server's `validateExpenseSender` checks
/// it — the allow list (an address or a domain, the comma-split entries exactly
/// as typed, letter case included: the server's `in_array` is case-sensitive),
/// then the banned list, then Allow All Senders, then Allow Company Senders. With no [userEmail] the lists can't be checked, so an allow list
/// that holds anything is taken to let the user in.
enum MailboxForwardVerdict { accepted, notLetIn, banned }

MailboxForwardVerdict mailboxForwardVerdict({
  required bool allowCompanyUsers,
  required bool allowUnknown,
  required String allowList,
  required String bannedList,
  required String userEmail,
}) {
  final from = userEmail.trim();
  if (from.isEmpty) {
    return allowCompanyUsers || allowUnknown || allowList.trim().isNotEmpty
        ? MailboxForwardVerdict.accepted
        : MailboxForwardVerdict.notLetIn;
  }
  final domain = from.split('@').last;
  bool holds(String list) =>
      list.split(',').any((e) => e == from || e == domain);
  if (holds(allowList)) return MailboxForwardVerdict.accepted;
  if (holds(bannedList)) return MailboxForwardVerdict.banned;
  return allowUnknown || allowCompanyUsers
      ? MailboxForwardVerdict.accepted
      : MailboxForwardVerdict.notLetIn;
}

/// "Forward receipts to it automatically": how to set a mail rule that sends
/// receipts to the expense mailbox [address] (docs/expense-mailbox.md).
///
/// Outlook gets the steps. Gmail can't do it on its own: it asks a new
/// forwarding address to confirm with a code, and the server drops mail with
/// no attachment, so the code never shows anywhere — the tab says so and
/// what to do instead. Other covers any app with rules.
class ExpenseMailboxRecipe extends StatefulWidget {
  const ExpenseMailboxRecipe({super.key, required this.address});

  /// The saved mailbox address, never a half-typed one.
  final String address;

  @override
  State<ExpenseMailboxRecipe> createState() => _ExpenseMailboxRecipeState();
}

class _ExpenseMailboxRecipeState extends State<ExpenseMailboxRecipe> {
  var _open = true;
  var _app = MailboxRecipeApp.outlook;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final body = TextStyle(color: tokens.ink2, fontSize: 13, height: 1.45);
    return Container(
      decoration: BoxDecoration(
        color: tokens.surfaceAlt,
        border: Border.all(color: tokens.border),
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 44),
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 8, 8),
                  child: Row(
                    children: [
                      Icon(Icons.mail_outline, size: 18, color: tokens.ink2),
                      const SizedBox(width: InSpacing.sm),
                      Expanded(
                        child: Semantics(
                          button: true,
                          expanded: _open,
                          child: Text(
                            context.tr('mailbox_forward_title'),
                            style: TextStyle(
                              color: tokens.ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      Icon(
                        _open ? Icons.expand_less : Icons.expand_more,
                        color: tokens.ink3,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  InSegmented<MailboxRecipeApp>(
                    segments: [
                      InSegment(
                        value: MailboxRecipeApp.outlook,
                        label: context.tr('mailbox_forward_outlook'),
                      ),
                      InSegment(
                        value: MailboxRecipeApp.gmail,
                        label: context.tr('mailbox_forward_gmail'),
                      ),
                      InSegment(
                        value: MailboxRecipeApp.other,
                        label: context.tr('other'),
                      ),
                    ],
                    selected: _app,
                    onChanged: (v) => setState(() => _app = v),
                  ),
                  const SizedBox(height: InSpacing.sm),
                  ..._steps(context, body),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _steps(BuildContext context, TextStyle body) {
    final address = widget.address;
    Widget line(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(text, style: body),
    );
    Widget numbered(int n, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 20, child: Text('$n.', style: body)),
          Expanded(child: Text(text, style: body)),
        ],
      ),
    );
    switch (_app) {
      case MailboxRecipeApp.outlook:
        return [
          numbered(1, context.tr('mailbox_forward_outlook_1')),
          numbered(2, context.tr('mailbox_forward_outlook_2')),
          numbered(3, context.tr('mailbox_forward_outlook_3')),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 20, bottom: 4),
            child: LtrText(
              address,
              style: body.copyWith(fontFamily: 'JetBrains Mono'),
            ),
          ),
          numbered(
            4,
            context.tr('mailbox_forward_outlook_4', {
              'label': context.tr('inbound_mailbox_allow_company_users'),
            }),
          ),
          _HelpLink(
            label: context.tr('mailbox_forward_outlook_help'),
            url: kOutlookForwardingHelpUrl,
          ),
        ];
      case MailboxRecipeApp.gmail:
        return [
          line(context.tr('mailbox_forward_gmail_body')),
          _HelpLink(
            label: context.tr('mailbox_forward_gmail_help'),
            url: kGmailForwardingHelpUrl,
          ),
        ];
      case MailboxRecipeApp.other:
        return [
          line(context.tr('mailbox_forward_other_body')),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: LtrText(
              address,
              style: body.copyWith(fontFamily: 'JetBrains Mono'),
            ),
          ),
        ];
    }
  }
}

class _HelpLink extends StatelessWidget {
  const _HelpLink({required this.label, required this.url});
  final String label;
  final String url;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      onPressed: () => openExternalUrl(context, url),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(label),
    ),
  );
}
