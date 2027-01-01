import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/models/domain/company.dart';
import 'package:admin/data/models/domain/contact.dart';
import 'package:admin/domain/entity_type.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/detail/portal_link_action.dart';
import 'package:admin/ui/core/adaptive.dart';
import 'package:admin/ui/core/detail/custom_field_detail_rows.dart';
import 'package:admin/ui/core/detail/profile_card_width.dart';
import 'package:admin/ui/core/detail/record_timestamps.dart';
import 'package:admin/ui/core/utils/mail_actions.dart';
import 'package:admin/ui/core/utils/open_portal_as_contact.dart';
import 'package:admin/ui/core/utils/phone_actions.dart';
import 'package:admin/ui/core/widgets/detail_info_row.dart';
import 'package:admin/ui/core/widgets/party_contact_row.dart';
import 'package:admin/ui/core/widgets/phone_number_value.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// "Contacts" card on the client detail screen (`PartyContactsCard`). Shows
/// the first 3 contacts inline. Extra contacts surface via "Show N more":
///   - ≥[Breakpoints.wide] screen width (tablet/desktop): expands inline within the same card.
///   - below: opens a bottom sheet listing every contact.
///
/// The header counts the contacts worth showing, gives the client's local
/// time once (all its contacts share its timezone), and offers "+ Add" when
/// [onAdd] is set.
///
/// Hides entirely when no contact has a name, email or phone. `contacts` is
/// never empty in practice — the API enforces at least one contact per client,
/// so a client the user never gave contact details to still carries an
/// all-blank one — which is why the question is [ContactIdentity.isBlank] per
/// row rather than `contacts.isEmpty` (invoiceninja/app#115). React's
/// `clients/show/components/Contacts.tsx` filters rows the same way.
///
/// The wide/narrow decision uses `MediaQuery.sizeOf(context).width` rather than
/// `LayoutBuilder`. The grid above this card uses `IntrinsicHeight` so cards
/// align to equal heights on desktop; `IntrinsicHeight` queries children for
/// intrinsic sizes, and `LayoutBuilder` cannot answer those queries (it needs
/// real constraints first). `MediaQuery` is an inherited-widget lookup, so it
/// answers fine during the intrinsic pass.
class ClientDetailContactsCard extends StatefulWidget {
  const ClientDetailContactsCard({
    super.key,
    required this.contacts,
    required this.clientId,
    this.company,
    this.countryId = '',
    this.onAdd,
  });

  /// For contact custom-field labels; null draws none.
  final Company? company;

  /// The client's `country_id`: the country a contact's number with no `+`
  /// is read in for display. Empty reads it in the company's.
  final String countryId;

  /// Opens the client's editor on a new contact (`AddContactRequest`). Null
  /// hides "+ Add" — the user may not edit this client, or it is deleted.
  final VoidCallback? onAdd;

  final List<Contact> contacts;

  /// The client's own id.
  /// Resolves this client's `settings.timezone_id` override so a call placed
  /// from here knows what time it is where the phone will ring.
  final String clientId;

  /// Whether [build] renders at least one row — the grid gates both its wide
  /// column and its stacked entry on this. Takes the contact list rather than
  /// the `Client` (unlike the sibling cards' `hasContent(Client)`) because
  /// that is what this card is constructed from.
  static bool hasContent(List<Contact> contacts, {Company? company}) =>
      visibleClientContacts(contacts, company: company).isNotEmpty;

  @override
  State<ClientDetailContactsCard> createState() =>
      _ClientDetailContactsCardState();
}

/// The contacts worth rendering. A blank one has nothing to show but
/// `(no name)`, a Primary label, and portal buttons for a link the server mints
/// for it regardless — the portal stays reachable from `ClientAction.clientPortal`.
/// A deleted one is not this client's contact any more.
///
/// **A custom value the company has a label for is content.** The row prints
/// contact custom fields now, so a contact whose only entry is one — a
/// "Department" with no name typed — has a line to show, and `Contact.isBlank`
/// (which deliberately leaves custom values out, and says a card that renders
/// them must widen its own test) would hide it. Pass [company] to count them;
/// without it the labels are unknown and the narrower test applies.
List<Contact> visibleClientContacts(
  List<Contact> contacts, {
  Company? company,
}) => contacts
    .where(
      (c) =>
          !c.isDeleted && (!c.isBlank || _hasLabelledCustomValue(c, company)),
    )
    .toList(growable: false);

