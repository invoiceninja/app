import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'package:admin/app/after_emailing_controller.dart';
import 'package:admin/app/after_emailing_output.dart';
import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/domain/after_emailing.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/core/fold_geometry.dart';
import 'package:admin/ui/core/widgets/ltr_value.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/downloads_folder_section.dart'
    show DirectoryPicker;
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// Search keys for the settings sidebar search — the labels the card renders
/// (`search_catalog_consistency_test`).
const kAfterEmailingSearchKeys = <String>[
  'after_emailing_invoice',
  'after_emailing_invoice_help',
  'after_emailing_print',
  'after_emailing_save',
];

/// Whether [AfterEmailingSection] renders — and so whether settings search
/// offers its keys. The desktop apps only: a phone has no printer or folder
/// to send every invoice to, and a browser can do neither unasked.
bool afterEmailingSectionShown() => Env.isDesktop;

/// The folder picker; production goes through `FilePicker`.
@visibleForTesting
DirectoryPicker afterEmailingDirectoryPicker =
    ({String? dialogTitle, String? initialDirectory}) =>
        FilePicker.getDirectoryPath(
          dialogTitle: dialogTitle,
          initialDirectory: initialDirectory,
        );

/// The printers the card offers, as `printing` lists them.
@visibleForTesting
Future<List<ChosenPrinter>> Function() afterEmailingPrinters = () =>
    const PrintingAfterEmailingPrinter().availablePrinters();

/// Whether this desktop prints to a chosen printer with no dialog.
@visibleForTesting
Future<bool> Function() afterEmailingCanPrintDirect = () =>
    const PrintingAfterEmailingPrinter().canPrintDirect();

/// macOS: the security-scoped bookmark of a folder just picked.
@visibleForTesting
Future<String> Function(String path) afterEmailingBookmark = (path) =>
    const MacFolderAccess().bookmark(path);

/// Whether a picked folder needs a bookmark (the sandboxed macOS app).
@visibleForTesting
bool Function() afterEmailingFolderNeedsBookmark = afterEmailingNeedsBookmark;

/// Device Settings → Forms → After Emailing an Invoice
/// (docs/after-emailing.md): once the server has sent an invoice this
/// computer emailed, print it, save its PDF to a folder, or both. The
/// printer is chosen once and then printed to with no dialog; with none
/// chosen, or where the platform can't print unasked, the print dialog
/// opens. The folder is chosen once; on macOS a bookmark keeps it writable.
class AfterEmailingSection extends StatefulWidget {
  const AfterEmailingSection({super.key});

  @override
  State<AfterEmailingSection> createState() => _AfterEmailingSectionState();
}

class _AfterEmailingSectionState extends State<AfterEmailingSection> {
  // Asked once: what the platform can do doesn't change while it's open.
  late final Future<bool> _canPrintDirect = afterEmailingCanPrintDirect()
      .catchError((_) => false);

  @override
  Widget build(BuildContext context) {
    final controller = context.read<AfterEmailingController?>();
    if (!afterEmailingSectionShown() || controller == null) {
      return const SizedBox.shrink();
    }
    return FutureBuilder<bool>(
      future: _canPrintDirect,
      builder: (context, direct) => ValueListenableBuilder<String>(
        valueListenable: controller,
        builder: (context, _, _) {
          final prefs = controller.prefs;
          final canPrintDirect = direct.data ?? false;
          return FormSection(
            title: context.tr('after_emailing_invoice'),
            description: context.tr('after_emailing_invoice_help'),
            flush: true,
            children: withSettingDividers([
              SettingRow.toggle(
                key: const ValueKey('after_emailing_print'),
                icon: const Icon(Icons.print_outlined),
                title: context.tr('after_emailing_print'),
                subtitle: context.tr(
                  canPrintDirect
                      ? 'after_emailing_print_help'
                      : 'after_emailing_print_help_dialog',
                ),
                value: prefs.print,
                onChanged: (on) => controller.update(prefs.copyWith(print: on)),
              ),
              if (prefs.print && canPrintDirect)
                _PrinterRow(
                  printer: prefs.printer,
                  onSelect: () => _selectPrinter(controller),
                  onReset: () =>
                      controller.update(prefs.copyWith(clearPrinter: true)),
                ),
              SettingRow.toggle(
                key: const ValueKey('after_emailing_save'),
                icon: const Icon(Icons.download_outlined),
                title: context.tr('after_emailing_save'),
                subtitle: context.tr('after_emailing_save_help'),
                value: prefs.save,
                onChanged: (on) => on && prefs.folder.isEmpty
                    // Nothing to save into yet: on only once one is picked.
                    ? _selectFolder(controller, turnOn: true)
                    : controller.update(prefs.copyWith(save: on)),
              ),
              if (prefs.save)
                _FolderRow(
                  folder: prefs.folder,
                  onSelect: () => _selectFolder(controller),
                ),
            ]),
          );
        },
      ),
    );
  }

