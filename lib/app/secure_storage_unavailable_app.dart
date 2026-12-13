import 'dart:io' show exit;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/linux_package.dart';
import 'package:admin/app/theme.dart';
import 'package:admin/data/services/linux_secret_storage.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/l10n/supported_locales.dart';
import 'package:admin/ui/core/fold_geometry.dart';

/// Grants a Flatpak the host Secret Service, which its manifest doesn't
/// (Flathub's permission review refused it). With it, a Flatpak whose Secret
/// portal fails falls back to the host keyring (`LinuxSecretStorage`). The ID
/// is the Flathub one, `linux/CMakeLists.txt`'s `APPLICATION_ID`.
const kFlatpakKeyringOverride =
    'flatpak override --user --talk-name=org.freedesktop.secrets '
    'com.invoiceninja.InvoiceNinja';

/// Connects the Snap's host keyring plug, which is not auto-connected.
const kSnapKeyringConnect =
    'snap connect invoiceninja:password-manager-service';

/// The command that lets this package reach the host keyring, when it can't
/// yet; null when there is none to give (an AppImage or a distro build
/// already talks to the keyring directly, and so does a sandbox that has
/// been granted it).
String? keyringAccessCommand(LinuxPackage package, {required bool granted}) {
  if (granted) return null;
  return switch (package) {
    LinuxPackage.flatpak => kFlatpakKeyringOverride,
    LinuxPackage.snap => kSnapKeyringConnect,
    LinuxPackage.none => null,
  };
}

/// Full-screen boot screen for an unreachable OS secret store (keychain /
/// keyring): the encrypted store's key can be neither read nor made. Shown
/// before `Services` exists, so it builds its own [MaterialApp]; its strings
/// load from the bundle like the app's, in the device's language.
///
/// Never a dead end (docs/flatpak.md § The keyring screen is never a dead
/// end): **Try again** re-runs the open in this process ([onRetry]), **Quit**
/// ends it, a sandbox without keyring access gets the one command that grants
/// it, with **Copy command**, and, where no store exists yet, the user can
/// choose to keep the key in the app's own folder ([onUseAppFolder]).
class SecureStorageUnavailableApp extends StatefulWidget {
  const SecureStorageUnavailableApp({
    required this.package,
    required this.onRetry,
    this.facts,
    this.onUseAppFolder,
    this.detail = '',
    this.stillFailing = false,
    this.isDesktop,
    this.quit = _quitApp,
    this.locale,
    this.localizationsDelegates = const [
      Localization.delegate,
      ...GlobalMaterialLocalizations.delegates,
    ],
    super.key,
  });

  final LinuxPackage package;

  /// What `LinuxSecretStorage` knows; null off Linux.
  final KeyringFallbackFacts? facts;

  /// Opens the store again. The caller replaces this screen with the app, or
  /// with a new one whose [stillFailing] is set.
  final VoidCallback onRetry;

  /// Keeps the key in the app's folder from now on; null off Linux.
  final Future<AppFolderOutcome> Function()? onUseAppFolder;

  /// The underlying error, small, for a bug report.
  final String detail;

  /// A Try again has already failed: said, and announced.
  final bool stillFailing;

  /// Whether to offer Quit: a desktop window. Null resolves from the platform.
  final bool? isDesktop;

  final VoidCallback quit;

  /// Overrides the device language — for tests.
  final Locale? locale;

  /// The app's own string bundles, loaded without `Services`; a test passes
  /// synchronous ones.
  final List<LocalizationsDelegate<dynamic>> localizationsDelegates;

  @override
  State<SecureStorageUnavailableApp> createState() =>
      _SecureStorageUnavailableAppState();
}

