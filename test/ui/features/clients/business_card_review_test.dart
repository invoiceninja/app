import 'dart:async';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/client_repository.dart';
import 'package:admin/data/services/clients_api.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/domain/clients/business_card_parser.dart';
import 'package:admin/domain/clients/business_card_scanner.dart';
import 'package:admin/ui/features/clients/view_models/client_edit_view_model.dart';
import 'package:admin/ui/features/clients/widgets/edit/business_card_review.dart';

import '../../../_localization_helper.dart';

class _NoopApi implements ClientsApi {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('Unexpected API call: ${invocation.memberName}');
}

/// The "Read from business card" review (`docs/business-card-ocr.md`): its
/// reading, review and no-text states, the tick rules, Use as, the attach
/// checkbox, and how it reads at large text and to a screen reader.
void main() {
  late AppDatabase db;
  late ClientRepository repo;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    repo = ClientRepository(db: db, api: _NoopApi());
  });
  tearDown(() => db.close());

  const scan = BusinessCardScan(
    values: {
      CardField.name: CardValue('Northwind Design Co.'),
      CardField.phone: CardValue('415 555 0132'),
      CardField.address1: CardValue('1200 Market Street'),
      CardField.city: CardValue('San Francisco'),
      CardField.state: CardValue('CA'),
      CardField.postalCode: CardValue('94103'),
      CardField.country: CardValue('US', note: CardNote.countryInferred),
      CardField.firstName: CardValue('Maria'),
      CardField.lastName: CardValue('van der Berg'),
      CardField.email: CardValue('maria@northwind.design'),
    },
    leftovers: ['Creative Director'],
  );

  final photo = BytesUploadSource(Uint8List(0), 'card.jpg');

  Future<({List<List<UploadSource>> released})> open(
    WidgetTester tester,
    ClientEditViewModel vm, {
    Future<BusinessCardScan?> Function(UploadSource)? read,
    bool canAttach = false,
    Future<CardExistingClient?> Function(BusinessCardScan)? findExisting,
    double textScale = 1,
    bool settle = true,
  }) async {
    await tester.binding.setSurfaceSize(const Size(400, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final released = <List<UploadSource>>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        theme: buildInTheme(InTheme.light),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => BusinessCardReview(
                  vm: vm,
                  photo: photo,
                  read: read ?? (_) async => scan,
                  findExisting: findExisting,
                  countries: const [
                    (id: '840', iso2: 'US', name: 'United States'),
                  ],
                  canAttach: canAttach,
                  retake: () async => null,
                  pickPhoto: () async => null,
                  release: (sources) async => released.add(sources),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // The reading bar animates for as long as the read takes.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    return (released: released);
  }

  testWidgets('reading: the progress bar and Cancel, Fill disabled', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    final pending = Completer<BusinessCardScan?>();
    final r = await open(
      tester,
      vm,
      read: (_) => pending.future,
      settle: false,
    );
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // A read that lands after the sheet closed is dropped.
    pending.complete(scan);
    await tester.pump();
    expect(vm.draft.name, '');
    expect(r.released.single, [photo]);
  });

  testWidgets('every blank field starts ticked; Fill fills them in one go', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    var notified = 0;
    vm.addListener(() => notified++);
    final r = await open(tester, vm);
    expect(find.text('Read from business card'), findsOneWidget);
    expect(
      find.text('Not printed: from the state and postal code.'),
      findsOneWidget,
    );
    expect(find.text('Fill in 10 fields'), findsOneWidget);
    await tester.tap(find.text('Fill in 10 fields'));
    await tester.pumpAndSettle();
    expect(notified, 1);
    expect(vm.draft.name, 'Northwind Design Co.');
    expect(vm.draft.countryId, '840');
    expect(vm.draft.contacts.single.lastName, 'van der Berg');
    expect(vm.cardMarker(CardField.name), isNotNull);
    expect(vm.cardMarker(CardField.country)?.note, CardNote.countryInferred);
    // Not attached: the photo is handed back.
    expect(r.released.single, [photo]);
  });

  testWidgets('a field the form already has starts unticked, and a tick '
      'replaces it', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co')
      ..setName('Northwind');
    addTearDown(vm.dispose);
    await open(tester, vm);
    expect(
      find.text('The form has "Northwind". Tick to replace it.'),
      findsOneWidget,
    );
    expect(find.text('Fill in 9 fields'), findsOneWidget);
    await tester.tap(find.text('Northwind Design Co.'));
    await tester.pump();
    await tester.tap(find.text('Fill in 10 fields'));
    await tester.pumpAndSettle();
    expect(vm.draft.name, 'Northwind Design Co.');
  });

  testWidgets('Use as moves a line into a field; what it displaces is left '
      'over', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm);
    await tester.tap(find.text('Use as'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name').last);
    await tester.pumpAndSettle();
    // Creative Director is the name now; Northwind is left over.
    expect(find.text('Creative Director'), findsOneWidget);
    expect(find.text('Northwind Design Co.'), findsOneWidget);
    await tester.tap(find.textContaining('Fill in'));
    await tester.pumpAndSettle();
    expect(vm.draft.name, 'Creative Director');
  });

  testWidgets('Use as Private Notes adds the line to the notes', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm);
    await tester.tap(find.text('Use as'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Private Notes').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fill in 11 fields'));
    await tester.pumpAndSettle();
    expect(vm.draft.privateNotes, '<p>Creative Director</p>');
  });

  testWidgets('the attach checkbox: hidden where the form takes no files', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm);
    expect(find.text('Save the card photo with this client'), findsNothing);
  });

  testWidgets('the attach checkbox: off by default; ticked, the photo is a '
      'pending document and is not released', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    final r = await open(tester, vm, canAttach: true);
    expect(find.text('Uploaded when you save.'), findsOneWidget);
    final box = find.byType(CheckboxListTile);
    expect(tester.widget<CheckboxListTile>(box).value, isFalse);
    await tester.tap(box);
    await tester.pump();
    await tester.tap(find.textContaining('Fill in'));
    await tester.pumpAndSettle();
    expect(vm.documents, [photo]);
    expect(r.released, isEmpty);
  });

  testWidgets('no text: says so, offers Retake and Photos, never a dead end', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm, read: (_) async => const BusinessCardScan());
    expect(
      find.text(
        'No text found on this card. A sharper, straighter photo usually '
        'works. If the card has only a QR code, type the details instead.',
      ),
      findsOneWidget,
    );
    expect(find.text('Retake'), findsWidgets);
    expect(find.text('Photos'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(BusinessCardReview), findsNothing);
  });

  testWidgets('a partial read says so', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(
      tester,
      vm,
      read: (_) async => const BusinessCardScan(
        values: {CardField.email: CardValue('ann@acme.io')},
        leftovers: ['Ann', 'Acme'],
      ),
    );
    expect(
      find.text('Found 1 value. The rest of the card is listed below.'),
      findsOneWidget,
    );
  });

  testWidgets('words but no value (a QR code with "Scan me"): it says why '
      'nothing can be filled', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(
      tester,
      vm,
      read: (_) async => const BusinessCardScan(leftovers: ['Scan me']),
    );
    expect(
      find.text(
        "No values for the form were found. The card's text is listed below. "
        'If the card has only a QR code, type the details instead.',
      ),
      findsOneWidget,
    );
    expect(find.text('Scan me'), findsOneWidget);
  });

  testWidgets('maybe already a client: a notice with Open', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(
      tester,
      vm,
      findExisting: (_) async =>
          (id: 'c1', name: 'Northwind', email: 'maria@northwind.design'),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Northwind may already be a client: maria@northwind.design is one '
        'of its contacts.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Change field is a 44 px target with a label naming the value', (
    tester,
  ) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm);
    final button = find.byTooltip('Change field for Northwind Design Co.');
    expect(button, findsOneWidget);
    final size = tester.getSize(button);
    expect(size.width, greaterThanOrEqualTo(44));
    expect(size.height, greaterThanOrEqualTo(44));
  });

  testWidgets('a row is one screen-reader node: label, value, state', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm);
    expect(
      find.bySemanticsLabel('Name, Northwind Design Co., will be filled'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Country, United States, will be filled, Not printed'),
      ),
      findsOneWidget,
    );
    handle.dispose();
  });

  testWidgets('large text: the label stacks above the value', (tester) async {
    final vm = ClientEditViewModel(repo: repo, companyId: 'co');
    addTearDown(vm.dispose);
    await open(tester, vm, textScale: 1.5);
    final label = tester.getTopLeft(find.text('Phone').first);
    final value = tester.getTopLeft(find.text('415 555 0132'));
    expect(value.dy, greaterThan(label.dy));
    expect(tester.takeException(), isNull);
  });
}
