import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/project.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/utils/session_permissions.dart';
import 'package:admin/ui/core/widgets/entity_picker_field.dart';
import 'package:admin/ui/features/projects/widgets/project_create_dialog.dart';

/// The Project picker every form shares (task, expense, recurring expense,
/// quick log time): every active project until a client is picked, then only
/// that client's; resolves its selection by id, so a `tmp_` project and one
/// outside the loaded window both render; says "No records found" for none;
/// and offers inline create — gated on `create_project` — through
/// [showProjectCreateDialog], seeded with the typed name and the form's
/// client. The old app's "+" on the task form's Project field.
///
/// One widget so the create wiring and its permission gate live in one place
/// rather than in every form that picks a project (docs/pickers.md).
class ProjectPickerField extends StatelessWidget {
  const ProjectPickerField({
    super.key,
    required this.companyId,
    required this.clientId,
    required this.selectedId,
    required this.onChanged,
    this.errorText,
  });

  final String companyId;

  /// The form's client: narrows the list to its projects, and seeds a new
  /// project's client. Empty lists every active project.
  final String clientId;

  final String selectedId;

  /// Called with a picked project, and with a newly created one — so a
  /// form's own "picking a project sets the client" logic runs for both.
  final ValueChanged<Project?> onChanged;

  final String? errorText;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    return EntityPickerField<Project>(
      label: context.tr('project'),
      // The list narrows to the picked client, so the client id is part of
      // what invalidates the stream.
      cacheKey: (companyId, clientId),
      selectedId: selectedId,
      itemsStream: () => clientId.isEmpty
          ? services.projects.watchPage(companyId: companyId, loadedPages: 100)
          : services.projects.watchForClient(
              companyId: companyId,
              clientId: clientId,
            ),
      watchById: (id) => services.projects.watch(companyId: companyId, id: id),
      // The device holds only the projects that have been browsed: fill the
      // company's catalogue in on first focus (once, whatever the client),
      // and search the server as the user types, keeping the client's own.
      catalogKey: companyId,
      loadPage: (page) => services.projects.ensurePageLoaded(
        companyId: companyId,
        page: page,
        ignoreCursor: true,
      ),
      searchRemote: (query) async {
        await services.projects.ensurePageLoaded(
          companyId: companyId,
          page: 1,
          search: query,
        );
        final found = await services.projects
            .watchPage(companyId: companyId, search: query)
            .first;
        return clientId.isEmpty
            ? found
            : [
                for (final p in found)
                  if (p.clientId == clientId) p,
              ];
      },
      displayString: (p) => p.name.isEmpty ? p.id : p.name,
      idOf: (p) => p.id,
      emptyHintKey: 'no_records_found',
      createLabelKey: 'new_project',
      onCreateRequested: sessionCan(context, 'create_project')
          ? (ctx, query) => showProjectCreateDialog(
              ctx,
              companyId: companyId,
              initialName: query,
              initialClientId: clientId,
            )
          : null,
      onChanged: onChanged,
      errorText: errorText,
    );
  }
}
