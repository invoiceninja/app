// Pasting into a Documents box (invoiceninja/admin-portal#640): a screenshot or
// a copied file, and only while that box is what the user is looking at.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/upload_source.dart';
import 'package:admin/ui/core/utils/clipboard_files.dart';
import 'package:admin/ui/core/widgets/file_drop_zone.dart';

import '../../../_localization_helper.dart';

// A 1x1 transparent PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

// A 1x1 24-bit BMP, as Windows hands an image over.
final _bmp = Uint8List.fromList([
  0x42, 0x4D, 58, 0, 0, 0, 0, 0, 0, 0, 54, 0, 0, 0, //
  40, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 24, 0, //
  0, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, //
  0, 0, 0, 0, 0, 0, 0, 0, 10, 20, 30, 0, //
]);

void main() {
  late List<List<UploadSource>> got;
  final files = clipboardFilePaths;
  final image = clipboardImageBytes;

  setUp(() {
    got = [];
    clipboardFilePaths = () async => const [];
    clipboardImageBytes = () async => _png;
  });
  tearDown(() {
    clipboardFilePaths = files;
    clipboardImageBytes = image;
  });

  Future<void> pump(
    WidgetTester tester, {
    bool allowPaste = true,
    bool enabled = true,
    Widget? above,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: buildInTheme(InTheme.light),
      localizationsDelegates: kTestLocalizationsDelegates,
      supportedLocales: kTestSupportedLocales,
      home: Scaffold(
        body: ListView(
          children: [
            ?above,
            FileDropZone(
              allowedExtensions: const ['png'],
              onFiles: (s) async => got.add(s),
              allowPhotos: true,
              allowPaste: allowPaste,
              enabled: enabled,
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> paste(WidgetTester tester) async {
    final mod = defaultTargetPlatform == TargetPlatform.macOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(mod);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(mod);
    await tester.pumpAndSettle();
  }

  testWidgets('a screenshot is attached, named by when it was pasted', (
    tester,
  ) async {
    await pump(tester);
    expect(
      find.text(
        defaultTargetPlatform == TargetPlatform.macOS
            ? 'or press ⌘V to paste'
            : 'or press Ctrl+V to paste',
      ),
      findsOneWidget,
    );
    await paste(tester);
    final source = got.single.single;
    expect(source.fileName, matches(r'^Pasted_\d{8}_\d{6}\.png$'));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('copied files win over the icon copied with them', (
    tester,
  ) async {
    clipboardFilePaths = () async => ['/tmp/a.pdf', '/tmp/b.pdf'];
    await pump(tester);
    await paste(tester);
    expect(got.single.map((s) => s.fileName), ['a.pdf', 'b.pdf']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('nothing to paste, or a clipboard that cannot be read, does '
      'nothing', (tester) async {
    clipboardImageBytes = () async => null;
    await pump(tester);
    await paste(tester);
    clipboardImageBytes = () async => throw PlatformException(code: 'denied');
    await paste(tester);
    expect(got, isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a text field keeps its own paste', (tester) async {
    await pump(tester, above: const TextField(autofocus: true));
    await tester.pump();
    await paste(tester);
    expect(got, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a box under a dialog, scrolled away, disabled or without paste '
      'takes nothing', (tester) async {
    await pump(tester);
    showDialog<void>(
      context: tester.element(find.byType(FileDropZone)),
      builder: (_) => const AlertDialog(title: Text('over it')),
    );
    await tester.pumpAndSettle();
    await paste(tester);
    expect(got, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, above: const SizedBox(height: 590));
    await paste(tester);
    expect(got, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await pump(tester, enabled: false);
    await paste(tester);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, allowPaste: false);
    await paste(tester);
    expect(got, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets("a bitmap, Windows' own, becomes a PNG", (tester) async {
    clipboardImageBytes = () async => _bmp;
    final sources = await tester.runAsync(clipboardUploadSources);
    final source = sources!.single as BytesUploadSource;
    expect(source.fileName, endsWith('.png'));
    expect(source.bytes.sublist(0, 4), _png.sublist(0, 4));
  });
}
