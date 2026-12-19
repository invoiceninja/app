import 'package:material_ui/material_ui.dart';

import 'package:admin/ui/core/list/search/token_search_field.dart';
import 'package:admin/ui/features/documents/view_models/document_list_view_model.dart';
import 'package:admin/ui/features/documents/widgets/document_filter_keys.dart';

/// Thin wrapper wiring [TokenSearchField] for the Documents list.
///
/// The one list whose hint is Transifex's "Search Documents" rather than an
/// app-local `search_<entity>_list_hint`, and whose filter button has no
/// `is:archived` tip: it has no `is:` key to advertise (see
/// [buildDocumentFilterKeys]) — `search_hint_key_convention_test` exempts it
/// by name.
class DocumentTokenSearchField extends StatelessWidget {
  const DocumentTokenSearchField({
    required this.vm,
    required this.wide,
    super.key,
  });

  final DocumentListViewModel vm;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    return TokenSearchField(
      vm: vm,
      filterKeys: buildDocumentFilterKeys(),
      wide: wide,
      hintKey: 'search_documents',
    );
  }
}
