// Automatic timesheets' Linux recorder, run for real against an X server and
// two message buses, with made-up programs and stand-ins for the lock screen
// and logind (docs/native-tests.md). What it reads of a window is Xlib's and
// GIO's answer, so only this shows that no web page's title is kept.
//
//   tools/native_tests_linux_desktop.sh
#include <X11/Xatom.h>
#include <X11/Xutil.h>
#include <gdk/gdkx.h>

#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <cstring>

#include "activity_recorder.h"

namespace {

Display* display;
int failed = 0;
activity::Spans got;

void Check(bool ok, const char* what) {
  std::printf("%s %s\n", ok ? "ok  " : "FAIL", what);
  if (!ok) ++failed;
}

void Run(double seconds) {
  const gint64 end =
      g_get_monotonic_time() + static_cast<gint64>(seconds * 1e6);
  while (g_get_monotonic_time() < end) {
    while (g_main_context_iteration(nullptr, FALSE)) {
    }
    g_usleep(20000);
  }
}

Window Make(const char* window_class, const char* title, const char* role,
            Window owner = None) {
  Window window = XCreateSimpleWindow(display, DefaultRootWindow(display), 0, 0,
                                      50, 50, 0, 0, 0);
  if (window_class != nullptr) {
    XClassHint hint = {const_cast<char*>(window_class),
                       const_cast<char*>(window_class)};
    XSetClassHint(display, window, &hint);
  }
  const auto put = [window](const char* name, Atom type, const char* text) {
    XChangeProperty(display, window, XInternAtom(display, name, False), type, 8,
                    PropModeReplace,
                    reinterpret_cast<const unsigned char*>(text),
                    static_cast<int>(std::strlen(text)));
  };
  put("_NET_WM_NAME", XInternAtom(display, "UTF8_STRING", False), title);
  if (role != nullptr) put("WM_WINDOW_ROLE", XA_STRING, role);
  if (owner != None) XSetTransientForHint(display, window, owner);
  XMapWindow(display, window);
  XFlush(display);
  return window;
}

// What a window manager lists.
void Listed(const std::vector<Window>& windows) {
  XChangeProperty(display, DefaultRootWindow(display),
                  XInternAtom(display, "_NET_CLIENT_LIST", False), XA_WINDOW,
                  32, PropModeReplace,
                  reinterpret_cast<const unsigned char*>(windows.data()),
                  static_cast<int>(windows.size()));
  XFlush(display);
}

// What a window manager does when |window| comes forward.
void Front(Window window) {
  XChangeProperty(display, DefaultRootWindow(display),
                  XInternAtom(display, "_NET_ACTIVE_WINDOW", False), XA_WINDOW,
                  32, PropModeReplace,
                  reinterpret_cast<const unsigned char*>(&window), 1);
  XFlush(display);
}

// The spans of |windows| in front one after another, three seconds each.
activity::Spans Record(ActivityRecorder* recorder,
                       const ActivityRecorder::Settings& settings,
                       const std::vector<Window>& windows) {
  got.clear();
  Front(windows.front());
  Check(recorder->Start(settings), "starts");
  for (const Window window : windows) {
    Front(window);
    Run(3);
  }
  for (const activity::Span& span : recorder->Stop()) got.push_back(span);
  return got;
}

bool Holds(const activity::Spans& spans, const char* text) {
  for (const activity::Span& span : spans) {
    if (span.title.find(text) != std::string::npos) return true;
  }
  return false;
}

// ---- The lock screen and logind, on connections of their own.

bool saver_on = false;
bool session_locked = false;
bool session_active = true;
std::string session_asked;

constexpr char kXml[] =
    "<node><interface name='org.gnome.ScreenSaver'>"
    "<method name='GetActive'><arg type='b' direction='out'/></method>"
    "</interface><interface name='org.freedesktop.login1.Manager'>"
    "<method name='GetSession'><arg type='s' direction='in'/>"
    "<arg type='o' direction='out'/></method></interface>"
    "<interface name='org.freedesktop.login1.Session'>"
    "<property name='LockedHint' type='b' access='read'/>"
    "<property name='Active' type='b' access='read'/></interface></node>";
constexpr char kSession[] = "/org/freedesktop/login1/session/_32";

void OnMethod(GDBusConnection*, const gchar*, const gchar*, const gchar*,
              const gchar* method, GVariant* args,
              GDBusMethodInvocation* invocation, gpointer) {
  if (g_strcmp0(method, "GetActive") == 0) {
    g_dbus_method_invocation_return_value(invocation,
                                          g_variant_new("(b)", saver_on));
    return;
  }
  const gchar* id = nullptr;
  g_variant_get(args, "(&s)", &id);
  session_asked = id;
  g_dbus_method_invocation_return_value(invocation,
                                        g_variant_new("(o)", kSession));
}

GVariant* OnProperty(GDBusConnection*, const gchar*, const gchar*, const gchar*,
                     const gchar* name, GError**, gpointer) {
  return g_variant_new_boolean(g_strcmp0(name, "Active") == 0 ? session_active
                                                              : session_locked);
}

GDBusConnection* Serve(const char* address, const char* name,
                       std::vector<std::pair<const char*, int>> objects) {
  static GDBusNodeInfo* node = g_dbus_node_info_new_for_xml(kXml, nullptr);
  static const GDBusInterfaceVTable table = {OnMethod, OnProperty, nullptr, {}};
  GDBusConnection* bus = g_dbus_connection_new_for_address_sync(
      address,
      static_cast<GDBusConnectionFlags>(
          G_DBUS_CONNECTION_FLAGS_AUTHENTICATION_CLIENT |
          G_DBUS_CONNECTION_FLAGS_MESSAGE_BUS_CONNECTION),
      nullptr, nullptr, nullptr);
  if (bus == nullptr) return nullptr;
  for (const auto& object : objects) {
    g_dbus_connection_register_object(bus, object.first,
                                      node->interfaces[object.second], &table,
                                      nullptr, nullptr, nullptr);
  }
  g_bus_own_name_on_connection(bus, name, G_BUS_NAME_OWNER_FLAGS_NONE, nullptr,
                               nullptr, nullptr, nullptr);
  return bus;
}

}  // namespace

