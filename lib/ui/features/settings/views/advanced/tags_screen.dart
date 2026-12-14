import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import 'package:admin/domain/entity_type.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/api/tag_api_model.dart';
import 'package:admin/data/models/domain/tag.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/widgets/searchable_dropdown_field.dart';
import 'package:admin/ui/core/widgets/tag_pill.dart';
import 'package:admin/ui/core/widgets/unsynced_pill.dart';
import 'package:admin/ui/features/settings/widgets/settings_entity_list_scaffold.dart';

/// Search keys for the settings sidebar search. Colocated with the screen so
/// adding / renaming a field updates both ends in one place. The page's own
/// name isn't listed: search matches every section by its title.
const kTagsSearchKeys = <String>['name', 'type', 'color'];

/// The scopes a tag can have, as React's `TAG_ENTITY_TYPE_OPTIONS` offers
/// them: Global first (a tag usable on every record), then the 14 tag-bearing
/// types in [labelFor]'s order. React also lists `transaction`, the server's
/// alias of `bank_transaction`; it would show a second "Transaction", so it
/// is left out.
List<String> tagScopeOptions(String Function(String type) labelFor) => [
  kGlobalTagEntityType,
  ...kTagEntityTypes.toList()
    ..sort((a, b) => labelFor(a).compareTo(labelFor(b))),
];

/// `/settings/tags` — manage tags, scoped to Global or one tag-bearing entity
/// type via the picker on the page's intro row. Tags are polymorphic (each tag
/// belongs to exactly one scope), so the picker also seeds the type on
/// "+ New", where it can still be changed. Tap a row to edit. Admin/owner-gated
/// for create. (Widened from the original Task/Project toggle to all 14
/// tag-bearing types — React #3242 — and Global, React's default.)
class TagsScreen extends StatefulWidget {
  const TagsScreen({super.key});

  @override
  State<TagsScreen> createState() => _TagsScreenState();
}

class _TagsScreenState extends State<TagsScreen> {
  // Global first, as React's create form defaults to it: tags apply to every
  // record, not only tasks.
  String _entityType = kGlobalTagEntityType;

  @override
  Widget build(BuildContext context) {
    final services = context.read<Services>();
    final companyId = services.auth.session.value?.currentCompanyId ?? '';
    final me = services.auth.session.value?.currentCompany;
    final isAdminOrOwner = (me?.isAdmin ?? false) || (me?.isOwner ?? false);
    final repo = services.tags;

    return SettingsEntityListScaffold<Tag>(
      titleKey: 'tags',
      sectionTitleKey: 'tags',
      newRoute: '/settings/tags/new?entityType=$_entityType',
      newLabelKey: 'new_tag',
      createEntityType: EntityType.tag,
      emptyIcon: Icons.local_offer_outlined,
      emptyTitleKey: 'no_tags',
      emptyHintKey: 'no_tags_hint',
      supportsArchive: true,
      canCreate: isAdminOrOwner,
      // The type decides what the whole list shows, so it is the page's
      // control: on the intro row beside the page's sentence, inside the
      // 720 px column — not a banner floating above it on its own.
      subtitle: context.tr('tags_subtitle'),
      pageActions: [
        _EntityTypeToggle(
          value: _entityType,
          onChanged: (v) => setState(() => _entityType = v),
        ),
      ],
      refreshAll: () async {
        if (companyId.isEmpty) return;
        await repo.refreshAll(companyId: companyId);
      },
      streamKey: (companyId, _entityType),
      stream: () => repo.watchAll(
        companyId: companyId,
        entityType: _entityType,
        includeArchived: true,
        // Management list: show exactly the picked scope. Everywhere a tag is
        // *attached to an entity* the global ones ride along (that's the
        // server's rule), but folding them into every type here would show the
        // same tag under all 14 tabs.
        includeGlobal: false,
      ),
      isArchivedOf: (t) => t.archivedAt != null,
      isDeletedOf: (t) => t.isDeleted,
      rowBuilder: (t) => _TagRow(key: ValueKey(t.id), tag: t),
      archivedRowBuilder: (t) => _TagRow.archived(key: ValueKey(t.id), tag: t),
    );
  }
}

/// Scope picker on the page's intro row. Widened from the original
/// Task/Project segmented toggle to a searchable dropdown over Global and all
/// 14 tag-bearing types (too many for a `SegmentedButton`). Labels + ordering
/// come from the entity registry so a new tag-bearing entity shows up here for
/// free. (React #3242; React's list filters on the same 15 scopes.)
class _EntityTypeToggle extends StatelessWidget {
  const _EntityTypeToggle({required this.value, required this.onChanged});

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final registry = context.read<Services>().entityRegistry;
    // `effectiveLabelKey` is already the plural sidebar label (e.g. `tasks`,
    // `transactions`); fall back to the wire key if a type isn't registered.
    String labelFor(String type) => type == kGlobalTagEntityType
        ? context.tr('global')
        : context.tr(registry.byWireName(type)?.effectiveLabelKey ?? type);
    final types = tagScopeOptions(labelFor);
    // A fixed width: the intro row lays its actions out at their own width,
    // and the longest label ("Recurring Expenses") fits with the ▾.
    return SizedBox(
      width: 240,
      child: SearchableDropdownField<String>(
        label: context.tr('type'),
        items: types,
        initialValue: value,
        idOf: (t) => t,
        displayString: labelFor,
        // Always one type: a cleared picker kept listing the old type's
        // tags under a blank field.
        clearable: false,
        onChanged: (t) {
          if (t != null) onChanged(t);
        },
      ),
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({required this.tag, super.key}) : _isArchived = false;

  const _TagRow.archived({required this.tag, super.key}) : _isArchived = true;

  final Tag tag;
  final bool _isArchived;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: Container(
            width: 14,
            height: 14,
            decoration: BoxDecoration(
              color: parseTagColor(tag.color, fallback: tokens.ink3),
              shape: BoxShape.circle,
            ),
          ),
          title: Text(tag.name.isEmpty ? context.tr('untitled') : tag.name),
          trailing: _isArchived
              ? Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.draftSoft,
                    borderRadius: BorderRadius.circular(InRadii.r1),
                  ),
                  child: Text(
                    context.tr('archived'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: tokens.draft,
                    ),
                  ),
                )
              // An unsynced row takes the state slot rather than sitting
              // beside the chevron — see UnsyncedPill on the width budget.
              : tag.isDirty
              ? const UnsyncedPill()
              : const Icon(Icons.chevron_right),
          onTap: () => context.go('/settings/tags/${tag.id}'),
        ),
        const Divider(height: 1),
      ],
    );
  }
}
