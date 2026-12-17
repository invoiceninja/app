import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/after_emailing_runner.dart';
import 'package:admin/domain/after_emailing.dart';
import 'package:admin/domain/sync/landed_mutation.dart';
import 'package:admin/domain/sync/mutation.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/after_emailing/after_emailing_host.dart';

import '../../../_localization_helper.dart';

class _NoPrinter implements AfterEmailingPrinter {
  @override
  Future<bool> canPrintDirect() async => true;
  @override
  Future<List<ChosenPrinter>> availablePrinters() async => const [];
  @override
  Future<bool> printDirect(ChosenPrinter p, Uint8List pdf, String name) async =>
      true;
  @override
  Future<bool> printWithDialog(Uint8List pdf, String name) async => true;
}

class _GoneFolder implements AfterEmailingFolder {
  @override
  Future<AfterEmailingSaved?> write({
    required String folder,
    required String bookmark,
    required String fileName,
    required Uint8List bytes,
  }) async => throw AfterEmailingFolderMissing(folder);
}

/// Each failure after emailing an invoice is one toast that says what
/// happened and what to do, every placeholder filled (docs/after-emailing.md).
void main() {
  testWidgets('a missing printer and a missing folder are one toast each', (
    tester,
  ) async {
    final landed = StreamController<LandedMutation>.broadcast();
    addTearDown(() => unawaited(landed.close()));
    final runner = AfterEmailingRunner(
      landed: landed.stream,
      prefs: () => const AfterEmailingPrefs(
        print: true,
        printer: ChosenPrinter(url: 'hp', name: 'HP LaserJet'),
        save: true,
        folder: '/Volumes/Office/Invoices',
      ),
      supported: true,
      pdfSource:
          ({required companyId, required entityType, required id}) async =>
              SentDocumentPdf(
                bytes: Uint8List.fromList([37, 80, 68, 70]),
                number: '0042',
                fallbackBase: 'invoice_$id',
              ),
      printer: _NoPrinter(),
      folder: _GoneFolder(),
    );
    addTearDown(runner.dispose);
    final toasts = ToastController();
    addTearDown(toasts.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ToastController>.value(value: toasts),
          Provider<AfterEmailingRunner>.value(value: runner),
        ],
        child: MaterialApp(
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const AfterEmailingHost(child: SizedBox()),
        ),
      ),
    );
    await tester.pump();

    // Everything here is microtasks (fake fetch, printer and folder), which
    // each pump flushes; `runAsync` would wait on futures of this zone that
    // only a pump runs.
    landed.add(
      LandedMutation(
        entityType: 'invoice',
        mutationKind: MutationKind.emailEntity.wireName,
        rowCreatedAt: DateTime.utc(2026, 12, 17, 12),
        companyId: 'co',
        entityId: 'inv1',
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }

    final messages = [for (final t in toasts.toasts) t.message];
    expect(messages, [
      "The printer HP LaserJet wasn't found, so the print dialog opened for "
          'invoice 0042. Choose a printer in Device Settings.',
      "Invoice 0042 was emailed, but its PDF couldn't be saved: the folder "
          "/Volumes/Office/Invoices can't be found. Choose a folder in Device "
          'Settings.',
    ]);
    toasts.clearAll();
    // Unmounted, so the host lets go of the runner's stream.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('every notice reads with no placeholder left', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: kTestLocalizationsDelegates,
        supportedLocales: kTestSupportedLocales,
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    for (final problem in AfterEmailingProblem.values) {
      for (final number in ['0042', '']) {
        final text = afterEmailingNoticeText(
          context,
          AfterEmailingNotice(problem, number: number, detail: 'X'),
        );
        expect(text, isNot(contains(RegExp(r':[a-z]'))), reason: '$problem');
        expect(text, isNot(startsWith('after_emailing')), reason: '$problem');
      }
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}
