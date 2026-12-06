import 'package:material_ui/material_ui.dart';

import 'package:admin/app/design_tokens.dart';
import 'package:admin/domain/assistant/assistant_device_records.dart';
import 'package:admin/l10n/localization.dart';

/// What an answer worked out on this device covers, in one line under it:
/// "Checked 120 invoices on this device. Sync for a full check." Nothing
/// when the device holds every invoice.
class AssistantCoverageNote extends StatelessWidget {
  const AssistantCoverageNote({super.key, required this.coverage});

  final AssistantCoverage coverage;

  @override
  Widget build(BuildContext context) {
    if (coverage.complete) return const SizedBox.shrink();
    return Text(
      context.tr(
        coverage.checked == 1
            ? 'assistant_coverage_one'
            : 'assistant_coverage_many',
        {'count': '${coverage.checked}'},
      ),
      style: TextStyle(color: context.inTheme.ink3, fontSize: 12.5),
    );
  }
}
