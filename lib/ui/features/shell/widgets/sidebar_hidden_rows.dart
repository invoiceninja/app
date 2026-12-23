import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/l10n/localization.dart';

/// "3 hidden", under the main menu's rows: how many the user hid on this
/// device, and the way to bring them back ([onTap] opens Customize menu).
///
/// A hidden row leaves nothing behind, and the choice is per device, so a row
/// missing in one app and there in another read as a bug
/// (invoiceninja/app#245, #256). [count] is only what the user hid and could
/// otherwise see: never a module that is off, nor a list their permissions
/// leave out, which Customize menu can't bring back.
class SidebarHiddenRows extends StatelessWidget {
  const SidebarHiddenRows({
    required this.count,
    required this.touch,
    required this.onTap,
    super.key,
  });

  final int count;
  final bool touch;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (count < 1) return const SizedBox.shrink();
    final tokens = context.inTheme;
    final radius = BorderRadius.circular(InRadii.r2);
    return Tooltip(
      message: context.tr('customize_menu'),
      waitDuration: InTooltip.hintDelay,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        child: Semantics(
          button: true,
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: touch ? InSizes.sidebarTouchTarget : 32,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    // The rows' own icon column, so the text lines up.
                    SizedBox(
                      width: 18,
                      child: Icon(
                        Icons.visibility_off_outlined,
                        size: 16,
                        color: tokens.ink3,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.tr('hidden_count', {'count': '$count'}),
                        style: TextStyle(fontSize: 12, color: tokens.ink2),
                      ),
                    ),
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
