import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show Bidi;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/services.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/clients/business_card_fill.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/document_capture.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';
import 'package:admin/ui/core/widgets/icon_label_tile.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/utils/bidi.dart';
import 'package:admin/utils/file_type.dart';

/// Where a card photo comes from.
enum CardPhotoSource { camera, photos, files }

/// The icon "business card" wears everywhere: a card with a person on it.
const IconData kBusinessCardIcon = Icons.contact_mail_outlined;

/// One country the review can name: the app's id, its ISO2 code, its name.
typedef CardCountry = ({String id, String iso2, String name});

/// Scan business card from New Client (`docs/business-card-ocr.md`): the
/// Camera / Photos / Files sheet with its one tip, then the review over the
/// form. The photo is the review's to release unless it is attached.
Future<void> scanBusinessCard(
  BuildContext context,
  ClientEditViewModel vm,
) async {
  final intake = intakeOf(context);
  final from = await showBusinessCardCaptureSheet(context);
  if (from == null || !context.mounted) return;
  final photo = await pickBusinessCardPhoto(context, from);
  if (photo == null) return;
  if (!context.mounted) {
    unawaited(releaseCapturedPhotos(intake, [photo]));
    return;
  }
  await showBusinessCardReview(context, vm: vm, photo: photo);
}

/// The "Scan business card" sheet: one line of advice and the three tiles
/// the Documents card uses. Resolves to the tile picked; the picker runs
/// after the sheet has closed, from the form's context.
Future<CardPhotoSource?> showBusinessCardCaptureSheet(BuildContext context) {
  return showModalBottomSheet<CardPhotoSource>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) {
      final tokens = sheetContext.inTheme;
      Widget tile(CardPhotoSource s, IconData icon, String key) => Expanded(
        child: IconLabelTile(
          icon: icon,
          label: sheetContext.tr(key),
          onTap: () => Navigator.of(sheetContext).pop(s),
        ),
      );
      return Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          InSpacing.lg(sheetContext),
          0,
          InSpacing.lg(sheetContext),
          InSpacing.lg(sheetContext),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              headingLevel: 1,
              child: Text(
                sheetContext.tr('scan_business_card'),
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: InSpacing.xs),
            Text(
              sheetContext.tr('business_card_tip'),
              style: TextStyle(color: tokens.ink2),
            ),
            SizedBox(height: InSpacing.md(sheetContext)),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  tile(
                    CardPhotoSource.camera,
                    Icons.photo_camera_outlined,
                    'photo_source_camera',
                  ),
                  const SizedBox(width: InSpacing.sm),
                  tile(
                    CardPhotoSource.photos,
                    Icons.photo_library_outlined,
                    'photo_source_photos',
                  ),
                  const SizedBox(width: InSpacing.sm),
                  tile(
                    CardPhotoSource.files,
                    Icons.insert_drive_file_outlined,
                    'photo_source_files',
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// One photo (or PDF) of a card from [from]; null when the user backed out.
/// A camera or library photo is the app's own copy (`shared_intake/`); a
/// file picked from Files is the user's and is never deleted.
Future<UploadSource?> pickBusinessCardPhoto(
  BuildContext context,
  CardPhotoSource from,
) async {
  switch (from) {
    case CardPhotoSource.camera:
      final shots = await captureDocumentPhoto(context);
      return shots.isEmpty ? null : shots.first;
    case CardPhotoSource.photos:
      final picked = await pickGalleryPhotos(context, multiple: false);
      return picked.isEmpty ? null : picked.first;
    case CardPhotoSource.files:
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const [
          'jpg',
          'jpeg',
          'png',
          'heic',
          'heif',
          'webp',
          'pdf',
        ],
      );
      if (file == null) return null;
      final sources = await uploadSourcesFromPicked([file]);
      return sources.isEmpty ? null : sources.first;
  }
}

/// The review over New Client: reads [photo] and shows what it found.
Future<void> showBusinessCardReview(
  BuildContext context, {
  required ClientEditViewModel vm,
  required UploadSource photo,
}) {
  final services = context.read<Services>();
  final scanner = context.read<BusinessCardScanner?>();
  final intake = intakeOf(context);
  final countries = [
    for (final c in services.statics.countries.values)
      (id: c.id, iso2: c.iso2.toUpperCase(), name: c.name),
  ];
  final canAttach =
      vm.acceptsDocuments &&
      (services.auth.session.value?.canAttachDocuments ?? false);
  return showModalBottomSheet<void>(
    context: context,
    anchorPoint: foldAnchorPoint(context),
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => BusinessCardReview(
      vm: vm,
      photo: photo,
      read: (p) async => scanner?.scan(p),
      findExisting: scanner == null
          ? null
          : (scan) => scanner.findExisting(vm.companyId, scan),
      countries: countries,
      canAttach: canAttach,
      retake: () => pickBusinessCardPhoto(context, CardPhotoSource.camera),
      pickPhoto: () => pickBusinessCardPhoto(context, CardPhotoSource.photos),
      release: (sources) => releaseCapturedPhotos(intake, sources),
      openClient: (id) async {
        Navigator.of(sheetContext).pop();
        if (!context.mounted) return;
        if (!await services.unsavedChangesGuard.confirmIfDirty(context)) {
          return;
        }
        if (context.mounted) GoRouter.of(context).go('/clients/$id');
      },
    ),
  );
}

/// The fields Use as and Change field offer, in the form's order. Never the
/// VAT or ID number (a digit misread is worse than blank), never Country
/// (the card's country is a code, not a line).
const kCardUseAsFields = [
  CardField.name,
  CardField.phone,
  CardField.website,
  CardField.address1,
  CardField.address2,
  CardField.city,
  CardField.state,
  CardField.postalCode,
  CardField.firstName,
  CardField.lastName,
  CardField.email,
  CardField.contactPhone,
  CardField.privateNotes,
];

/// A field's label key, as the form names it — except the contact's phone,
/// which "Contact Phone" tells apart from the client's in a menu.
String cardFieldLabelKey(CardField f, {bool inMenu = false}) => switch (f) {
  CardField.name => 'name',
  CardField.phone => 'phone',
  CardField.website => 'website',
  CardField.address1 => 'address1',
  CardField.address2 => 'address2',
  CardField.city => 'city',
  CardField.state => 'state',
  CardField.postalCode => 'postal_code',
  CardField.country => 'country',
  CardField.firstName => 'first_name',
  CardField.lastName => 'last_name',
  CardField.email => 'email',
  CardField.contactPhone => inMenu ? 'contact_phone' : 'phone',
  CardField.privateNotes => 'private_notes',
};

bool _isValueText(CardField f) =>
    f == CardField.phone ||
    f == CardField.contactPhone ||
    f == CardField.email ||
    f == CardField.website ||
    f == CardField.postalCode;

/// "Read from business card": the photo, a row per form field (grouped
/// Client / Contact, the address one group), the lines no field took with
/// Use as, the attach checkbox, and Fill in N fields.
class BusinessCardReview extends StatefulWidget {
  const BusinessCardReview({
    super.key,
    required this.vm,
    required this.photo,
    required this.read,
    required this.countries,
    required this.canAttach,
    required this.retake,
    required this.pickPhoto,
    required this.release,
    this.findExisting,
    this.openClient,
  });

  final ClientEditViewModel vm;
  final UploadSource photo;
  final Future<BusinessCardScan?> Function(UploadSource photo) read;
  final Future<CardExistingClient?> Function(BusinessCardScan scan)?
  findExisting;
  final List<CardCountry> countries;

  /// The form takes documents ([ClientEditViewModel.acceptsDocuments]) on a
  /// plan that keeps them: the attach checkbox shows.
  final bool canAttach;
  final Future<UploadSource?> Function() retake;
  final Future<UploadSource?> Function() pickPhoto;

  /// Hands photos the review did not keep back to the app's folder.
  final Future<void> Function(List<UploadSource> sources) release;
  final void Function(String clientId)? openClient;

  @override
  State<BusinessCardReview> createState() => _BusinessCardReviewState();
}

enum _Phase { reading, review, empty }

class _BusinessCardReviewState extends State<BusinessCardReview> {
  late UploadSource _photo = widget.photo;
  final List<UploadSource> _photos = [];
  Uint8List? _bytes;
  bool _isPdf = false;
  _Phase _phase = _Phase.reading;

  /// Bumped by every read: a result for an older one is dropped.
  int _generation = 0;

  final Map<CardField, String> _values = {};
  final Map<CardField, CardNote> _notes = {};
  final Set<CardField> _ticked = {};
  final List<String> _noteLines = [];
  bool _noteTicked = true;
  final List<String> _leftovers = [];
  int _found = 0;
  bool _attach = false;
  bool _attached = false;
  CardExistingClient? _existing;

  @override
  void initState() {
    super.initState();
    _photos.add(_photo);
    unawaited(_read());
  }

  @override
  void dispose() {
    // A photo the client did not keep is handed back (a card is someone's
    // personal data); one picked from Files is the user's and is skipped.
    final kept = _attached ? _photo : null;
    final release = [
      for (final p in _photos)
        if (!identical(p, kept)) p,
    ];
    if (release.isNotEmpty) unawaited(widget.release(release));
    super.dispose();
  }

  Future<void> _read() async {
    final gen = ++_generation;
    setState(() {
      _phase = _Phase.reading;
      _bytes = null;
    });
    final photo = _photo;
    try {
      final length = await photo.length();
      final head = await photo.readRange(0, length < 12 ? length : 12);
      final pdf = isPdf(head);
      final bytes = pdf ? null : await photo.readRange(0, length);
      if (!mounted || gen != _generation) return;
      setState(() {
        _isPdf = pdf;
        _bytes = bytes;
      });
    } catch (_) {
      // No preview; the read below says whether it could be read.
    }
    final scan = await widget.read(photo);
    if (!mounted || gen != _generation) return;
    if (scan == null || scan.values.isEmpty && scan.leftovers.isEmpty) {
      setState(() => _phase = _Phase.empty);
      return;
    }
    _adopt(scan);
    final find = widget.findExisting;
    if (find != null && scan.values.isNotEmpty) {
      final existing = await find(scan);
      if (mounted && gen == _generation) {
        setState(() => _existing = existing);
      }
    }
  }

  void _adopt(BusinessCardScan scan) {
    setState(() {
      _phase = _Phase.review;
      _values
        ..clear()
        ..addAll({
          for (final MapEntry(:key, :value) in scan.values.entries)
            key: value.text,
        });
      _notes
        ..clear()
        ..addAll({
          for (final MapEntry(:key, :value) in scan.values.entries)
            if (value.note != null) key: value.note!,
        });
      _leftovers
        ..clear()
        ..addAll(scan.leftovers);
      _noteLines.clear();
      _found = scan.values.length;
      _existing = null;
      // Blank fields start ticked; a field that already has a value waits
      // for the user to tick it.
      final target = _target();
      _ticked
        ..clear()
        ..addAll([
          for (final f in _values.keys)
            if (cardFieldIsBlank(widget.vm.draft, f, _indexFor(f, target))) f,
        ]);
      if (_values[CardField.country] case final iso?
          when _countryFor(iso) == null) {
        _ticked.remove(CardField.country);
      }
    });
  }

  CardContactTarget _target() =>
      cardContactTarget(widget.vm.draft.contacts, _values);

  int? _indexFor(CardField f, CardContactTarget target) {
    if (!f.isContact) return null;
    final i = target.index;
    return i == null || i < 0 ? null : i;
  }

  CardCountry? _countryFor(String iso2) {
    for (final c in widget.countries) {
      if (c.iso2 == iso2.toUpperCase()) return c;
    }
    return null;
  }

  String _countryNameForId(String id) {
    for (final c in widget.countries) {
      if (c.id == id) return c.name;
    }
    return id;
  }

  /// The form fields Fill would change.
  int get _fillCount =>
      _ticked.where(_values.containsKey).length +
      (_noteTicked && _noteLines.isNotEmpty ? 1 : 0);

  Future<void> _retake(Future<UploadSource?> Function() pick) async {
    final next = await pick();
    if (next == null || !mounted) {
      if (next != null) unawaited(widget.release([next]));
      return;
    }
    setState(() {
      _photo = next;
      _photos.add(next);
      _attach = false;
    });
    await _read();
  }

  void _move(String text, CardField to, {CardField? from, int? leftover}) {
    setState(() {
      if (from != null) {
        _values.remove(from);
        _ticked.remove(from);
        _notes.remove(from);
      }
      if (leftover != null && leftover < _leftovers.length) {
        _leftovers.removeAt(leftover);
      }
      if (to == CardField.privateNotes) {
        _noteLines.add(text);
        _noteTicked = true;
        return;
      }
      final displaced = _values[to];
      if (displaced != null) _leftovers.add(displaced);
      _values[to] = text;
      _notes.remove(to);
      _ticked.add(to);
    });
  }

  void _fill() {
    final chosen = <CardField, String>{
      for (final f in _ticked)
        if (_values[f] case final v?) f: v,
    };
    var countryId = '';
    if (chosen[CardField.country] case final iso?) {
      countryId = _countryFor(iso)?.id ?? '';
    }
    if (_noteTicked && _noteLines.isNotEmpty) {
      chosen[CardField.privateNotes] = _noteLines.join('\n');
    }
    widget.vm.applyBusinessCard(
      chosen,
      notes: _notes,
      countryId: countryId,
      // The contact the rows were shown against, from every value read.
      target: _target(),
    );
    if (_attach && widget.canAttach) {
      _attached = widget.vm.addDocuments([_photo]);
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final pad = InSpacing.lg(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(pad, 0, InSpacing.sm, 0),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  headingLevel: 1,
                  child: Text(
                    context.tr('read_from_business_card'),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (_phase != _Phase.reading)
                TextButton.icon(
                  onPressed: () => _retake(widget.retake),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: Text(context.tr('retake')),
                ),
            ],
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsetsDirectional.fromSTEB(
              pad,
              InSpacing.sm,
              pad,
              pad,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _photoView(context),
                ...switch (_phase) {
                  _Phase.reading => [
                    const SizedBox(height: InSpacing.sm),
                    Semantics(
                      label: context.tr('reading_business_card'),
                      child: const LinearProgressIndicator(minHeight: 3),
                    ),
                  ],
                  _Phase.empty => [
                    SizedBox(height: InSpacing.md(context)),
                    Text(
                      '${context.tr('card_no_text')} '
                      '${context.tr('card_qr_only')}',
                      style: TextStyle(color: tokens.ink2),
                    ),
                    const SizedBox(height: InSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(64, 40),
                            ),
                            onPressed: () => _retake(widget.retake),
                            icon: const Icon(Icons.photo_camera_outlined),
                            label: Text(context.tr('retake')),
                          ),
                        ),
                        SizedBox(width: InSpacing.md(context)),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(64, 40),
                            ),
                            onPressed: () => _retake(widget.pickPhoto),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: Text(context.tr('photo_source_photos')),
                          ),
                        ),
                      ],
                    ),
                  ],
                  _Phase.review => _review(context),
                },
              ],
            ),
          ),
        ),
        _actions(context),
      ],
    );
  }

  Widget _photoView(BuildContext context) {
    final tokens = context.inTheme;
    final bytes = _bytes;
    final Widget content;
    if (bytes != null) {
      content = Image.memory(
        bytes,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => _photoPlaceholder(context),
      );
    } else {
      content = _photoPlaceholder(context);
    }
    final box = ClipRRect(
      borderRadius: BorderRadius.circular(InRadii.r2),
      child: ColoredBox(
        color: tokens.surfaceAlt,
        child: SizedBox(height: 180, width: double.infinity, child: content),
      ),
    );
    if (bytes == null) return ExcludeSemantics(child: box);
    return Semantics(
      button: true,
      label: context.tr('zoom'),
      excludeSemantics: true,
      onTap: () => _zoom(context, bytes),
      child: GestureDetector(onTap: () => _zoom(context, bytes), child: box),
    );
  }

  Widget _photoPlaceholder(BuildContext context) => Center(
    child: Icon(
      _isPdf ? Icons.picture_as_pdf_outlined : kBusinessCardIcon,
      size: 40,
      color: context.inTheme.ink3,
    ),
  );

  void _zoom(BuildContext context, Uint8List bytes) {
    unawaited(
      showDialog<void>(
        context: context,
        anchorPoint: foldAnchorPoint(context),
        builder: (dialogContext) => Dialog.fullscreen(
          backgroundColor: Colors.black,
          child: Stack(
            children: [
              Positioned.fill(
                child: InteractiveViewer(
                  maxScale: 6,
                  child: Center(child: Image.memory(bytes)),
                ),
              ),
              PositionedDirectional(
                top: InSpacing.sm,
                end: InSpacing.sm,
                child: SafeArea(
                  child: IconButton(
                    color: Colors.white,
                    tooltip: dialogContext.tr('close'),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _review(BuildContext context) {
    final tokens = context.inTheme;
    final target = _target();
    final draft = widget.vm.draft;
    Widget row(CardField f, {bool nested = false}) {
      final value = _values[f]!;
      final index = _indexFor(f, target);
      final blank = cardFieldIsBlank(draft, f, index);
      final current = cardFieldValue(draft, f, index);
      final shown = f == CardField.country
          ? (_countryFor(value)?.name ?? value)
          : value;
      final note = switch (_notes[f]) {
        CardNote.countryInferred => context.tr('card_country_inferred'),
        CardNote.nameSplit => context.tr('card_name_split'),
        null => null,
      };
      final usable = f != CardField.country || _countryFor(value) != null;
      return _CardRow(
        key: ValueKey(f),
        label: context.tr(cardFieldLabelKey(f)),
        value: shown,
        ltr: _isValueText(f),
        nested: nested,
        ticked: _ticked.contains(f),
        onTicked: usable
            ? (v) => setState(() => v ? _ticked.add(f) : _ticked.remove(f))
            : null,
        note: note,
        warning: _notes[f] == CardNote.nameSplit,
        formHas: blank
            ? null
            : context.tr('form_has_replace', {
                'value': f == CardField.country
                    ? _countryNameForId(current)
                    : _isValueText(f) &&
                          Directionality.of(context) == TextDirection.rtl
                    ? ltrIsolate(current.trim())
                    : current.trim(),
              }),
        menu: f == CardField.country
            ? null
            : _UseAsMenu(
                exclude: f,
                tooltip: context.tr('change_field_for', {'value': value}),
                icon: true,
                onSelected: (to) => _move(value, to, from: f),
              ),
      );
    }

    const client = [CardField.name, CardField.phone, CardField.website];
    const address = [
      CardField.address1,
      CardField.address2,
      CardField.city,
      CardField.state,
      CardField.postalCode,
      CardField.country,
    ];
    const contact = [
      CardField.firstName,
      CardField.lastName,
      CardField.email,
      CardField.contactPhone,
    ];
    final addressParts = address.where(_values.containsKey).toList();
    final hasClient =
        client.any(_values.containsKey) ||
        addressParts.isNotEmpty ||
        _noteLines.isNotEmpty;
    final hasContact = contact.any(_values.containsKey);
    final partial = _found > 0 && _found <= 2 && _leftovers.isNotEmpty;

    final addressTicked = addressParts.where(_ticked.contains).length;
    return [
      const SizedBox(height: InSpacing.xs),
      Text(
        context.tr('card_fill_rule'),
        style: TextStyle(color: tokens.ink2, fontSize: 12.5),
      ),
      if (_existing case final e?) ...[
        const SizedBox(height: InSpacing.sm),
        _Notice(
          text: e.email == null
              ? context.tr('maybe_existing_client_name', {'name': e.name})
              : context.tr('maybe_existing_client', {
                  'name': e.name,
                  'email': e.email!,
                }),
          action: widget.openClient == null
              ? null
              : TextButton(
                  onPressed: () => widget.openClient!(e.id),
                  child: Text(context.tr('open')),
                ),
        ),
      ],
      // Words but no value ("Scan me" over a QR code): say why nothing can
      // be filled.
      if (_found == 0) ...[
        const SizedBox(height: InSpacing.sm),
        Text(
          '${context.tr('card_found_none')} ${context.tr('card_qr_only')}',
          style: TextStyle(color: tokens.ink2),
        ),
      ],
      if (partial) ...[
        const SizedBox(height: InSpacing.sm),
        Text(
          _found == 1
              ? context.tr('card_found_one')
              : context.tr('card_found_partial', {'count': '$_found'}),
          style: TextStyle(color: tokens.ink2),
        ),
      ],
      if (hasClient) ...[
        _SectionHeading(context.tr('client')),
        for (final f in client)
          if (_values.containsKey(f)) row(f),
        if (addressParts.isNotEmpty) ...[
          _CardRow(
            label: context.tr('address'),
            value: '',
            bold: true,
            ticked: addressTicked == 0
                ? false
                : addressTicked == addressParts.length
                ? true
                : null,
            onTicked: (_) => setState(() {
              if (addressTicked == addressParts.length) {
                _ticked.removeAll(addressParts);
              } else {
                _ticked.addAll([
                  for (final f in addressParts)
                    if (f != CardField.country ||
                        _countryFor(_values[f]!) != null)
                      f,
                ]);
              }
            }),
          ),
          for (final f in addressParts) row(f, nested: true),
        ],
        if (_noteLines.isNotEmpty)
          _CardRow(
            key: const ValueKey(CardField.privateNotes),
            label: context.tr('private_notes'),
            // Isolated for the eye only: `_noteLines` is what is saved.
            value: Directionality.of(context) == TextDirection.rtl
                ? [
                    for (final l in _noteLines)
                      Bidi.hasAnyRtl(l) ? l : ltrIsolate(l),
                  ].join('\n')
                : _noteLines.join('\n'),
            ticked: _noteTicked,
            onTicked: (v) => setState(() => _noteTicked = v),
          ),
      ],
      if (hasContact) ...[
        _SectionHeading(context.tr('contact')),
        for (final f in contact)
          if (_values.containsKey(f)) row(f),
      ],
      if (_leftovers.isNotEmpty) ...[
        _SectionHeading(context.tr('also_on_card')),
        for (final (i, line) in _leftovers.indexed)
          Padding(
            key: ValueKey('leftover-$i-$line'),
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                const SizedBox(width: 48),
                // Often a second phone or a fax.
                Expanded(child: LtrText(line, keepRtlScript: true)),
                _UseAsMenu(
                  tooltip: context.tr('use_as'),
                  onSelected: (to) => _move(line, to, leftover: i),
                ),
              ],
            ),
          ),
      ],
      if (widget.canAttach) ...[
        Divider(height: InSpacing.xl, color: tokens.border),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _attach,
          onChanged: (v) => setState(() => _attach = v ?? false),
          title: Text(context.tr('save_card_photo')),
          subtitle: Text(
            context.tr('uploaded_on_save'),
            style: TextStyle(color: tokens.ink3, fontSize: 12),
          ),
        ),
      ],
    ];
  }

  Widget _actions(BuildContext context) {
    final tokens = context.inTheme;
    final count = _fillCount;
    final canFill = _phase == _Phase.review && count > 0;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: Padding(
        padding: EdgeInsets.all(InSpacing.lg(context)),
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 40),
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(context.tr('cancel')),
              ),
            ),
            SizedBox(width: InSpacing.md(context)),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
                onPressed: canFill ? _fill : null,
                child: Text(
                  count == 1
                      ? context.tr('fill_in_one_field')
                      : context.tr('fill_in_fields', {'count': '$count'}),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsetsDirectional.only(
      top: InSpacing.lg(context),
      bottom: InSpacing.xs,
    ),
    child: Semantics(
      header: true,
      headingLevel: 2,
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: context.inTheme.ink2,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
    ),
  );
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return Container(
      decoration: BoxDecoration(
        color: tokens.accentSoft,
        borderRadius: BorderRadius.circular(InRadii.r2),
      ),
      padding: const EdgeInsetsDirectional.fromSTEB(
        InSpacing.sm,
        InSpacing.xs,
        InSpacing.xs,
        InSpacing.xs,
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: tokens.ink2),
          const SizedBox(width: InSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(color: tokens.ink)),
          ),
          ?action,
        ],
      ),
    );
  }
}

