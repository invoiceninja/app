import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/api_exception.dart';
import 'package:admin/domain/after_emailing.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/sync/entity_type.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/domain/sync/sync_dispatcher.dart';

// After Emailing an Invoice (docs/after-emailing.md): what sets it off, what
// it prints and saves, and the one notice each failure gives. Every printer
// and folder here is a fake; nothing prints.

final _pdf = Uint8List.fromList(utf8.encode('%PDF-1.7 sent'));

class _FakePrinter implements AfterEmailingPrinter {
  bool direct = true;
  List<ChosenPrinter> printers = const [
    ChosenPrinter(url: 'hp', name: 'HP LaserJet'),
  ];
  bool directResult = true;
  Object? throwOnPrint;
  final List<String> directJobs = [];
  final List<String> dialogJobs = [];

  @override
  Future<bool> canPrintDirect() async => direct;

  @override
  Future<List<ChosenPrinter>> availablePrinters() async => printers;

  @override
  Future<bool> printDirect(
    ChosenPrinter printer,
    Uint8List pdf,
    String name,
  ) async {
    if (throwOnPrint != null) throw throwOnPrint!;
    expect(pdf, _pdf);
    directJobs.add('${printer.url}:$name');
    return directResult;
  }

  @override
  Future<bool> printWithDialog(Uint8List pdf, String name) async {
    expect(pdf, _pdf);
    dialogJobs.add(name);
    return true;
  }
}

class _FakeFolder implements AfterEmailingFolder {
  final List<String> writes = [];
  bool missing = false;
  bool fails = false;
  String? refresh;

  @override
  Future<AfterEmailingSaved?> write({
    required String folder,
    required String bookmark,
    required String fileName,
    required Uint8List bytes,
  }) async {
    if (missing) throw AfterEmailingFolderMissing(folder);
    if (fails) return null;
    expect(bytes, _pdf);
    writes.add('$folder/$fileName${bookmark.isEmpty ? '' : ' [$bookmark]'}');
    return (path: '$folder/$fileName', refreshedBookmark: refresh);
  }
}

LandedMutation _landed({
  String entityType = 'invoice',
  MutationKind kind = MutationKind.emailEntity,
  String id = 'inv1',
  String companyId = 'co',
}) => LandedMutation(
  entityType: entityType,
  mutationKind: kind.wireName,
  rowCreatedAt: DateTime.utc(2026, 12, 17, 12),
  companyId: companyId,
  entityId: id,
);

const _both = AfterEmailingPrefs(
  print: true,
  printer: ChosenPrinter(url: 'hp', name: 'HP LaserJet'),
  save: true,
  folder: '/Users/me/Invoices',
);

