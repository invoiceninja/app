import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/app/env.dart';
import 'package:admin/app/global_hotkeys.dart';
import 'package:admin/app/linux_package.dart';
import 'package:admin/app/menu_bar/menu_bar_timer_host.dart' show globalHotkeys;
import 'package:admin/domain/hotkeys/global_hotkey.dart';
import 'package:admin/l10n/localization.dart';
import 'package:admin/ui/features/settings/widgets/form_section.dart';
import 'package:admin/ui/core/widgets/key_cap.dart';
import 'package:admin/ui/core/widgets/notify.dart';
import 'package:admin/ui/features/settings/widgets/setting_row.dart';

/// Search keys of [GlobalHotkeysSection]: its title and its rows' labels.
const kGlobalHotkeysSearchKeys = <String>[
  'global_shortcuts',
  'hotkey_toggle_timer',
  'hotkey_quick_entry',
];

/// The command a Linux user binds in their desktop's keyboard settings for
/// [action] (docs/global-hotkeys.md): the one for the package they run.
String linuxHotkeyCommand(
  HotkeyAction action, {
  required LinuxPackage package,
  String appImage = '',
  String executable = '',
}) {
  final flag = action == HotkeyAction.toggleTimer
      ? '--toggle-timer'
      : '--log-time';
  String quoted(String path) => path.contains(' ') ? '"$path"' : path;
  return switch (package) {
    LinuxPackage.flatpak => 'flatpak run com.invoiceninja.InvoiceNinja $flag',
    // The snap's app is named for the snap, so snapd puts it on the PATH as
    // `invoiceninja` (snap/snapcraft.yaml).
    LinuxPackage.snap => 'invoiceninja $flag',
    LinuxPackage.none =>
      appImage.isNotEmpty
          ? '${quoted(appImage)} $flag'
          : executable.isNotEmpty
          ? '${quoted(executable)} $flag'
          : 'invoiceninja $flag',
  };
}

/// Device Settings → Time Tracking → Global shortcuts (desktop only): a
/// recorder, Clear and Reset per action, and what the system made of each.
/// On Linux, where the app can't register one, the command to bind instead.
class GlobalHotkeysSection extends StatelessWidget {
  const GlobalHotkeysSection({super.key});

  @override
  Widget build(BuildContext context) {
    final hotkeys = globalHotkeys;
    final platform = currentHotkeyPlatform;
    if (!Env.isDesktop || kIsWeb || hotkeys == null || platform == null) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: Listenable.merge([hotkeys.prefs, hotkeys.status]),
      builder: (context, _) => FormSection(
        title: context.tr('global_shortcuts'),
        description: context.tr('global_shortcuts_help'),
        flush: true,
        children: withSettingDividers([
          for (final action in HotkeyAction.values)
            _HotkeyRow(hotkeys: hotkeys, action: action, platform: platform),
        ]),
      ),
    );
  }
}

class _HotkeyRow extends StatefulWidget {
  const _HotkeyRow({
    required this.hotkeys,
    required this.action,
    required this.platform,
  });

  final GlobalHotkeys hotkeys;
  final HotkeyAction action;
  final HotkeyPlatform platform;

  @override
  State<_HotkeyRow> createState() => _HotkeyRowState();
}

class _HotkeyRowState extends State<_HotkeyRow> {
  final FocusNode _focus = FocusNode(debugLabel: 'hotkey recorder');
  bool _recording = false;

  /// Why the last chord pressed was refused, as a translation key.
  String? _refusal;

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _record() {
    setState(() {
      _recording = true;
      _refusal = null;
    });
    _focus.requestFocus();
  }

