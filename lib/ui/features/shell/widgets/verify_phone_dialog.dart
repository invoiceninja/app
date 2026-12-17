import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/utils/field_text_direction.dart';
import 'package:admin/ui/core/widgets/form_save_scope.dart';
import 'package:admin/ui/core/widgets/field_label.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// The account's phone verification (hosted): a new invoicing.co account
/// starts with `account_sms_verified` false, and the server refuses every
/// email until it is true (`SendEmailRequest`, "Please verify your account
/// to send emails."). Only `POST /api/v1/verify` + `/verify/confirm`
/// (`TwilioController::generate` / `confirm`) set it — not two-factor's
/// `sms_reset`, which verifies the user's own number. React's `VerifyPhone`
/// banner and admin-portal's `AccountSmsVerification` dialog do the same two
/// steps: a number, then the texted code.
///
/// [sendCode] and [confirm] throw on refusal; the server's own words (a
/// number "not supported", "already been verified with another account",
/// "SMS not verified") are shown under the field. Returns true once the
/// account is verified.
Future<bool> showVerifyPhoneDialog(
  BuildContext context, {
  required Future<void> Function(String phone) sendCode,
  required Future<void> Function(String code) confirm,
}) async {
  final verified = await showDialog<bool>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    builder: (_) => _VerifyPhoneDialog(sendCode: sendCode, confirm: confirm),
  );
  return verified ?? false;
}

/// What the server takes (`GenerateSmsRequest`: `^\+[1-9]\d{1,14}$`): the
/// number as typed, without spaces, dashes, dots or brackets.
@visibleForTesting
String verificationPhoneNumber(String typed) =>
    typed.replaceAll(RegExp(r'[\s\-().]'), '');

class _VerifyPhoneDialog extends StatefulWidget {
  const _VerifyPhoneDialog({required this.sendCode, required this.confirm});

  final Future<void> Function(String phone) sendCode;
  final Future<void> Function(String code) confirm;

  @override
  State<_VerifyPhoneDialog> createState() => _VerifyPhoneDialogState();
}

class _VerifyPhoneDialogState extends State<_VerifyPhoneDialog> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      !_busy &&
      (_codeSent
          ? _code.text.trim().isNotEmpty
          : verificationPhoneNumber(_phone.text).isNotEmpty);

  String _messageOf(Object error) {
    if (error is ValidationException) {
      final lines = error.fieldErrors.values
          .expand((v) => v)
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty);
      if (lines.isNotEmpty) return lines.join(' · ');
    }
    if (error is NetworkException) return context.tr('portal_unreachable');
    if (error is ApiException && error.message.trim().isNotEmpty) {
      return error.message.trim();
    }
    return context.tr('error');
  }

  Future<void> _sendCode() async {
    final phone = verificationPhoneNumber(_phone.text);
    // The server's own rule, checked first so the code is never asked for a
    // number it would refuse.
    if (!RegExp(r'^\+[1-9]\d{1,14}$').hasMatch(phone)) {
      setState(() => _error = context.tr('invalid_phone_number'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.sendCode(phone);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _codeSent = true;
        _code.clear();
      });
      Notify.success(context, context.tr('code_was_sent'));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _messageOf(e);
      });
    }
  }

  Future<void> _confirm() async {
    final code = _code.text.trim();
    if (code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.confirm(code);
      if (!mounted) return;
      Notify.success(context, context.tr('verified_phone_number'));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _messageOf(e);
      });
    }
  }

  void _submit() => _codeSent ? _confirm() : _sendCode();

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final field = _codeSent
        ? LabeledField(
            label: context.tr('sms_code'),
            child: TextField(
              key: const ValueKey('verify-phone-code'),
              controller: _code,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              // A value: its digits read left to right in every language
              // (docs/right-to-left-layout.md).
              textDirection: TextDirection.ltr,
              textAlign: ltrValueAlign(context, ltr: true),
              autofillHints: const [AutofillHints.oneTimeCode],
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: context.tr('sms_code'),
                errorText: _error,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
          )
        : LabeledField(
            label: context.tr('phone'),
            child: TextField(
              key: const ValueKey('verify-phone-number'),
              controller: _phone,
              autofocus: true,
              enabled: !_busy,
              keyboardType: TextInputType.phone,
              // `+` and digits, left to right in every language — in an RTL
              // field the `+` drew at the far end.
              textDirection: TextDirection.ltr,
              textAlign: ltrValueAlign(context, ltr: true),
              // The user's own number, for their own account.
              autofillHints: const [AutofillHints.telephoneNumber],
              autocorrect: false,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: context.tr('phone'),
                // The server needs the country code: + then the number.
                hintText: '+15552343334',
                errorText: _error,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
          );
    return AlertDialog(
      title: Text(context.tr(_codeSent ? 'sms_code' : 'verify_phone_number')),
      content: SizedBox(
        width: 380,
        child: FormSaveScope(
          onSubmit: _submit,
          enabled: _canSubmit,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.tr(
                  _codeSent ? 'enter_sms_code' : 'verify_phone_number_help',
                ),
                style: TextStyle(color: tokens.ink2, height: 1.4),
              ),
              SizedBox(height: InSpacing.md(context)),
              field,
            ],
          ),
        ),
      ),
      actions: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_codeSent) ...[
              TextButton(
                onPressed: _busy ? null : _sendCode,
                child: Text(context.tr('resend_code')),
              ),
              SizedBox(width: InSpacing.md(context)),
            ],
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _busy ? null : () => Navigator.of(context).pop(false),
              child: Text(context.tr('cancel')),
            ),
            SizedBox(width: InSpacing.md(context)),
            PrimaryDialogAction(
              label: context.tr(_codeSent ? 'verify' : 'send_code'),
              onPressed: _submit,
              enabled: _canSubmit,
              busy: _busy,
              autofocus: false,
            ),
          ],
        ),
      ],
    );
  }
}
