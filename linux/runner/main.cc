#include "font_guard.h"
#include "my_application.h"
#include "running_copy.h"
#include "running_copy_request.h"

int main(int argc, char** argv) {
  // Before any thread exists: it may set FONTCONFIG_FILE.
  ninja_guard_fonts();
  g_autoptr(MyApplication) app = my_application_new();
  // `--toggle-timer` / `--log-time`: the running copy runs it (global
  // shortcuts on Linux, docs/global-hotkeys.md). With none running, the app
  // opens.
  if (ninja_show_running_copy(ninja_command_of(argc, argv))) return 0;
  return g_application_run(G_APPLICATION(app), argc, argv);
}
