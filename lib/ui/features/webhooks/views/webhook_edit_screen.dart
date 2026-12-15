import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/ui/core/edit/create_autofocus.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/webhook.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/settings_entity_edit_scaffold.dart';
import 'package:admin/ui/features/settings/widgets/settings_text_field.dart';
import 'package:admin/ui/features/webhooks/view_models/webhook_edit_view_model.dart';
import 'package:admin/ui/features/webhooks/widgets/webhook_headers_editor.dart';

/// `/settings/account_management/integrations/api_webhooks/new` and `/.../:id`.
class WebhookEditScreen extends StatelessWidget {
  const WebhookEditScreen({this.existingId, super.key});

  final String? existingId;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final repo = services.webhooks;

    return SettingsEntityEditScaffold<Webhook, WebhookEditViewModel>(
      existingId: existingId,
      backRoute: '/settings/account_management/integrations/api_webhooks',
      createTitleKey: 'new_webhook',
      editTitleKey: 'edit_webhook',
      wireName: 'webhook',
      watchById: (id) => repo.watch(companyId: companyId, id: id),
      refreshAll: () => repo.refreshAll(companyId: companyId),
      onArchive: (id) => repo.archive(companyId: companyId, id: id),
      onRestore: (id) => repo.restore(companyId: companyId, id: id),
      onDelete: (id) => repo.delete(companyId: companyId, id: id),
      vmFactory: ({existing}) => WebhookEditViewModel(
        repo: repo,
        companyId: companyId,
        existing: existing,
        sync: services.sync,
        connectivity: services.connectivity,
      ),
      isArchivedOf: (w) => w.archivedAt != null,
      isDeletedOf: (w) => w.isDeleted,
      canSave: (vm) =>
          !vm.isSaving &&
          vm.isDirty &&
          vm.draft.targetUrl.trim().isNotEmpty &&
          vm.draft.eventId.isNotEmpty,
      bodyBuilder: (context, vm) => [
        FormSection(
          title: context.tr('webhook'),
          children: [
            SettingsTextField(
              autofocus: createAutofocus(vm.isCreate),
              initialValue: vm.draft.targetUrl,
              labelKey: 'target_url',
              onChanged: vm.setTargetUrl,
              errorText: vm.fieldErrorFor('target_url'),
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.next,
              externalSyncKey: vm.original?.id,
            ),
            const SizedBox(height: 8),
            SearchableDropdownField<String>(
              label: context.tr('event_type'),
              initialValue: vm.draft.eventId.isEmpty ? null : vm.draft.eventId,
              items: kWebhookEventNames.keys.toList(growable: false),
              displayString: (id) => context.tr(kWebhookEventNames[id] ?? id),
              idOf: (id) => id,
              onChanged: (id) => vm.setEventId(id ?? ''),
              errorText: vm.fieldErrorFor('event_id'),
            ),
            if (vm.isCreate && vm.draft.eventId.isNotEmpty) _MoreEvents(vm: vm),
            const SizedBox(height: 8),
            _RestMethodSelector(vm: vm),
          ],
        ),
        FormSection(
          title: context.tr('headers'),
          children: [WebhookHeadersEditor(vm: vm)],
        ),
      ],
    );
  }
}

/// The other events a new webhook is for, and a picker that adds one.
class _MoreEvents extends StatelessWidget {
  const _MoreEvents({required this.vm});
  final WebhookEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    final more = vm.moreEventIds;
    final left = [
      for (final id in kWebhookEventNames.keys)
        if (id != vm.draft.eventId && !more.contains(id)) id,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (more.isNotEmpty)
          Wrap(
            spacing: InSpacing.sm,
            runSpacing: InSpacing.sm,
            children: [
              for (final id in more)
                InputChip(
                  label: Text(context.tr(kWebhookEventNames[id] ?? id)),
                  onDeleted: () => vm.removeEvent(id),
                ),
            ],
          ),
        if (left.isNotEmpty)
          SearchableDropdownField<String>(
            // A blank field again for each event added.
            key: ValueKey(more.length),
            label: context.tr('add_another_event'),
            initialValue: null,
            items: left,
            displayString: (id) => context.tr(kWebhookEventNames[id] ?? id),
            idOf: (id) => id,
            onChanged: (id) => vm.addEvent(id ?? ''),
          ),
      ],
    );
  }
}

class _RestMethodSelector extends StatelessWidget {
  const _RestMethodSelector({required this.vm});
  final WebhookEditViewModel vm;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          '${context.tr('rest_method')}:',
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: SegmentedButton<String>(
            segments: [
              for (final m in kWebhookRestMethods)
                ButtonSegment(value: m, label: Text(m.toUpperCase())),
            ],
            selected: {vm.draft.restMethod},
            onSelectionChanged: (set) =>
                set.isEmpty ? null : vm.setRestMethod(set.first),
          ),
        ),
      ],
    );
  }
}