  /// The chord pressed while recording: Esc cancels, a modifier alone waits
  /// for its key, anything else is checked and saved.
  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_recording || event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      setState(() => _recording = false);
      return KeyEventResult.handled;
    }
    final name = _keyName(key);
    if (name == null) {
      // A modifier on its own, or a key no runner maps: keep listening.
      return KeyEventResult.handled;
    }
    final hw = HardwareKeyboard.instance;
    final hotkey = GlobalHotkey(
      key: name,
      ctrl: hw.isControlPressed,
      alt: hw.isAltPressed,
      shift: hw.isShiftPressed,
      meta: hw.isMetaPressed,
    );
    final refusal = globalHotkeyRejection(hotkey, widget.platform);
    setState(() {
      _recording = false;
      _refusal = refusal;
    });
    if (refusal == null) {
      unawaited(widget.hotkeys.set(widget.action, hotkey));
    }
    return KeyEventResult.handled;
  }

  /// [key] as one of `kHotkeyKeys`, or null.
  static String? _keyName(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return 'Space';
    final label = key.keyLabel.toUpperCase();
    return kHotkeyKeys.contains(label) ? label : null;
  }

  String get _title => switch (widget.action) {
    HotkeyAction.toggleTimer => context.tr('hotkey_toggle_timer'),
    HotkeyAction.quickEntry => context.tr('hotkey_quick_entry'),
  };

  String get _subtitle => switch (widget.action) {
    HotkeyAction.toggleTimer => context.tr('hotkey_toggle_timer_help'),
    HotkeyAction.quickEntry => context.tr('hotkey_quick_entry_help'),
  };

  @override
  Widget build(BuildContext context) {
    final tokens = context.inTheme;
    final hotkeys = widget.hotkeys;
    final status = hotkeys.status.value[widget.action];
    final chord = hotkeys.choices.of(widget.action, widget.platform);

    if (status == HotkeyStatus.unsupported ||
        widget.platform == HotkeyPlatform.linux) {
      final command = linuxHotkeyCommand(
        widget.action,
        package: detectLinuxPackage(),
        appImage: Platform.environment['APPIMAGE'] ?? '',
        executable: Platform.resolvedExecutable,
      );
      return SettingRow(
        icon: const Icon(Icons.keyboard_outlined),
        title: _title,
        subtitle: context.tr('hotkey_linux_help'),
        details: Row(
          children: [
            Expanded(
              child: SelectableText(
                command,
                style: TextStyle(
                  fontFamily: kMonoFontFamily,
                  fontSize: 13,
                  color: tokens.ink,
                ),
              ),
            ),
            IconButton(
              tooltip: context.tr('copy'),
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: command));
                if (context.mounted) {
                  Notify.info(
                    context,
                    context.tr('copied_to_clipboard', {'value': command}),
                  );
                }
              },
            ),
          ],
        ),
      );
    }

    final message = _recording
        ? context.tr('hotkey_press_keys')
        : _refusal != null
        ? context.tr(_refusal!)
        : status == HotkeyStatus.taken && chord != null
        ? context.tr('hotkey_taken')
        : null;
    final messageColor =
        !_recording && (_refusal != null || status == HotkeyStatus.taken)
        ? tokens.overdue
        : tokens.ink3;

    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      onFocusChange: (has) {
        if (!has && _recording) setState(() => _recording = false);
      },
      child: SettingRow(
        icon: const Icon(Icons.keyboard_command_key),
        title: _title,
        subtitle: _subtitle,
        details: message == null
            ? null
            : Text(
                message,
                style: TextStyle(fontSize: 12, color: messageColor),
              ),
        control: Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (chord != null && !_recording)
              KeyCapRow(keys: chord.caps(widget.platform))
            else if (!_recording)
              Text(
                context.tr('hotkey_off'),
                style: TextStyle(color: tokens.ink3),
              ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(64, 40)),
              onPressed: _recording
                  ? () => setState(() => _recording = false)
                  : _record,
              child: Text(context.tr(_recording ? 'cancel' : 'hotkey_record')),
            ),
            if (chord != null)
              TextButton(
                onPressed: () => unawaited(hotkeys.set(widget.action, null)),
                child: Text(context.tr('clear')),
              ),
            if (!hotkeys.choices.isDefault(widget.action))
              TextButton(
                onPressed: () => unawaited(hotkeys.reset(widget.action)),
                child: Text(context.tr('reset')),
              ),
          ],
        ),
      ),
    );
  }
}
