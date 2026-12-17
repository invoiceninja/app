import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/after_emailing_controller.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/prefs/device_pref_keys.dart';
import 'package:admin/data/prefs/device_prefs_store.dart';
import 'package:admin/domain/after_emailing.dart';
import 'package:admin/ui/core/widgets/toast_controller.dart';
import 'package:admin/ui/features/settings/widgets/after_emailing_section.dart';

import '../../../../_localization_helper.dart';

/// Device Settings → Forms → After Emailing an Invoice
/// (docs/after-emailing.md): desktop only, a printer chosen once, a folder
/// chosen once (bookmarked on macOS), all of it kept on this device.
void main() {
  final realPicker = afterEmailingDirectoryPicker;
  final realPrinters = afterEmailingPrinters;
  final realDirect = afterEmailingCanPrintDirect;
  final realBookmark = afterEmailingBookmark;
  final realNeedsBookmark = afterEmailingFolderNeedsBookmark;
  late DevicePrefsStore store;
  late AfterEmailingController controller;
  late ToastController toasts;

  setUp(() {
    store = DevicePrefsStore(null);
    controller = AfterEmailingController(prefs: store);
    toasts = ToastController();
    afterEmailingPrinters = () async => const [
      ChosenPrinter(url: 'hp', name: 'HP LaserJet Pro'),
      ChosenPrinter(url: 'canon', name: 'Canon'),
    ];
    afterEmailingCanPrintDirect = () async => true;
    afterEmailingFolderNeedsBookmark = () => false;
  });
  tearDown(() {
    afterEmailingDirectoryPicker = realPicker;
    afterEmailingPrinters = realPrinters;
    afterEmailingCanPrintDirect = realDirect;
    afterEmailingBookmark = realBookmark;
    afterEmailingFolderNeedsBookmark = realNeedsBookmark;
    toasts.dispose();
    controller.dispose();
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ToastController>.value(value: toasts),
          ChangeNotifierProvider<AfterEmailingController>.value(
            value: controller,
          ),
        ],
        child: MaterialApp(
          theme: buildInTheme(InTheme.light),
          localizationsDelegates: kTestLocalizationsDelegates,
          supportedLocales: kTestSupportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: AfterEmailingSection()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  final printToggle = find.byKey(const ValueKey('after_emailing_print'));
  final saveToggle = find.byKey(const ValueKey('after_emailing_save'));
  final printerRow = find.byKey(const ValueKey('after_emailing_printer'));
  final folderRow = find.byKey(const ValueKey('after_emailing_folder'));

  testWidgets(
    'desktop: off by default; Print then a printer, Save then a folder, '
    'stored on this device',
    (tester) async {
      await pump(tester);
      expect(find.text('After Emailing an Invoice'), findsOneWidget);
      expect(printerRow, findsNothing);
      expect(folderRow, findsNothing);

      await tester.tap(printToggle);
      await tester.pump();
      expect(controller.prefs.print, isTrue);
      expect(printerRow, findsOneWidget);
      expect(find.text('None chosen: the print dialog opens'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('after_emailing_printer_select')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Select a Printer'), findsOneWidget);
      await tester.tap(find.text('HP LaserJet Pro'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        controller.prefs.printer,
        const ChosenPrinter(url: 'hp', name: 'HP LaserJet Pro'),
      );

      String? title;
      afterEmailingDirectoryPicker = ({dialogTitle, initialDirectory}) async {
        title = dialogTitle;
        return '/Users/jo/Invoices';
      };
      await tester.tap(saveToggle);
      await tester.pump();
      await tester.pump();
      expect(title, isNotNull, reason: 'Save on asks for the folder first');
      expect(controller.prefs.save, isTrue);
      expect(controller.prefs.folder, '/Users/jo/Invoices');
      expect(folderRow, findsOneWidget);

      // One device row, read back as it was written.
      final again = AfterEmailingPrefs.decode(
        store.read(DevicePrefKeys.afterEmailing),
      );
      expect(again, controller.prefs);
      expect(DevicePrefKeys.afterEmailing.scope, PrefScope.device);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('Save stays off when the folder pick is cancelled', (
    tester,
  ) async {
    afterEmailingDirectoryPicker = ({dialogTitle, initialDirectory}) async =>
        null;
    await pump(tester);
    await tester.tap(saveToggle);
    await tester.pump();
    await tester.pump();
    expect(controller.prefs.save, isFalse);
    expect(folderRow, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

  testWidgets(
    'macOS: the folder is bookmarked at the pick, so it is still writable '
    'after a relaunch',
    (tester) async {
      afterEmailingFolderNeedsBookmark = () => true;
      afterEmailingBookmark = (path) async => 'bookmark-of:$path';
      afterEmailingDirectoryPicker = ({dialogTitle, initialDirectory}) async =>
          '/Users/jo/Invoices';
      await pump(tester);
      await tester.tap(saveToggle);
      await tester.pump();
      await tester.pump();
      expect(controller.prefs.folderBookmark, 'bookmark-of:/Users/jo/Invoices');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'a desktop that cannot print unasked offers no printer: the dialog opens',
    (tester) async {
      afterEmailingCanPrintDirect = () async => false;
      await controller.update(const AfterEmailingPrefs(print: true));
      await pump(tester);
      expect(printerRow, findsNothing);
      expect(
        find.textContaining("This computer can't print without asking"),
        findsOneWidget,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('no card on a phone', (tester) async {
    await pump(tester);
    expect(find.text('After Emailing an Invoice'), findsNothing);
    expect(printToggle, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
