import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/data/repositories/saved_views_repository.dart';
import 'package:admin/domain/saved_email_message.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/dialogs/confirm_action_dialog.dart';
import 'package:admin/ui/core/dialogs/entity_name_dialog.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/primary_dialog_action.dart';

/// The user's saved messages, to pick one (returned), remove one, or save the
/// message being written ([subject], [body]; both empty when it is the
/// template's own, which there is no sense in saving).
Future<SavedEmailMessage?> showSavedMessagesDialog(
  BuildContext context, {
  required SavedViewsRepository store,
  required String companyId,
  required String subject,
  required String body,
}) => showDialog<SavedEmailMessage>(
  context: context,
  anchorPoint: foldAnchorPoint(context),
  builder: (_) => _SavedMessagesDialog(
    store: store,
    companyId: companyId,
    subject: subject,
    body: body,
  ),
);

class _SavedMessagesDialog extends StatefulWidget {
  const _SavedMessagesDialog({
    required this.store,
    required this.companyId,
    required this.subject,
    required this.body,
  });

  final SavedViewsRepository store;
  final String companyId;
  final String subject;
  final String body;

  @override
  State<_SavedMessagesDialog> createState() => _SavedMessagesDialogState();
}

class _SavedMessagesDialogState extends State<_SavedMessagesDialog> {
  late final Stream<List<SavedEmailMessage>> _messages = widget.store
      .watchEmailMessages(widget.companyId);

  bool get _hasMessage => widget.subject.isNotEmpty || widget.body.isNotEmpty;

  Future<void> _save(List<SavedEmailMessage> messages) async {
    final name = await showEntityNameDialog(
      context,
      titleKey: 'save_this_message',
    );
    if (name == null || !mounted) return;
    // The same name again is the same message, changed.
    SavedEmailMessage? existing;
    for (final m in messages) {
      if (m.name.toLowerCase() == name.toLowerCase()) existing = m;
    }
    if (existing != null) {
      final replace = await showConfirmActionDialog(
        context,
        title: context.tr('replace'),
        subject: existing.name,
      );
      if (!replace || !mounted) return;
    }
    await widget.store.saveEmailMessage(
      companyId: widget.companyId,
      name: name,
      subject: widget.subject,
      body: widget.body,
      replaceId: existing?.id,
    );
  }

  Future<void> _remove(SavedEmailMessage message) async {
    final remove = await showConfirmActionDialog(
      context,
      title: context.tr('delete'),
      subject: message.name,
      destructive: true,
    );
    if (remove) await widget.store.delete(message.id);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return StreamBuilder<List<SavedEmailMessage>>(
      stream: _messages,
      builder: (context, snap) {
        final messages = snap.data ?? const [];
        return AlertDialog(
          title: Text(context.tr('saved_messages')),
          contentPadding: const EdgeInsets.symmetric(vertical: InSpacing.sm),
          content: SizedBox(
            width: 420,
            child: messages.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: InSpacing.xl,
                    ),
                    child: Text(
                      context.tr('saved_messages_empty'),
                      style: TextStyle(color: tokens.ink2),
                    ),
                  )
                : ListView.builder(
                    shrinkWrap: true,
                    addAutomaticKeepAlives: false,
                    itemCount: messages.length,
                    itemBuilder: (context, i) {
                      final message = messages[i];
                      return ListTile(
                        title: Text(message.name),
                        subtitle: message.subject.isEmpty
                            ? null
                            : Text(
                                message.subject,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 20),
                          tooltip: context.tr('delete'),
                          onPressed: () => _remove(message),
                        ),
                        onTap: () => Navigator.of(context).pop(message),
                      );
                    },
                  ),
          ),
          actions: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(context.tr('close')),
            ),
            if (_hasMessage)
              PrimaryDialogAction(
                label: context.tr('save_this_message'),
                // A list of messages is for picking one: Enter doesn't save.
                autofocus: false,
                showEnterHint: false,
                // Not before they are in: a name taken could not be told.
                onPressed: snap.hasData ? () => _save(messages) : null,
              ),
          ],
        );
      },
    );
  }
}
