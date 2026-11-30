import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin/data/db/app_database.dart';
import 'package:admin/data/repositories/_repository_helpers.dart';
import 'package:admin/data/repositories/sync_repository.dart';
import 'package:admin/data/services/connectivity_watcher.dart';
import 'package:admin/domain/entity_registry.dart';
import 'package:admin/domain/number_lookup.dart';
import 'package:admin/domain/validation/server_save_rules.dart';
import 'package:admin/ui/core/edit/generic_edit_view_model.dart';

/// docs/after-saving.md § Save never waits for the server: a save the host
/// lets go to the background completes on the local write; its answer still
/// lands on the form while the form is open, and is the shell's once it is
/// not. And docs/form-fields.md: the device refuses what the server would.
void main() {
  late AppDatabase db;
  late _HeldSync sync;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    sync = _HeldSync(db);
  });
  tearDown(() => db.close());

  _VM vm({String? original, String draft = 'v2'}) => _VM(
    initialDraft: draft,
    original: original,
    sync: sync,
    connectivity: ConnectivityWatcher.fixed(online: true),
    companyId: 'co',
  );

  group('background save', () {
    test('completes on the local write while the server is held', () async {
      final form = vm(original: 'v1');
      final saved = await form.save(background: true);
      expect(saved, 'v2');
      expect(form.isSaving, isFalse);
      expect(form.lastSaveWentToBackground, isTrue);
      expect(form.lastSaveWasOptimistic, isFalse);
      expect(form.hasSaveInBackground, isTrue);
      expect(form.isDirty, isFalse);
      expect(sync.pending.keys, [7], reason: 'the row is watched');
      form.dispose();
    });

    test(
      'without background the save still waits (settings, dialogs)',
      () async {
        final form = vm(original: 'v1');
        var done = false;
        unawaited(form.save().then((_) => done = true));
        await pumpEventQueue();
        expect(done, isFalse, reason: 'held on awaitRow');
        sync.answer(7, const SyncRowResult(outcome: SyncRowOutcome.success));
        await pumpEventQueue();
        expect(done, isTrue);
        expect(form.lastSaveWentToBackground, isFalse);
        form.dispose();
      },
    );

    test('a 422 arriving while the form is open lands inline, linking the '
        'dead row', () async {
      final form = vm(original: 'v1');
      SyncRowOutcome? told;
      form.onBackgroundSaveSettled = (o) => told = o;
      await form.save(background: true);
      sync.answer(
        7,
        const SyncRowResult(
          outcome: SyncRowOutcome.validationFailed,
          message: 'The given data was invalid.',
          fieldErrors: {
            'number': ['The number has already been taken.'],
          },
          statusCode: 422,
        ),
      );
      await pumpEventQueue();
      expect(told, SyncRowOutcome.validationFailed);
      expect(
        form.fieldErrorFor('number'),
        'The number has already been taken.',
      );
      expect(form.submitError, 'The given data was invalid.');
      expect(form.deadOutboxRowId, 7);
      expect(form.failedAttemptRowId, 7);
      expect(form.localValidationOnly, isFalse);
      form.dispose();
    });

    test(
      'a 5xx arriving while open is a submit error on the attempt row',
      () async {
        final form = vm(original: 'v1');
        await form.save(background: true);
        sync.answer(
          7,
          const SyncRowResult(
            outcome: SyncRowOutcome.serverError,
            message: 'Server Error',
            statusCode: 500,
          ),
        );
        await pumpEventQueue();
        expect(form.submitError, 'Server Error');
        expect(form.failedStatusCode, 500);
        expect(form.failedAttemptRowId, 7);
        form.dispose();
      },
    );

    test('unconfirmed arriving while open shows the held row', () async {
      final form = vm(original: 'v1');
      await form.save(background: true);
      sync.answer(
        7,
        const SyncRowResult(
          outcome: SyncRowOutcome.unconfirmed,
          unconfirmedRowId: 7,
          unconfirmedMutationKind: 'update',
        ),
      );
      await pumpEventQueue();
      expect(form.unconfirmedRowId, 7);
      expect(form.unconfirmedIsSave, isTrue);
      form.dispose();
    });

    test(
      'success tells the host, which reloads from the server copy',
      () async {
        final form = vm(original: 'v1');
        SyncRowOutcome? told;
        form.onBackgroundSaveSettled = (o) => told = o;
        await form.save(background: true);
        sync.answer(7, const SyncRowResult(outcome: SyncRowOutcome.success));
        await pumpEventQueue();
        expect(told, SyncRowOutcome.success);
        expect(form.hasSaveInBackground, isFalse);
        expect(form.submitError, isNull);
        form.dispose();
      },
    );

    test('leaving the form hands the row to the shell', () async {
      final form = vm(original: 'v1');
      SyncRowOutcome? told;
      form.onBackgroundSaveSettled = (o) => told = o;
      await form.save(background: true);
      form.dispose();
      expect(sync.stopped, [7]);
      await pumpEventQueue();
      expect(told, isNull, reason: 'a disposed form is told nothing');
    });

    test('a rejected background save does not mark a later waited save as '
        'rejected — its after-save cleanup must run', () async {
      final form = vm(original: 'v1');
      await form.save(background: true);
      sync.answer(
        7,
        const SyncRowResult(
          outcome: SyncRowOutcome.validationFailed,
          fieldErrors: {
            'x': ['bad'],
          },
          statusCode: 422,
        ),
      );
      await pumpEventQueue();
      expect(form.lastBackgroundSaveRejected, isTrue);

      sync.nextRowId = 8;
      form.setDraft('v3');
      unawaited(form.save());
      await pumpEventQueue();
      sync.answer(8, const SyncRowResult(outcome: SyncRowOutcome.success));
      await pumpEventQueue();
      expect(form.lastBackgroundSaveRejected, isFalse);
      expect(form.lastBackgroundOutcome, isNull);
      form.dispose();
    });

    test('a later save supersedes the earlier answer', () async {
      final form = vm(original: 'v1');
      await form.save(background: true);
      sync.nextRowId = 8;
      form.setDraft('v3');
      await form.save(background: true);
      expect(sync.stopped, [7]);
      sync.answer(
        7,
        const SyncRowResult(
          outcome: SyncRowOutcome.validationFailed,
          fieldErrors: {
            'x': ['stale'],
          },
        ),
      );
      await pumpEventQueue();
      expect(form.fieldErrors, isEmpty, reason: 'row 7 was superseded');
      form.dispose();
    });
  });

  group('kept waits', () {
    test('needsServerReply keeps the wait', () async {
      final form = vm(original: 'v1')..needsReply = true;
      var done = false;
      unawaited(form.save(background: true).then((_) => done = true));
      await pumpEventQueue();
      expect(done, isFalse);
      sync.answer(7, const SyncRowResult(outcome: SyncRowOutcome.success));
      await pumpEventQueue();
      expect(done, isTrue);
      expect(form.lastSaveWentToBackground, isFalse);
      form.dispose();
    });

    test('a record held on an unconfirmed change keeps the wait', () async {
      final form = vm(original: 'v1')..applyUnconfirmed(rowId: 3, isSave: true);
      var done = false;
      unawaited(form.save(background: true).then((_) => done = true));
      await pumpEventQueue();
      expect(done, isFalse);
      sync.answer(
        7,
        const SyncRowResult(
          outcome: SyncRowOutcome.unconfirmed,
          unconfirmedRowId: 3,
          unconfirmedMutationKind: 'update',
        ),
      );
      await pumpEventQueue();
      expect(done, isTrue);
      expect(form.unconfirmedRowId, 3);
      form.dispose();
    });

    test('offline never waits and never watches', () async {
      final form = _VM(
        initialDraft: 'v2',
        original: 'v1',
        sync: sync,
        connectivity: ConnectivityWatcher.fixed(online: false),
        companyId: 'co',
      );
      expect(await form.save(background: true), 'v2');
      expect(form.lastSaveWentToBackground, isFalse);
      expect(sync.pending, isEmpty);
      form.dispose();
    });
  });

  group('device-side server rules', () {
    test('a rule error blocks the save before anything is queued', () async {
      final form = vm(original: 'v1')
        ..rules = {'amount': SaveRuleError.tooLarge}
        ..translate = (key, [_]) => 'msg:$key';
      expect(await form.save(background: true), isNull);
      expect(form.fieldErrorFor('amount'), 'msg:amount_too_large');
      expect(form.localValidationOnly, isTrue);
      expect(form.performed, 0);
      form.dispose();
    });

    test('validate() wins on a shared key', () async {
      final form = vm(original: 'v1')
        ..rules = {'client_id': SaveRuleError.required}
        ..validateErrors = {
          'client_id': ['Please select a client'],
        };
      await form.save(background: true);
      expect(form.fieldErrorFor('client_id'), 'Please select a client');
      form.dispose();
    });

    test('a lookup rule runs at Save', () async {
      final form = vm(original: 'v1')
        ..lookups = EditLookups(projectClientId: (_) async => 'other')
        ..lookupRule = true;
      expect(await form.save(background: true), isNull);
      expect(form.fieldErrorFor('project_id'), 'project_client_mismatch');
      form.dispose();
    });
  });

  group('unique number', () {
    late Map<String, NumberLookup> answers;
    late List<String> asked;

    _VM numbered({String? original, String draft = 'INV-2'}) {
      answers = {};
      asked = [];
      return vm(original: original, draft: draft)
        ..numbered = true
        ..numberCheck = UniqueNumberCheck(
          lookup: (field, value) async {
            asked.add(value);
            return answers[value] ?? NumberLookup.free;
          },
          takenMessage: (field, value) => '$value is taken',
        );
    }

    test(
      'typing looks the number up after the debounce and shows it inline',
      () async {
        final form = numbered(original: 'INV-1', draft: 'INV-1');
        answers['INV-9'] = NumberLookup.taken;
        form.setDraft('INV-9');
        expect(asked, isEmpty, reason: 'debounced');
        await Future<void>.delayed(
          GenericEditViewModel.kNumberCheckDebounce +
              const Duration(milliseconds: 50),
        );
        expect(asked, ['INV-9']);
        expect(form.fieldErrorFor('number'), 'INV-9 is taken');
        expect(form.fieldErrors, isEmpty, reason: 'the banner stays quiet');
        form.dispose();
      },
    );

    test('a known conflict blocks Save without asking again', () async {
      final form = numbered(original: 'INV-1', draft: 'INV-1');
      answers['INV-9'] = NumberLookup.taken;
      form.setDraft('INV-9');
      await form.checkUniqueNumbers();
      asked.clear();
      expect(await form.save(background: true), isNull);
      expect(asked, isEmpty);
      expect(form.fieldErrors['number'], ['INV-9 is taken']);
      expect(form.performed, 0);
      form.dispose();
    });

    test('an unchecked number is looked up at Save', () async {
      final form = numbered(draft: 'INV-5');
      answers['INV-5'] = NumberLookup.taken;
      expect(await form.save(background: true), isNull);
      expect(asked, ['INV-5']);
      form.dispose();
    });

    test('unknown (offline) never blocks', () async {
      final form = numbered(draft: 'INV-5');
      answers['INV-5'] = NumberLookup.unknown;
      expect(await form.save(background: true), 'INV-5');
      form.dispose();
    });

    test(
      'the record\'s own unchanged number and a blank one are not asked',
      () async {
        final own = numbered(original: 'INV-1', draft: 'INV-1');
        expect(await own.save(background: true), 'INV-1');
        own.dispose();
        final blank = numbered(draft: '');
        expect(await blank.save(background: true), '');
        expect(asked, isEmpty);
        blank.dispose();
      },
    );

    test('a changed value drops the old answer', () async {
      final form = numbered(original: 'INV-1', draft: 'INV-1');
      answers['INV-9'] = NumberLookup.taken;
      form.setDraft('INV-9');
      await form.checkUniqueNumbers();
      form.setDraft('INV-10');
      expect(form.fieldErrorFor('number'), isNull);
      form.dispose();
    });
  });
}

