import 'package:flutter/widgets.dart';

import 'package:admin/app/assistant_device_tools.dart';
import 'package:admin/ui/features/assistant/tools/account_tools.dart';
import 'package:admin/ui/features/assistant/tools/company_settings_tool.dart';
import 'package:admin/ui/features/assistant/tools/report_tool.dart';
import 'package:admin/ui/features/assistant/tools/settings_tools.dart';

/// Every tool the app answers itself, by name; [contextOf] is the root
/// navigator's.
Map<String, AssistantDeviceHandler> assistantDeviceHandlers(
  BuildContext? Function() contextOf,
) => {
  ...assistantSettingsTools(contextOf),
  ...assistantCompanySettingsTools(contextOf),
  ...assistantReportTools(contextOf),
  ...assistantAccountTools(contextOf),
};