  Future<void> _selectPrinter(AfterEmailingController controller) async {
    final toasts = Notify.capture(context);
    final error = context.tr('an_error_occurred');
    final List<ChosenPrinter> printers;
    try {
      printers = await afterEmailingPrinters();
    } catch (_) {
      toasts?.error(error);
      return;
    }
    if (!mounted) return;
    final picked = await showDialog<ChosenPrinter>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (ctx) => _PrinterDialog(
        printers: printers,
        selected: controller.prefs.printer,
      ),
    );
    if (picked == null) return;
    await controller.update(controller.prefs.copyWith(printer: picked));
  }

  Future<void> _selectFolder(
    AfterEmailingController controller, {
    bool turnOn = false,
  }) async {
    final toasts = Notify.capture(context);
    final error = context.tr('an_error_occurred');
    final title = context.tr('save_files_to_this_folder');
    final current = controller.prefs.folder;
    try {
      final picked = await afterEmailingDirectoryPicker(
        dialogTitle: title,
        initialDirectory: current.isEmpty ? null : current,
      );
      if (picked == null || picked.isEmpty) return;
      // The open panel's grant lasts this launch only; a bookmark, made
      // while it holds, is what keeps the folder writable after a restart.
      final bookmark = afterEmailingFolderNeedsBookmark()
          ? await afterEmailingBookmark(picked)
          : '';
      final prefs = controller.prefs;
      await controller.update(
        prefs.copyWith(
          folder: picked,
          folderBookmark: bookmark,
          save: turnOn ? true : prefs.save,
        ),
      );
    } catch (_) {
      // Linux picks through the desktop portal, which throws when none runs;
      // a folder macOS won't bookmark is not one it can keep writing to.
      toasts?.error(error);
    }
  }
}

class _PrinterRow extends StatelessWidget {
  const _PrinterRow({
    required this.printer,
    required this.onSelect,
    required this.onReset,
  });

  final ChosenPrinter? printer;
  final VoidCallback onSelect;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final chosen = printer;
    return SettingRow(
      key: const ValueKey('after_emailing_printer'),
      icon: const Icon(Icons.local_printshop_outlined),
      title: context.tr('printer'),
      subtitle: chosen == null ? context.tr('after_emailing_no_printer') : null,
      // A printer's name is a value: kept left to right in every language.
      details: chosen == null ? null : _Value(chosen.name),
      stackWhenNarrow: false,
      control: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (chosen != null) ...[
            TextButton(
              key: const ValueKey('after_emailing_printer_reset'),
              onPressed: onReset,
              child: Text(context.tr('reset')),
            ),
            SizedBox(width: InSpacing.md(context)),
          ],
          OutlinedButton(
            key: const ValueKey('after_emailing_printer_select'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: onSelect,
            child: Text(context.tr(chosen == null ? 'select' : 'change')),
          ),
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow({required this.folder, required this.onSelect});

  final String folder;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    return SettingRow(
      key: const ValueKey('after_emailing_folder'),
      icon: const Icon(Icons.folder_outlined),
      title: context.tr('folder'),
      subtitle: folder.isEmpty
          ? context.tr('after_emailing_no_folder_chosen')
          : null,
      // A path is a value: the bidi algorithm would reorder its separators.
      details: folder.isEmpty ? null : _Value(folder),
      stackWhenNarrow: false,
      control: OutlinedButton(
        key: const ValueKey('after_emailing_folder_select'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
        onPressed: onSelect,
        child: Text(context.tr(folder.isEmpty ? 'select' : 'change')),
      ),
    );
  }
}

class _Value extends StatelessWidget {
  const _Value(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => LtrText(
    text,
    softWrap: true,
    style: Theme.of(
      context,
    ).textTheme.bodySmall?.copyWith(color: context.inTheme.ink2),
  );
}

/// The printers this computer has, one tap to choose; the current one marked.
class _PrinterDialog extends StatelessWidget {
  const _PrinterDialog({required this.printers, required this.selected});

  final List<ChosenPrinter> printers;
  final ChosenPrinter? selected;

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    return AlertDialog(
      title: Semantics(
        header: true,
        headingLevel: 1,
        child: Text(context.tr('after_emailing_select_printer')),
      ),
      content: printers.isEmpty
          ? Text(context.tr('after_emailing_no_printers'))
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final p in printers)
                      ListTile(
                        key: ValueKey('after_emailing_printer_${p.url}'),
                        leading: Icon(
                          p.url == selected?.url
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          color: p.url == selected?.url
                              ? tokens.accentInk
                              : tokens.ink3,
                        ),
                        title: LtrText(p.name),
                        onTap: () => Navigator.of(context).pop(p),
                      ),
                  ],
                ),
              ),
            ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('cancel')),
        ),
      ],
    );
  }
}