class _SecureStorageUnavailableAppState
    extends State<SecureStorageUnavailableApp> {
  bool _busy = false;
  bool _copied = false;
  AppFolderOutcome? _appFolderOutcome;

  @override
  void didUpdateWidget(SecureStorageUnavailableApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    _busy = false;
  }

  void _retry() {
    setState(() => _busy = true);
    widget.onRetry();
  }

  Future<void> _copy(String command) async {
    await Clipboard.setData(ClipboardData(text: command));
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _useAppFolder(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      anchorPoint: foldAnchorPoint(context),
      builder: (context) => AlertDialog(
        title: Text(context.tr('keyring_app_folder_confirm')),
        content: Text(context.tr('keyring_app_folder_body')),
        actions: [
          OutlinedButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(false),
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
            child: Text(context.tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(minimumSize: const Size(64, 44)),
            child: Text(context.tr('keyring_app_folder_confirm_action')),
          ),
        ],
      ),
    );
    final adopt = widget.onUseAppFolder;
    if (confirmed != true || adopt == null || !mounted) return;
    setState(() => _busy = true);
    final outcome = await adopt();
    if (!mounted) return;
    if (outcome == AppFolderOutcome.adopted) {
      widget.onRetry();
      return;
    }
    setState(() {
      _busy = false;
      _appFolderOutcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    final canQuit =
        widget.isDesktop ??
        (!kIsWeb &&
            const {
              TargetPlatform.macOS,
              TargetPlatform.windows,
              TargetPlatform.linux,
            }.contains(defaultTargetPlatform));
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      // The app's own theme, so the buttons are its rounded rectangles; the
      // user's palette and accent live in the store this screen can't open.
      theme: buildInTheme(InTheme.light),
      darkTheme: buildInTheme(InTheme.dark),
      locale: widget.locale,
      supportedLocales: kSupportedLocales,
      localeListResolutionCallback: (locales, supported) =>
          resolveAppLocaleList(locales, supported, explicit: false),
      localizationsDelegates: widget.localizationsDelegates,
      home: Builder(builder: (context) => _body(context, canQuit: canQuit)),
    );
  }

  Widget _body(BuildContext context, {required bool canQuit}) {
    final facts = widget.facts;
    final command = keyringAccessCommand(
      widget.package,
      granted: facts?.servicePermitted ?? false,
    );
    final hint = command != null
        ? context.tr('keyring_grant_access_hint')
        : facts != null || defaultTargetPlatform == TargetPlatform.linux
        ? context.tr('keyring_unlock_hint')
        : context.tr('keychain_unlock_hint');
    final offerAppFolder = facts != null && widget.onUseAppFolder != null;
    final appFolderRefused =
        (facts?.storeExists ?? false) ||
        _appFolderOutcome == AppFolderOutcome.refusedStoreExists;
    const gap = SizedBox(height: 12);
    return Scaffold(
      // Scrolls: at a large text size this column is taller than the window,
      // and a boot screen that overflows hides its own buttons.
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const ExcludeSemantics(
                      child: Icon(Icons.lock_outline, size: 48),
                    ),
                    const SizedBox(height: 16),
                    Semantics(
                      header: true,
                      headingLevel: 1,
                      child: Text(
                        context.tr('keyring_unavailable_title'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    gap,
                    Text(
                      context.tr('keyring_unavailable_body'),
                      textAlign: TextAlign.center,
                    ),
                    if (widget.stillFailing) ...[
                      gap,
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          context.tr('keyring_still_unavailable'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                    gap,
                    Text(hint, textAlign: TextAlign.center),
                    if (command != null) ...[
                      gap,
                      _CommandBox(
                        command: command,
                        copied: _copied,
                        onCopy: () => _copy(command),
                      ),
                    ],
                    const SizedBox(height: 20),
                    // Side by side while they fit; a Wrap, so that at a large
                    // text size they stack instead of overflowing.
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        FilledButton(
                          autofocus: true,
                          onPressed: _busy ? null : _retry,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(64, 44),
                          ),
                          child: Text(context.tr('keyring_try_again')),
                        ),
                        if (canQuit)
                          OutlinedButton(
                            onPressed: widget.quit,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(64, 40),
                            ),
                            child: Text(context.tr('keyring_quit')),
                          ),
                      ],
                    ),
                    if (offerAppFolder) ...[
                      const SizedBox(height: 28),
                      const Divider(),
                      const SizedBox(height: 16),
                      Semantics(
                        header: true,
                        headingLevel: 2,
                        child: Text(
                          context.tr('keyring_app_folder_title'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (appFolderRefused)
                        Text(
                          context.tr('keyring_app_folder_refused'),
                          textAlign: TextAlign.center,
                        )
                      else ...[
                        Text(
                          context.tr('keyring_app_folder_body'),
                          textAlign: TextAlign.center,
                        ),
                        gap,
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _useAppFolder(context),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(64, 40),
                          ),
                          child: Text(context.tr('keyring_app_folder_action')),
                        ),
                        if (_appFolderOutcome == AppFolderOutcome.failed) ...[
                          gap,
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              context.tr('keyring_app_folder_failed'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ],
                    if (widget.detail.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      SelectableText(
                        widget.detail,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          fontFamily: kMonoFontFamily,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The command, selectable and left-to-right in every language, with its
/// Copy button underneath.
class _CommandBox extends StatelessWidget {
  const _CommandBox({
    required this.command,
    required this.copied,
    required this.onCopy,
  });

  final String command;
  final bool copied;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(InRadii.r1),
          ),
          // A command reads left to right in every language.
          child: SelectableText(
            command,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontFamily: kMonoFontFamily),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: onCopy,
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
          icon: Icon(copied ? Icons.check : Icons.copy, size: 18),
          label: Text(
            copied
                ? context.tr('keyring_command_copied')
                : context.tr('keyring_copy_command'),
          ),
        ),
      ],
    );
  }
}

void _quitApp() => exit(0);
