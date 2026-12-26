import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/billing/billing_doc_fields.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/billing_shared/view_models/billing_doc_edit_view_model.dart';
import 'package:admin/ui/features/projects/widgets/project_picker_field.dart';

/// The document's project, under its client (invoiceninja/app#270). It was on
/// the Settings tab, as in React, where every company's projects were offered
/// and the server then refused one of another client's
/// (`ValidProjectForClient`).
///
/// Picking a project before a client picks its client too, as on a task. On a
/// saved document the client can't change, so only its own projects are
/// offered, and one made here for another client is refused with the reason.
///
/// **Owns its leading [gap]**: nothing is drawn while the Projects module is
/// off, unless the document already has a project.
class BillingDocProjectField<T extends BillingDocFields>
    extends StatefulWidget {
  const BillingDocProjectField({
    super.key,
    required this.vm,
    required this.gap,
  });

  final BillingDocEditViewModel<T> vm;

  /// Space above the field, drawn only with it.
  final double gap;

  @override
  State<BillingDocProjectField<T>> createState() =>
      _BillingDocProjectFieldState<T>();
}

class _BillingDocProjectFieldState<T extends BillingDocFields>
    extends State<BillingDocProjectField<T>> {
  /// A project made from this field for a client the document can't take.
  bool _otherClient = false;

  Future<void> _pick(Project? project) async {
    final vm = widget.vm;
    final owner = project?.clientId ?? '';
    final moves = owner.isNotEmpty && owner != vm.draft.clientId;
    final refused = moves && !vm.isCreate;
    if (refused != _otherClient) setState(() => _otherClient = refused);
    if (refused) return;
    if (moves) {
      // The id at once, so a Save right after the pick has it, without the
      // last client's contacts; its own as soon as they are read.
      vm.selectClient(owner, const []);
    }
    vm.setProjectId(project?.id ?? '');
    if (!moves) return;
    final client = await context
        .read<Services>()
        .clients
        .watch(companyId: vm.companyId, id: owner)
        .first;
    if (!mounted || client == null || vm.draft.clientId != owner) return;
    vm.seedClientInvitationsIfEmpty(client.contacts);
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final d = vm.draft;
    final enabled =
        context
            .read<Services>()
            .auth
            .session
            .value
            ?.currentCompany
            ?.moduleEnabled(EntityType.project) ??
        false;
    if (!enabled && d.projectId.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('billing-project'),
      padding: EdgeInsetsDirectional.only(top: widget.gap),
      child: ProjectPickerField(
        companyId: vm.companyId,
        clientId: d.clientId,
        selectedId: d.projectId,
        onChanged: (p) => unawaited(_pick(p)),
        errorText: _otherClient
            ? context.tr('project_client_mismatch')
            : vm.fieldErrorFor('project_id'),
      ),
    );
  }
}