/// One review row: a checkbox, the field's label, the value as it will
/// land, a note under it, and Change field. One screen-reader node for the
/// first four ("Name, Northwind Design Co., will be filled").
class _CardRow extends StatelessWidget {
  const _CardRow({
    super.key,
    required this.label,
    required this.value,
    required this.ticked,
    required this.onTicked,
    this.ltr = false,
    this.nested = false,
    this.bold = false,
    this.note,
    this.warning = false,
    this.formHas,
    this.menu,
  });

  final String label;
  final String value;

  /// Null: some of a group are ticked.
  final bool? ticked;
  final ValueChanged<bool>? onTicked;
  final bool ltr;
  final bool nested;
  final bool bold;
  final String? note;
  final bool warning;
  final String? formHas;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    // Large text: the label stacks above the value.
    final stacked = MediaQuery.textScalerOf(context).scale(10) >= 13;
    final labelText = Text(
      label,
      style: TextStyle(
        color: bold ? tokens.ink : tokens.ink2,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    final valueStyle = TextStyle(color: tokens.ink);
    final valueText = ltr
        ? LtrText(value, style: valueStyle)
        : Text(value, style: valueStyle);
    final lines = <Widget>[
      if (value.isNotEmpty) valueText,
      if (note != null)
        Text(
          note!,
          style: TextStyle(
            color: warning ? tokens.warning : tokens.ink3,
            fontSize: 12,
            fontWeight: warning ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      if (formHas != null)
        Text(formHas!, style: TextStyle(color: tokens.ink3, fontSize: 12)),
    ];
    final body = stacked || value.isEmpty
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [labelText, ...lines],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: nested ? 96 : 104, child: labelText),
              const SizedBox(width: InSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: lines,
                ),
              ),
            ],
          );
    final state = ticked ?? false
        ? context.tr('card_will_fill')
        : context.tr('card_not_filled');
    final spoken = [
      label,
      if (value.isNotEmpty) value,
      if (value.isNotEmpty) state,
      ?note,
      ?formHas,
    ].join(', ');
    final toggle = onTicked == null
        ? null
        : () => onTicked!(!(ticked ?? false));
    return Padding(
      padding: EdgeInsetsDirectional.only(start: nested ? 20 : 0),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Semantics(
                label: spoken,
                checked: ticked ?? false,
                mixed: ticked == null,
                enabled: onTicked != null,
                onTap: toggle,
                excludeSemantics: true,
                child: InkWell(
                  onTap: toggle,
                  borderRadius: BorderRadius.circular(InRadii.r1),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Checkbox(
                          value: ticked,
                          tristate: ticked == null,
                          onChanged: onTicked == null ? null : (_) => toggle!(),
                        ),
                        const SizedBox(width: InSpacing.xs),
                        Expanded(child: body),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            ?menu,
          ],
        ),
      ),
    );
  }
}