void main() {
  late StreamController<LandedMutation> landed;
  late _FakePrinter printer;
  late _FakeFolder folder;
  late AfterEmailingPrefs prefs;
  late List<String> fetched;
  late List<AfterEmailingNotice> notices;
  late List<String> bookmarks;
  Object? fetchError;

  AfterEmailingRunner makeRunner({bool supported = true}) {
    final runner = AfterEmailingRunner(
      landed: landed.stream,
      prefs: () => prefs,
      supported: supported,
      pdfSource:
          ({required companyId, required entityType, required id}) async {
            fetched.add('$companyId/$entityType/$id');
            if (fetchError != null) {
              throw SentDocumentPdfUnavailable(
                number: '0042',
                cause: fetchError,
              );
            }
            return SentDocumentPdf(
              bytes: _pdf,
              number: id == 'inv1' ? '0042' : 'INV/2026/7',
              fallbackBase: 'invoice_$id',
            );
          },
      printer: printer,
      folder: folder,
      onBookmarkRefreshed: (b) async => bookmarks.add(b),
    );
    final sub = runner.notices.listen(notices.add);
    addTearDown(() async {
      await sub.cancel();
      await runner.dispose();
    });
    return runner;
  }

  Future<void> settle(AfterEmailingRunner runner) async {
    await pumpEventQueue();
    await runner.idle;
    await pumpEventQueue();
  }

  setUp(() {
    landed = StreamController<LandedMutation>.broadcast();
    printer = _FakePrinter();
    folder = _FakeFolder();
    prefs = _both;
    fetched = [];
    notices = [];
    bookmarks = [];
    fetchError = null;
  });

  tearDown(() => landed.close());

  test('a sent invoice is printed to the chosen printer and saved once, '
      'named by its number', () async {
    final runner = makeRunner();
    landed.add(_landed());
    await settle(runner);

    expect(fetched, ['co/invoice/inv1']);
    expect(printer.directJobs, ['hp:0042.pdf']);
    expect(printer.dialogJobs, isEmpty);
    expect(folder.writes, ['/Users/me/Invoices/0042.pdf']);
    expect(notices, isEmpty);
  });

  test('a number that is no file name is made safe', () async {
    final runner = makeRunner();
    landed.add(_landed(id: 'inv2'));
    await settle(runner);
    expect(folder.writes, ['/Users/me/Invoices/INV-2026-7.pdf']);
  });

  test(
    'a bulk email prints and saves each invoice, one after another',
    () async {
      final runner = makeRunner();
      landed
        ..add(_landed(id: 'inv1'))
        ..add(_landed(id: 'inv2'));
      await settle(runner);
      expect(printer.directJobs, ['hp:0042.pdf', 'hp:INV-2026-7.pdf']);
      expect(folder.writes, hasLength(2));
    },
  );

  test(
    'the same invoice handed over again before it is done is done once',
    () async {
      final runner = makeRunner();
      landed
        ..add(_landed())
        ..add(_landed());
      await settle(runner);
      expect(printer.directJobs, hasLength(1));
      expect(folder.writes, hasLength(1));
    },
  );

  test('only what is on runs', () async {
    prefs = _both.copyWith(save: false);
    var runner = makeRunner();
    landed.add(_landed());
    await settle(runner);
    expect(printer.directJobs, hasLength(1));
    expect(folder.writes, isEmpty);

    prefs = _both.copyWith(print: false);
    printer.directJobs.clear();
    await runner.dispose();
    runner = makeRunner();
    landed.add(_landed());
    await settle(runner);
    expect(printer.directJobs, isEmpty);
    expect(folder.writes, hasLength(1));
  });

  group('nothing happens', () {
    test('when both are off: not even the download', () async {
      prefs = AfterEmailingPrefs.off;
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(fetched, isEmpty);
      expect(printer.directJobs, isEmpty);
      expect(folder.writes, isEmpty);
    });

    test('off the desktop (a phone, the web)', () async {
      final runner = makeRunner(supported: false);
      landed.add(_landed());
      await settle(runner);
      expect(fetched, isEmpty);
      expect(printer.directJobs, isEmpty);
      expect(folder.writes, isEmpty);
    });

    test('for any other change of an invoice, or an email of anything else, '
        'or a schedule', () async {
      final runner = makeRunner();
      landed
        ..add(_landed(kind: MutationKind.update))
        ..add(_landed(kind: MutationKind.markSent))
        ..add(_landed(kind: MutationKind.scheduleEmail))
        ..add(_landed(entityType: 'quote'))
        ..add(_landed(entityType: 'payment'))
        ..add(_landed(id: 'tmp_1'));
      await settle(runner);
      expect(fetched, isEmpty);
    });
  });

  group('the printer', () {
    test('none chosen: the print dialog', () async {
      prefs = _both.copyWith(clearPrinter: true);
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(printer.directJobs, isEmpty);
      expect(printer.dialogJobs, ['0042.pdf']);
      expect(notices, isEmpty);
    });

    test('gone: the print dialog, and a notice naming it', () async {
      printer.printers = const [ChosenPrinter(url: 'canon', name: 'Canon')];
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(printer.directJobs, isEmpty);
      expect(printer.dialogJobs, ['0042.pdf']);
      expect(notices, [
        const AfterEmailingNotice(
          AfterEmailingProblem.printerMissing,
          number: '0042',
          detail: 'HP LaserJet',
        ),
      ]);
    });

    test(
      'a desktop that cannot print unasked: the dialog, no notice',
      () async {
        printer.direct = false;
        final runner = makeRunner();
        landed.add(_landed());
        await settle(runner);
        expect(printer.dialogJobs, ['0042.pdf']);
        expect(notices, isEmpty);
      },
    );

    test('refusing or throwing: one notice, and the save still runs', () async {
      printer.directResult = false;
      var runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(notices.single.problem, AfterEmailingProblem.printFailed);
      expect(folder.writes, hasLength(1));

      await runner.dispose();
      notices.clear();
      printer.throwOnPrint = StateError('spooler');
      runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(notices.single.problem, AfterEmailingProblem.printFailed);
    });
  });

  group('the folder', () {
    test('gone: one notice naming it, never a retry', () async {
      folder.missing = true;
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(notices, [
        const AfterEmailingNotice(
          AfterEmailingProblem.folderMissing,
          number: '0042',
          detail: '/Users/me/Invoices',
        ),
      ]);
      await settle(runner);
      expect(notices, hasLength(1));
    });

    test('none chosen: a notice', () async {
      prefs = _both.copyWith(folder: '');
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(notices.single.problem, AfterEmailingProblem.noFolder);
    });

    test('a write that fails: a notice', () async {
      folder.fails = true;
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(notices.single.problem, AfterEmailingProblem.saveFailed);
    });

    test('a stale macOS bookmark is replaced by the fresh one', () async {
      prefs = _both.copyWith(folderBookmark: 'old');
      folder.refresh = 'new';
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(folder.writes, ['/Users/me/Invoices/0042.pdf [old]']);
      expect(bookmarks, ['new']);
    });
  });

  test(
    'a PDF that cannot be fetched: one notice, nothing printed or saved',
    () async {
      fetchError = const NetworkException('offline');
      final runner = makeRunner();
      landed.add(_landed());
      await settle(runner);
      expect(printer.directJobs, isEmpty);
      expect(printer.dialogJobs, isEmpty);
      expect(folder.writes, isEmpty);
      expect(notices, [
        const AfterEmailingNotice(
          AfterEmailingProblem.pdfUnavailable,
          number: '0042',
        ),
      ]);
    },
  );

  group('through the outbox', () {
    // The real engine: a send queued offline, or refused, sets nothing off;
    // the attempt the server accepts does, once.
    late AppDatabase db;
    setUp(() => db = AppDatabase(NativeDatabase.memory()));
    tearDown(() => db.close());

    SyncRepository engine(SyncDispatcher dispatcher, {int nowMs = 1000}) =>
        SyncRepository(
          db: db,
          registry: EntityRegistry({
            EntityType.invoice: EntityHandlers(
              type: EntityType.invoice,
              wireName: 'invoice',
              apiPath: '/api/v1/invoices',
              routePath: '/invoices',
              icon: Icons.description,
              dispatcher: dispatcher,
            ),
          }),
          now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
        );

    Future<int> enqueueEmail(String id) => db.outboxDao.enqueue(
      OutboxCompanion.insert(
        companyId: 'co',
        entityType: 'invoice',
        entityId: id,
        mutationKind: MutationKind.emailEntity.wireName,
        payload: jsonEncode({'id': id, 'template': 'email_template_invoice'}),
        idempotencyKey: 'k-$id',
        nextAttemptAt: 0,
        createdAt: 0,
        attempts: const Value(0),
      ),
    );

    AfterEmailingRunner runnerOn(SyncRepository sync) {
      final runner = AfterEmailingRunner(
        landed: sync.landed,
        prefs: () => prefs,
        supported: true,
        pdfSource:
            ({required companyId, required entityType, required id}) async {
              fetched.add('$companyId/$entityType/$id');
              return SentDocumentPdf(
                bytes: _pdf,
                number: '0042',
                fallbackBase: 'invoice_$id',
              );
            },
        printer: printer,
        folder: folder,
      );
      addTearDown(runner.dispose);
      return runner;
    }

    test('a send that fails offline waits; the one that lands prints and '
        'saves once', () async {
      final dispatcher = _Dispatcher()
        ..outcomes.add(const NetworkException('offline'))
        ..outcomes.add(null);
      final offline = engine(dispatcher);
      final runner = runnerOn(offline);
      await enqueueEmail('inv1');

      await offline.drainOnce(companyId: 'co');
      await settle(runner);
      expect(dispatcher.dispatches, 1);
      expect(fetched, isEmpty, reason: 'not sent yet');
      expect(printer.directJobs, isEmpty);

      // Back online, past the retry wait.
      final online = engine(dispatcher, nowMs: 1 << 40);
      final runner2 = runnerOn(online);
      await online.drainOnce(companyId: 'co');
      await settle(runner2);
      expect(dispatcher.dispatches, 2);
      expect(fetched, ['co/invoice/inv1']);
      expect(printer.directJobs, ['hp:0042.pdf']);
      expect(folder.writes, ['/Users/me/Invoices/0042.pdf']);
    });

    test('a send the server refuses never does', () async {
      final dispatcher = _Dispatcher()
        ..outcomes.add(const ValidationException('No contact email', {}));
      final sync = engine(dispatcher);
      final runner = runnerOn(sync);
      await enqueueEmail('inv1');

      await sync.drainOnce(companyId: 'co');
      await settle(runner);
      expect(fetched, isEmpty);
      expect(printer.directJobs, isEmpty);
      expect(folder.writes, isEmpty);
    });
  });
}

class _Dispatcher implements SyncDispatcher {
  final List<Object?> outcomes = [];
  int dispatches = 0;

  @override
  Future<void> dispatch({
    required OutboxRow row,
    required MutationKind kind,
  }) async {
    dispatches++;
    final outcome = outcomes.removeAt(0);
    if (outcome != null) throw outcome;
  }

  @override
  Future<void> deleteLocalRecord({
    required String companyId,
    required String id,
  }) async {}

  @override
  Future<void> clearLocalDirty({
    required String companyId,
    required String id,
  }) async {}
}
