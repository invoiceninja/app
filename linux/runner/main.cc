#include "font_guard.h"
#include "my_application.h"
#include "running_copy.h"

int main(int argc, char** argv) {
  // Before any thread exists: it may set FONTCONFIG_FILE.
  ninja_guard_fonts();
  g_autoptr(MyApplication) app = my_application_new();
  if (ninja_show_running_copy()) return 0;
  return g_application_run(G_APPLICATION(app), argc, argv);
}