/// Use as / Change field: the fields a line can go to. A route, so Android's
/// back closes it.
class _UseAsMenu extends StatelessWidget {
  const _UseAsMenu({
    required this.tooltip,
    required this.onSelected,
    this.exclude,
    this.icon = false,
  });

  final String tooltip;
  final ValueChanged<CardField> onSelected;
  final CardField? exclude;

  /// The trailing ⇄ of an assigned row; else the "Use as ▾" button.
  final bool icon;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return PopupMenuButton<CardField>(
      tooltip: tooltip,
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final f in kCardUseAsFields)
          if (f != exclude)
            PopupMenuItem(
              value: f,
              child: Text(context.tr(cardFieldLabelKey(f, inMenu: true))),
            ),
      ],
      icon: icon ? const Icon(Icons.swap_horiz, size: 20) : null,
      // A 44 px target on touch (docs/touch-targets.md).
      style: icon
          ? IconButton.styleFrom(
              minimumSize: const Size.square(InSizes.touchTarget),
            )
          : null,
      child: icon
          ? null
          : Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsetsDirectional.fromSTEB(12, 0, 8, 0),
              decoration: BoxDecoration(
                border: Border.all(color: tokens.border),
                borderRadius: BorderRadius.circular(InRadii.r2),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.tr('use_as')),
                  const Icon(Icons.arrow_drop_down),
                ],
              ),
            ),
    );
  }
}