int main(int argc, char** argv) {
  gtk_init(&argc, &argv);
  display = XOpenDisplay(nullptr);

  Check(ActivityRecorder::Supported(), "an X11 session is supported");
  for (const char* name : {"WAYLAND_DISPLAY", "SNAP", "FLATPAK_ID"}) {
    g_setenv(name, "x", TRUE);
    Check(!ActivityRecorder::Supported(), name);
    g_unsetenv(name);
  }
  Check(ActivityRecorder::SinceInput().value_or(-1) >= 0, "idle is read");

  GDBusConnection* saver =
      Serve(g_getenv("DBUS_SESSION_BUS_ADDRESS"), "org.gnome.ScreenSaver",
            {{"/org/gnome/ScreenSaver", 0}});
  GDBusConnection* login =
      Serve(g_getenv("DBUS_SYSTEM_BUS_ADDRESS"), "org.freedesktop.login1",
            {{"/org/freedesktop/login1", 1}, {kSession, 2}});
  Check(saver != nullptr && login != nullptr, "the stand-ins answer");
  Run(1);

  ActivityRecorder recorder([](const activity::Spans& spans) {
    for (const activity::Span& span : spans) got.push_back(span);
  });
  Check(recorder.TitlesReadable(), "titles readable: a browser is installed");
  ActivityRecorder::Settings settings;
  settings.titles = true;
  settings.browsers = {"firefox"};
  settings.excluded = {"keepassxc"};

  // ---- What is read of a window.
  const Window doc = Make("Acme-Writer", "R\xC3\xA9sum\xC3\xA9", nullptr);
  const Window doc_dialog = Make("Acme-Writer", "Save As", nullptr, doc);
  activity::Spans spans = Record(&recorder, settings, {doc, doc_dialog});
  Check(spans.size() == 1 && spans[0].app_id == "acme-writer" &&
            spans[0].app_name == "Acme Writer" &&
            spans[0].title == "R\xC3\xA9sum\xC3\xA9" &&
            spans[0].end - spans[0].start > 5000,
        "a document: its program's name, its title, and its dialog's time");
  Check(session_asked == "auto", "with no session told, the one on the screen");

  const Window surf = Make("SurfClass", "PAGE", nullptr);
  const Window listed = Make("firefox", "PAGE", nullptr);
  const Window tarball = Make("firefox-odd", "PAGE", "browser");
  const Window tarball_dialog =
      Make("firefox-odd", "Save As", nullptr, tarball);
  const Window tarball_tools = Make("firefox-odd", "Tools - PAGE", "toolbox");
  const Window unknown = Make("Unknown", "PAGE", nullptr);
  spans = Record(&recorder, settings,
                 {surf, listed, tarball_dialog, tarball, tarball_tools,
                  unknown});
  Check(spans.size() == 4 && !Holds(spans, "PAGE") && !Holds(spans, "Save"),
        "no title of a browser: by its desktop file, listed, by its role, its "
        "dialogs and tools, or of a program not installed");

  // Installed, but nothing says it opens web links: its window does.
  const Window kiosk = Make("Kiosk", "PAGE", "browser");
  const Window kiosk_dialog = Make("Kiosk", "Print", nullptr, kiosk);
  const Window kiosk_tools = Make("Kiosk", "Tools - PAGE", "toolbox");
  spans = Record(&recorder, settings, {kiosk_dialog, kiosk_tools});
  Check(spans.size() == 1 && spans[0].app_name == "Kiosk" &&
            spans[0].title.empty(),
        "one window that says it shows pages is enough for all of them");

  Listed({doc, kiosk, kiosk_tools});
  spans = Record(&recorder, settings, {kiosk_tools});
  Check(spans.size() == 1 && spans[0].title.empty(),
        "one that never came forward, too");
  Check(recorder.RunningApps().size() == 2, "the open programs, once each");
  Listed({});

  const Window borrowed = Make("Acme-Writer", "Own", nullptr, surf);
  spans = Record(&recorder, settings, {borrowed});
  Check(spans.size() == 1 && spans[0].title == "Own",
        "another program's window lends no title");

  const Window vault = Make("KeePassXC", "VAULT", nullptr);
  const Window nameless = Make(nullptr, "GHOST", nullptr);
  spans = Record(&recorder, settings, {vault, nameless, doc});
  Check(spans.size() == 2 && spans[0].app_id == "excluded" &&
            spans[0].app_name.empty() && spans[0].title.empty() &&
            spans[1].app_id == "acme-writer",
        "excluded, or nameless: only the marker");

  const Window brief = Make("Acme-Writer", "Brief", nullptr);
  got.clear();
  Front(brief);
  recorder.Start(settings);
  Run(3);
  XDestroyWindow(display, brief);
  Front(None);
  Run(4);
  for (const activity::Span& span : recorder.Stop()) got.push_back(span);
  Check(got.size() == 2 && got[0].title == "Brief" &&
            got[0].end - got[0].start < 5000 && got[1].app_id == "excluded",
        "nothing in front: the closed program's time ends");

  // Gone before it is read: Xlib's own answer is to end the program.
  recorder.Start(settings);
  Run(1);
  Front(brief);
  Run(1);
  recorder.Stop();
  Check(true, "a window that has gone is read without harm");

  // ---- The lock, another session and sleep.
  const auto away = [](const activity::Spans& all) {
    int64_t total = 0;
    for (const activity::Span& span : all) {
      for (const activity::Gap& gap : span.gaps) {
        if (gap.away) total += gap.end - gap.start;
      }
    }
    return total;
  };
  saver_on = true;
  Check(Record(&recorder, settings, {doc}).empty(),
        "started under the lock screen: nothing");
  saver_on = false;
  session_locked = true;
  Check(Record(&recorder, settings, {doc}).empty(),
        "started with the session locked: nothing");
  session_locked = false;
  session_active = false;
  Check(Record(&recorder, settings, {doc}).empty(),
        "started in another user's session: nothing");
  session_active = true;

  const auto changed = [login](const char* key, bool value) {
    GVariantBuilder values;
    g_variant_builder_init(&values, G_VARIANT_TYPE("a{sv}"));
    g_variant_builder_add(&values, "{sv}", key, g_variant_new_boolean(value));
    g_dbus_connection_emit_signal(
        login, nullptr, kSession, "org.freedesktop.DBus.Properties",
        "PropertiesChanged",
        g_variant_new("(sa{sv}as)", "org.freedesktop.login1.Session", &values,
                      nullptr),
        nullptr);
  };
  const auto sleep = [login](bool on) {
    g_dbus_connection_emit_signal(
        login, nullptr, "/org/freedesktop/login1",
        "org.freedesktop.login1.Manager", "PrepareForSleep",
        g_variant_new("(b)", on), nullptr);
  };
  const auto lock = [saver](bool on) {
    g_dbus_connection_emit_signal(saver, nullptr, "/org/gnome/ScreenSaver",
                                  "org.gnome.ScreenSaver", "ActiveChanged",
                                  g_variant_new("(b)", on), nullptr);
  };
  const std::vector<std::pair<const char*, std::function<void(bool)>>> ways =
      {{"the lock screen", lock},
       {"the session locked", [&](bool on) { changed("LockedHint", on); }},
       {"another session", [&](bool on) { changed("Active", !on); }},
       {"sleep", sleep}};
  for (const auto& reason : ways) {
    got.clear();
    Front(doc);
    // Again at once, as a changed pause does: the second hears it all, too.
    recorder.Start(settings);
    recorder.Stop();
    recorder.Start(settings);
    Run(3);
    reason.second(true);
    Run(1);
    const size_t before = got.size();
    Front(vault);
    Run(3);
    Check(before == 1 && got.size() == 1, reason.first);
    reason.second(false);
    Front(doc);
    Run(3);
    for (const activity::Span& span : recorder.Stop()) got.push_back(span);
    Check(away(got) > 3000 && away(got) < 6000, "  and it is an away gap");
  }

  // ---- Stopping.
  got.clear();
  Front(surf);
  Run(3);
  Check(got.empty(), "stopped: nothing");
  Check(recorder.Start(settings) && recorder.Stop().empty(), "stopped at once");
  {
    ActivityRecorder gone([](const activity::Spans&) { std::abort(); });
    gone.Start(settings);
  }
  Run(1);
  Check(true, "gone before the buses answer");
  Check(recorder.RunningApps().empty(), "no list of windows, no apps");

  // Last: the system's bus goes. GIO's own default is to end the program.
  recorder.Start(settings);
  Run(1);
  g_dbus_connection_set_exit_on_close(login, FALSE);
  if (const char* pid = g_getenv("SYSTEM_BUS_PID")) {
    kill(static_cast<pid_t>(std::atoi(pid)), SIGTERM);
  }
  Run(2);
  Front(doc);
  Run(3);
  Check(!recorder.Stop().empty(), "it records on when the system's bus goes");

  std::printf("%d failed\n", failed);
  return failed == 0 ? 0 : 1;
}