List<String> _customValuesOf(Contact c) => [
  c.customValue1,
  c.customValue2,
  c.customValue3,
  c.customValue4,
];

/// Whether [contact]'s row will print at least one custom field — the same
/// `customFieldDetailRows` the row itself uses, so "worth showing" and "has
/// something to show" cannot disagree.
bool _hasLabelledCustomValue(Contact contact, Company? company) {
  if (company == null) return false;
  final values = _customValuesOf(contact);
  if (values.every((v) => v.isEmpty)) return false;
  return customFieldDetailRows(
    company: company,
    prefix: 'contact',
    values: values,
    yes: '',
    no: '',
  ).isNotEmpty;
}

/// The contact a record screen leads with: the primary one when it has
/// anything to show, otherwise the first that does.
///
/// Chosen from the *visible* list, not by `isPrimary` alone — the server seeds
/// every client with one all-blank contact and marks it primary, so on a
/// client whose real contact was added second, "the primary" is the row with
/// nothing in it.
Contact? primaryClientContact(List<Contact> contacts, {Company? company}) {
  final visible = visibleClientContacts(contacts, company: company);
  if (visible.isEmpty) return null;
  return visible.firstWhere((c) => c.isPrimary, orElse: () => visible.first);
}

/// Every visible contact in a sheet — the "+N more" destination on a narrow
/// layout, and the way from a record's summary (which shows one contact) to
/// the rest without opening the whole profile.
///
/// On the root navigator, and width-capped: inside the master-detail pane the
/// nearest navigator is the pane's own, where the sheet would be a slab pinned
/// under a ~500 px column, and on a wide window an uncapped one runs the full
/// width of the screen.
Future<void> showClientContactsSheet(
  BuildContext context, {
  required List<Contact> contacts,
  required String clientId,
  Company? company,
  String countryId = '',
}) {
  // Re-provided rather than inherited: the sheet is a route on the ROOT
  // navigator, which may sit above whatever `Provider<Services>` the caller
  // is under — the same reason the phone picker does this.
  final services = context.read<Services>();
  return showModalBottomSheet<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    useRootNavigator: true,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (sheetContext) {
      final tokens = sheetContext.inTheme;
      return Provider<Services>.value(
        value: services,
        child: SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                InSpacing.lg(sheetContext),
                InSpacing.sm,
                InSpacing.lg(sheetContext),
                InSpacing.lg(sheetContext),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: InSpacing.sm),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            sheetContext.tr('contacts'),
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(
                                  color: tokens.ink,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        // The card's header clock, here too: the rows carry
                        // none of their own.
                        ContactLocalTime.header(clientId: clientId),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      // The sheet's width, capped at 560, for the avatars'
                      // fit (`PartyContactRow.showAvatars`).
                      child: ProfileCardWidthScope(
                        width: min(MediaQuery.sizeOf(sheetContext).width, 560),
                        child: Builder(
                          builder: (context) => _ClientContactRows(
                            contacts: visibleClientContacts(
                              contacts,
                              company: company,
                            ),
                            clientId: clientId,
                            countryId: countryId,
                            company: company,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _ClientDetailContactsCardState extends State<ClientDetailContactsCard> {
  static const int _inlineLimit = 3;

  /// On a phone three rows and their footer pushed the client's invoices off
  /// the first screen, as they did a billing document's line items
  /// (`BillingDocContactsCard`), so past this many only the primary shows.
  /// Two still both do: hiding one costs a footer as tall as its row.
  static const int _phoneShowAllUpTo = 2;

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    // Filter BEFORE the early return, and count "+N more" off the filtered
    // list: an overflow button offering to reveal rows that paint nothing is
    // the same bug as the blank row itself.
    final all = visibleClientContacts(widget.contacts, company: widget.company);
    if (all.isEmpty) return const SizedBox.shrink();
    final wide = MediaQuery.sizeOf(context).width >= Breakpoints.wide;
    final phone = isPhoneRecordLayout(context);
    final fits = all.length <= (phone ? _phoneShowAllUpTo : _inlineLimit);
    final visible = _expanded || fits
        ? all
        : phone
        // The primary, wherever it is in the list.
        ? [all.firstWhere((c) => c.isPrimary, orElse: () => all.first)]
        : all.take(_inlineLimit).toList();
    final hiddenCount = all.length - visible.length;

    return PartyContactsCard(
      count: all.length,
      localTime: ContactLocalTime.header(clientId: widget.clientId),
      onAdd: widget.onAdd,
      rows: _ClientContactRows.rowsFor(
        context,
        all: all,
        shown: visible,
        clientId: widget.clientId,
        countryId: widget.countryId,
        company: widget.company,
      ),
      hiddenCount: hiddenCount,
      // An inline expansion has to be undoable: a client with thirty
      // contacts otherwise stays thirty rows tall until the screen is
      // rebuilt.
      expanded: _expanded && !fits,
      onShowMore: () {
        if (wide) {
          setState(() => _expanded = true);
        } else {
          _openSheet(context);
        }
      },
      onShowLess: () => setState(() => _expanded = false),
    );
  }

  Future<void> _openSheet(BuildContext context) => showClientContactsSheet(
    context,
    contacts: widget.contacts,
    clientId: widget.clientId,
    company: widget.company,
    countryId: widget.countryId,
  );
}

/// The rows of a client's contacts, as the card and the sheet draw them —
/// one decision for the Primary label, the avatars and the phone region.
class _ClientContactRows extends StatelessWidget {
  const _ClientContactRows({
    required this.contacts,
    required this.clientId,
    required this.countryId,
    required this.company,
  });

  final List<Contact> contacts;
  final String clientId;
  final String countryId;
  final Company? company;

  /// [shown] of [all], as rows. [all] decides what is the same for every row:
  /// the Primary label only says something beside another contact, and the
  /// avatars are on every row or none (`PartyContactRow.showAvatars`).
  static List<Widget> rowsFor(
    BuildContext context, {
    required List<Contact> all,
    required List<Contact> shown,
    required String clientId,
    required String countryId,
    required Company? company,
  }) {
    final labelPrimary = all.length >= 2;
    final avatars = PartyContactRow.showAvatars(
      context,
      emails: all.map((c) => c.email),
    );
    final region = phoneDisplayRegion(context, countryId: countryId);
    return [
      for (final c in shown)
        ClientContactRow(
          c,
          clientId,
          company: company,
          labelPrimary: labelPrimary,
          avatar: avatars,
          phoneRegion: region,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => DetailRowStack(
    children: _ClientContactRows.rowsFor(
      context,
      all: contacts,
      shown: contacts,
      clientId: clientId,
      countryId: countryId,
      company: company,
    ),
  );
}

/// One client contact, as a [PartyContactRow]. Public so the record screen's
/// summary can lead with the primary contact using the very row the Contacts
/// card lists the others in.
///
/// This is the client half of the split that widget's doc describes: it turns
/// a [Contact] into strings and callbacks, and decides which actions exist.
///
/// **Action order** is Call, Email, Copy portal link, then Message and View
/// Portal. The row gives the first two available their own button, so a phone
/// gets Call + Email and a desktop with tap-to-call off gets Email + Copy
/// portal link — the two things a desktop user does with a contact.
class ClientContactRow extends StatelessWidget {
  const ClientContactRow(
    this.contact,
    this.clientId, {
    super.key,
    this.company,
    this.labelPrimary = false,
    this.avatar = false,
    this.phoneRegion,
  });

  final Contact contact;

  /// The country the number is read in for display (`phoneDisplayRegion`).
  final String? phoneRegion;
  final String clientId;

  /// Mark the primary contact "Primary" — true only where the client has two
  /// or more contacts worth showing (`PartyContactRow.isPrimary`).
  final bool labelPrimary;

  /// Lead with an initials avatar seeded on the contact's id
  /// (`PartyContactRow.showAvatars` decides, for the whole card).
  final bool avatar;

  /// For contact custom-field labels; null draws none.
  final Company? company;

  // `PhoneActionsScope` wraps the WHOLE row, not just the number: the Call /
  // Message actions are built here, one level above `PhoneNumberValue`'s own
  // scope, so without this they hold whatever the preference was when the card
  // was last built. A detail screen stays mounted behind `/settings/**`, so
  // flipping the switch there left a live Call button beside a number that had
  // already gone inert.
  @override
  Widget build(BuildContext context) => PhoneActionsScope(builder: _buildRow);

  Widget _buildRow(BuildContext context) {
    final subject = _contactSubject(context, contact);
    // Titled with the contact, filed against the client: this row is the one
    // place the app knows *which person* was rung.
    final CallLogTarget logTarget = (
      type: EntityType.client,
      id: clientId,
      subject: subject,
    );
    final dialable = canDialPhone(context, contact.phone);
    final hasEmail = mailtoUri(contact.email) != null;
    final hasPortal = contact.link.isNotEmpty;
    return PartyContactRow(
      name: '${contact.firstName} ${contact.lastName}'.trim(),
      email: contact.email,
      phone: contact.phone,
      isPrimary: labelPrimary && contact.isPrimary,
      avatarSeed: avatar ? _avatarSeed(contact) : null,
      phoneRegion: phoneRegion,
      phoneSubject: subject,
      clientId: clientId,
      logTarget: logTarget,
      pills: [
        // Labelled, where this used to be a bare red icon with a tooltip: an
        // unsubscribed contact is the answer to "why didn't they get it".
        if (contact.isLocked)
          PartyContactPill(label: context.tr('unsubscribed'), alert: true),
        // Its own key, not `cc_only`: that one is translated as "credit card
        // only" in the German, French and Dutch bundles (and is plain English
        // in every other), which on a contact row is simply wrong.
        if (contact.ccOnly)
          PartyContactPill(label: context.tr('contact_cc_only_label')),
      ],
      details: _details(context),
      actions: [
        PartyContactAction(
          icon: Icons.call_outlined,
          label: context.tr('call'),
          onTap: dialable
              ? () => callPhoneNumber(
                  context,
                  contact.phone,
                  subject: subject,
                  clientId: clientId,
                  logTarget: logTarget,
                )
              : null,
        ),
        PartyContactAction(
          icon: Icons.mail_outline,
          label: context.tr('email'),
          onTap: hasEmail ? () => composeEmail(context, contact.email) : null,
        ),
        PartyContactAction(
          // The record menu's portal-link item, for this contact: the same
          // words, and the share sheet on touch (`portal_link_action.dart`).
          icon: portalLinkButtonIcon(),
          label: portalLinkActionLabel(context, vendor: false),
          onTap: hasPortal
              ? () => sharePortalLink(
                  context,
                  vendor: false,
                  // The contact's own link, bare: View Portal below is the
                  // admin's way in (`openPortalAsContact`).
                  targets: [PortalLinkTarget(link: contact.link)],
                )
              : null,
        ),
        PartyContactAction(
          icon: Icons.sms_outlined,
          label: context.tr('send_sms'),
          onTap: dialable
              ? () => messagePhoneNumber(context, contact.phone)
              : null,
        ),
        PartyContactAction(
          icon: Icons.open_in_new,
          label: context.tr('view_portal'),
          onTap: hasPortal
              ? () => openPortalAsContact(
                  context,
                  target: PortalTarget.dashboard(
                    contactKey: contact.contactKey,
                  ),
                  fallbackLink: contact.link,
                )
              : null,
        ),
      ],
    );
  }

  /// Read-only extras: the last portal login, and any contact custom fields
  /// the company has labelled. `Services` is touched only when there is one of
  /// these to format, so the row still builds under a stub in tests.
  List<({String label, String value})> _details(BuildContext context) {
    final lastLogin = contact.lastLogin;
    final values = _customValuesOf(contact);
    final hasCustom = company != null && values.any((v) => v.isNotEmpty);
    if (lastLogin == null && !hasCustom) return const [];
    final services = context.read<Services>();
    final formatter = services.formatterIfReady(
      services.auth.session.value?.currentCompanyId ?? '',
    );
    return [
      // The local calendar day, as the header does for created/updated.
      if (lastLogin != null && formatter != null)
        (
          label: context.tr('last_login'),
          value: formatter.date(
            lastLogin.toLocal().toIso8601String().split('T').first,
          ),
        ),
      if (hasCustom)
        ...customFieldDetailRows(
          company: company,
          prefix: 'contact',
          values: values,
          formatter: formatter,
          yes: context.tr('yes'),
          no: context.tr('no'),
        ),
    ];
  }
}

/// The contact's id; an unsaved one (no id yet) falls back to its address,
/// so the colour is still the contact's own rather than one shared by all.
String _avatarSeed(Contact contact) => contact.id.isNotEmpty
    ? contact.id
    : '${contact.email}|${contact.firstName} ${contact.lastName}';

/// Who the confirmation prompt names when this contact is called. Falls back
/// through name → email → the client-level "blank contact" label, so the
/// dialog never asks the user to confirm calling nobody.
String _contactSubject(BuildContext context, Contact contact) {
  final name = ('${contact.firstName} ${contact.lastName}').trim();
  if (name.isNotEmpty) return name;
  if (contact.email.isNotEmpty) return contact.email;
  return context.tr('no_name_fallback');
}