/// Holds every awaited row until the test answers it.
class _HeldSync extends SyncRepository {
  _HeldSync(AppDatabase db) : super(db: db, registry: EntityRegistry(const {}));

  final Map<int, Completer<SyncRowResult>> pending = {};
  final List<int> stopped = [];
  int nextRowId = 7;

  void answer(int rowId, SyncRowResult result) =>
      pending.remove(rowId)?.complete(result);

  @override
  Future<SyncRowResult> awaitRow({
    required int rowId,
    required String companyId,
    Duration timeout = const Duration(seconds: 30),
    Duration pollInterval = const Duration(milliseconds: 200),
    bool callerWillDisplayFailure = true,
  }) => (pending[rowId] = Completer<SyncRowResult>()).future;

  @override
  void stopAwaiting(int rowId) {
    stopped.add(rowId);
    // As the real loop does on its next tick.
    pending
        .remove(rowId)
        ?.complete(const SyncRowResult(outcome: SyncRowOutcome.timeout));
  }
}

class _VM extends GenericEditViewModel<String> {
  _VM({
    required super.initialDraft,
    super.original,
    required _HeldSync super.sync,
    super.connectivity,
    super.companyId,
  }) : held = sync;

  final _HeldSync held;

  bool needsReply = false;
  bool numbered = false;
  bool lookupRule = false;
  Map<String, SaveRuleError> rules = const {};
  Map<String, List<String>> validateErrors = const {};
  int performed = 0;

  void setDraft(String v) => updateDraft(v);

  @override
  bool needsServerReply() => needsReply;

  @override
  Map<String, String> uniqueNumbersOf(String record) =>
      numbered ? {'number': record} : const {};

  @override
  Map<String, SaveRuleError> serverRuleErrors() => rules;

  @override
  Map<String, List<String>> validate() => validateErrors;

  @override
  Future<Map<String, SaveRuleError>> serverRuleErrorsWithLookups(
    EditLookups lookups,
  ) async {
    if (!lookupRule) return const {};
    final owner = await lookups.projectClientId('p');
    return owner == 'mine'
        ? const {}
        : const {'project_id': SaveRuleError.projectClientMismatch};
  }

  @override
  Future<SaveResult<String>> performSave() async {
    performed++;
    return SaveResult(entity: draft, outboxRowId: held.nextRowId);
  }
}
