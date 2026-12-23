#include "activity_recorder.h"

#include <gdk/gdkx.h>
#include <gio/gdesktopappinfo.h>
#include <X11/Xatom.h>
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/sync.h>

#include <chrono>
#include <cstring>
#include <set>

#include "activity_windows.h"

namespace {

using activity::AwayReason;
using activity::Spans;

// How often idle and the front window's title are read.
constexpr guint kTickSeconds = 15;

constexpr char kLogin[] = "org.freedesktop.login1";
constexpr char kLoginPath[] = "/org/freedesktop/login1";
constexpr char kLoginManager[] = "org.freedesktop.login1.Manager";
constexpr char kLoginSession[] = "org.freedesktop.login1.Session";
constexpr char kProperties[] = "org.freedesktop.DBus.Properties";

int64_t Now() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

Display* XDisplay() {
  GdkDisplay* display = gdk_display_get_default();
  return display != nullptr && GDK_IS_X11_DISPLAY(display)
             ? gdk_x11_display_get_xdisplay(display)
             : nullptr;
}

// A window can go between two calls, and Xlib ends the program on an error
// nobody expects.
class XErrors {
 public:
  XErrors() { gdk_x11_display_error_trap_push(gdk_display_get_default()); }
  ~XErrors() {
    gdk_x11_display_error_trap_pop_ignored(gdk_display_get_default());
  }
  XErrors(const XErrors&) = delete;
  XErrors& operator=(const XErrors&) = delete;
};

Atom AtomOf(Display* display, const char* name) {
  return XInternAtom(display, name, False);
}

// The bytes of a property of 8-bit items, at most 8 KB: a title needs less.
std::string BytesOf(Display* display, Window window, Atom property,
                    Atom type) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0;
  unsigned long left = 0;
  unsigned char* data = nullptr;
  if (XGetWindowProperty(display, window, property, 0, 2048, False, type,
                         &actual, &format, &count, &left, &data) != Success) {
    return std::string();
  }
  std::string out;
  if (data != nullptr) {
    if (format == 8) out.assign(reinterpret_cast<char*>(data), count);
    XFree(data);
  }
  return out;
}

std::vector<Window> WindowsOf(Display* display, Window window,
                              const char* name) {
  Atom actual = None;
  int format = 0;
  unsigned long count = 0;
  unsigned long left = 0;
  unsigned char* data = nullptr;
  std::vector<Window> out;
  if (XGetWindowProperty(display, window, AtomOf(display, name), 0, 4096,
                         False, XA_WINDOW, &actual, &format, &count, &left,
                         &data) != Success) {
    return out;
  }
  if (data != nullptr) {
    // Items of 32 bits come as longs.
    if (format == 32) {
      const auto* windows = reinterpret_cast<const unsigned long*>(data);
      out.assign(windows, windows + count);
    }
    XFree(data);
  }
  return out;
}

Window ActiveWindow(Display* display) {
  const std::vector<Window> found = WindowsOf(
      display, DefaultRootWindow(display), "_NET_ACTIVE_WINDOW");
  return found.empty() ? None : found.front();
}

// The program a window says it belongs to (WM_CLASS). A process id would not
// do: a sandboxed program gives the one it has inside.
std::string ClassOf(Display* display, Window window) {
  XClassHint hint = {};
  std::string out;
  if (XGetClassHint(display, window, &hint) != 0) {
    if (hint.res_class != nullptr) out = hint.res_class;
    if (out.empty() && hint.res_name != nullptr) out = hint.res_name;
    if (hint.res_name != nullptr) XFree(hint.res_name);
    if (hint.res_class != nullptr) XFree(hint.res_class);
  }
  return out;
}

std::string RoleOf(Display* display, Window window) {
  return BytesOf(display, window, AtomOf(display, "WM_WINDOW_ROLE"), XA_STRING);
}

std::string TextOf(Display* display, Window window) {
  std::string title =
      BytesOf(display, window, AtomOf(display, "_NET_WM_NAME"),
              AtomOf(display, "UTF8_STRING"));
  if (!title.empty()) return title;
  // An old program's, in Latin 1.
  const std::string old = BytesOf(display, window, XA_WM_NAME, XA_STRING);
  g_autofree gchar* text =
      g_convert(old.data(), static_cast<gssize>(old.size()), "UTF-8",
                "ISO-8859-1", nullptr, nullptr, nullptr);
  return text != nullptr ? text : std::string();
}

// |window| and, for a dialog, the windows it belongs to, the last one the
// document's. Only of the same program.
std::vector<Window> WithOwners(Display* display, Window window) {
  const std::string own = ClassOf(display, window);
  std::vector<Window> chain = {window};
  while (chain.size() < 8) {
    Window owner = None;
    if (XGetTransientForHint(display, chain.back(), &owner) == 0 ||
        owner == None || owner == chain.back() ||
        owner == DefaultRootWindow(display) ||
        ClassOf(display, owner) != own) {
      break;
    }
    chain.push_back(owner);
  }
  return chain;
}

// The title of the document in front, so "Save As" is not a document of its
// own.
std::string TitleOf(Display* display, const std::vector<Window>& chain) {
  const std::string title = TextOf(display, chain.back());
  return !title.empty() || chain.size() == 1 ? title
                                             : TextOf(display, chain.front());
}

// Whether any open window of the program |id| says it shows web pages.
bool HasBrowserWindow(Display* display, const std::string& id) {
  for (const Window window : WindowsOf(display, DefaultRootWindow(display),
                                       "_NET_CLIENT_LIST")) {
    if (activity::AsciiLower(activity::CleanUtf8(ClassOf(display, window))) ==
            id &&
        IsBrowserWindow(id, RoleOf(display, window))) {
      return true;
    }
  }
  return false;
}

// In a sandbox the installed browsers can't be told, and an unlisted one's
// title is a page.
bool IsSandboxed() {
  return g_getenv("SNAP") != nullptr || g_getenv("FLATPAK_ID") != nullptr;
}

}  // namespace

ActivityRecorder::ActivityRecorder(OnSpans on_spans)
    : on_spans_(std::move(on_spans)) {}

ActivityRecorder::~ActivityRecorder() {
  Stop();
  if (monitor_ != nullptr) {
    g_signal_handlers_disconnect_by_data(monitor_, this);
    g_object_unref(monitor_);
  }
}

bool ActivityRecorder::Supported() {
  if (XDisplay() == nullptr || IsSandboxed()) return false;
  const gchar* wayland = g_getenv("WAYLAND_DISPLAY");
  return (wayland == nullptr || wayland[0] == '\0') &&
         g_strcmp0(g_getenv("XDG_SESSION_TYPE"), "wayland") != 0;
}

std::optional<int64_t> ActivityRecorder::SinceInput() {
  Display* display = XDisplay();
  if (display == nullptr) return std::nullopt;
  // The X server's own count of idle milliseconds, on every desktop.
  static const XSyncCounter counter = [display]() -> XSyncCounter {
    int ignored = 0;
    int major = 0;
    int minor = 0;
    if (!XSyncQueryExtension(display, &ignored, &ignored) ||
        !XSyncInitialize(display, &major, &minor)) {
      return None;
    }
    int count = 0;
    XSyncSystemCounter* counters = XSyncListSystemCounters(display, &count);
    XSyncCounter found = None;
    for (int i = 0; i < count; ++i) {
      if (std::strcmp(counters[i].name, "IDLETIME") == 0) {
        found = counters[i].counter;
      }
    }
    if (counters != nullptr) XSyncFreeSystemCounterList(counters);
    return found;
  }();
  if (counter == None) return std::nullopt;
  XSyncValue value;
  const XErrors errors;
  if (!XSyncQueryCounter(display, counter, &value)) return std::nullopt;
  return (static_cast<int64_t>(XSyncValueHigh32(value)) << 32) |
         XSyncValueLow32(value);
}

bool ActivityRecorder::TitlesReadable() {
  ReadInstalled();
  return browsers_known_;
}

bool ActivityRecorder::Start(const Settings& settings) {
  if (!Supported()) return false;
  settings_ = settings;
  // Without the list of browsers no title is safe to read.
  if (settings_.browsers.empty()) settings_.titles = false;
  if (running_) return true;
  running_ = true;
  builder_ = activity::SpanBuilder();
  GdkWindow* root = gdk_get_default_root_window();
  gdk_window_set_events(
      root, static_cast<GdkEventMask>(gdk_window_get_events(root) |
                                      GDK_PROPERTY_CHANGE_MASK));
  gdk_window_add_filter(root, OnXEvent, this);
  tick_ = g_timeout_add_seconds(kTickSeconds, OnTick, this);
  cancel_ = g_cancellable_new();
  // Each tells first whether the user is away already. ReadFront waits for
  // both, or for the first tick.
  //
  // Not cancelled by a stop: the app has one connection to each bus, and a
  // cancel while it is being made fails it for the recording after, too.
  recording_ = std::make_shared<ActivityRecorder*>(this);
  Asked();
  g_bus_get(G_BUS_TYPE_SYSTEM, nullptr, OnSystemBus,
            new std::weak_ptr<ActivityRecorder*>(recording_));
  Asked();
  g_bus_get(G_BUS_TYPE_SESSION, nullptr, OnSessionBus,
            new std::weak_ptr<ActivityRecorder*>(recording_));
  return true;
}

Spans ActivityRecorder::Stop() {
  if (!running_) return {};
  running_ = false;
  settings_ = Settings();
  gdk_window_remove_filter(gdk_get_default_root_window(), OnXEvent, this);
  g_source_remove(tick_);
  tick_ = 0;
  asking_ = 0;
  recording_.reset();
  seen_browsing_.clear();
  looked_through_.clear();
  g_cancellable_cancel(cancel_);
  g_clear_object(&cancel_);
  for (const guint id : system_ids_) {
    g_dbus_connection_signal_unsubscribe(system_, id);
  }
  for (const guint id : session_ids_) {
    g_dbus_connection_signal_unsubscribe(session_, id);
  }
  system_ids_.clear();
  session_ids_.clear();
  g_clear_object(&system_);
  g_clear_object(&session_);
  const int64_t now = Now();
  Spans spans = builder_.CatchUp(now);
  for (activity::Span& span : builder_.Finish(now)) {
    spans.push_back(std::move(span));
  }
  return spans;
}

GdkFilterReturn ActivityRecorder::OnXEvent(GdkXEvent* xevent, GdkEvent*,
                                           gpointer data) {
  const auto* event = static_cast<const XEvent*>(xevent);
  if (event->type == PropertyNotify &&
      event->xproperty.atom ==
          AtomOf(event->xproperty.display, "_NET_ACTIVE_WINDOW")) {
    static_cast<ActivityRecorder*>(data)->ReadFront();
    activity::ScrubStack();
  }
  return GDK_FILTER_CONTINUE;
}

gboolean ActivityRecorder::OnTick(gpointer data) {
  static_cast<ActivityRecorder*>(data)->Tick();
  activity::ScrubStack();
  return G_SOURCE_CONTINUE;
}

void ActivityRecorder::Tick() {
  // An answer this late is not waited for.
  asking_ = 0;
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  if (const std::optional<int64_t> idle = SinceInput()) {
    Deliver(builder_.Tick(*idle, now));
    // The buses say when a lock or another session ends, and what is typed
    // there is not work. Only a sleep's end can go missing.
    builder_.SeenWhileAway(*idle, builder_.is_only_asleep(), now);
  }
  // A title changes with no event (another document in the same program): read
  // again, unless the user is not there to change it.
  if (!builder_.is_idle() && !builder_.is_away()) ReadFront();
}

void ActivityRecorder::ReadFront() {
  if (!running_ || asking_ > 0) return;
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  if (builder_.is_away()) return;
  Display* display = XDisplay();
  if (display == nullptr) return;
  const XErrors errors;
  const Window front = ActiveWindow(display);
  // Nothing in front: for a moment between two windows, which never settles,
  // or the desktop itself, perhaps after the last program closed.
  const std::string window_class =
      front == None ? "" : activity::CleanUtf8(ClassOf(display, front));
  const std::string id = activity::AsciiLower(window_class);
  // A window that won't say whose it is ends the span before it, as an
  // excluded program does, and is never stored. Nothing more is asked about
  // either.
  if (id.empty() || activity::Covered(id, settings_.excluded)) {
    Deliver(builder_.Front(activity::kExcludedAppId, "", "", now));
    return;
  }
  const Program program = ProgramFor(window_class);
  const std::vector<Window> chain = WithOwners(display, front);
  std::vector<std::string> roles;
  for (const Window window : chain) {
    roles.push_back(RoleOf(display, window));
  }
  // Once is enough: its other windows (developer tools) don't say it.
  if (MayShowWebPages(id, true, false, roles)) seen_browsing_.insert(id);
  // The first of its windows to come forward may be one that doesn't.
  if (settings_.titles && looked_through_.insert(id).second &&
      HasBrowserWindow(display, id)) {
    seen_browsing_.insert(id);
  }
  const activity::Shown shown = activity::ShownApp(
      id, program.name, settings_.excluded, settings_.browsers,
      !browsers_known_ || seen_browsing_.count(id) != 0 ||
          MayShowWebPages(id, program.installed, program.opens_web_links,
                          roles));
  Deliver(builder_.Front(
      shown.id, shown.name,
      settings_.titles && shown.read_title ? TitleOf(display, chain) : "",
      now));
}

void ActivityRecorder::Set(AwayReason reason, bool away) {
  if (!running_) return;
  const int64_t now = Now();
  Deliver(builder_.CatchUp(now));
  if (away) {
    Deliver(builder_.Away(reason, now));
    return;
  }
  const bool was_away = builder_.is_away();
  builder_.Back(reason, now);
  if (was_away && !builder_.is_away()) ReadFront();
}

void ActivityRecorder::Deliver(const Spans& spans) {
  if (!spans.empty()) on_spans_(spans);
}

// The installed programs, with their own names and which open web links. Read
// once, and again after one is installed or removed.
void ActivityRecorder::ReadInstalled() {
  if (read_installed_) return;
  read_installed_ = true;
  installed_.clear();
  browsers_known_ = false;
  if (monitor_ == nullptr) {
    monitor_ = g_app_info_monitor_get();
    g_signal_connect_swapped(
        monitor_, "changed", G_CALLBACK(+[](ActivityRecorder* self) {
          self->read_installed_ = false;
        }),
        this);
  }
  std::set<std::string> web;
  GList* handlers = g_app_info_get_all_for_type("x-scheme-handler/https");
  for (GList* item = handlers; item != nullptr; item = item->next) {
    const gchar* id = g_app_info_get_id(G_APP_INFO(item->data));
    if (id != nullptr) web.insert(id);
  }
  g_list_free_full(handlers, g_object_unref);
  browsers_known_ = !web.empty();

  GList* all = g_app_info_get_all();
  for (GList* item = all; item != nullptr; item = item->next) {
    GAppInfo* info = G_APP_INFO(item->data);
    const gchar* id = g_app_info_get_id(info);
    if (id == nullptr || !G_IS_DESKTOP_APP_INFO(info)) continue;
    const gchar* name = g_app_info_get_display_name(info);
    const Program program = {activity::KeptTitle(name != nullptr ? name : ""),
                             web.count(id) != 0, true};
    const gchar* window_class =
        g_desktop_app_info_get_startup_wm_class(G_DESKTOP_APP_INFO(info));
    for (const std::string& key :
         ProgramKeys(id, window_class != nullptr ? window_class : "")) {
      const auto added = installed_.emplace(key, program);
      // Two of one key: a browser if either is.
      if (!added.second && program.opens_web_links) {
        added.first->second.opens_web_links = true;
      }
    }
  }
  g_list_free_full(all, g_object_unref);
}

ActivityRecorder::Program ActivityRecorder::ProgramFor(
    const std::string& window_class) {
  ReadInstalled();
  const auto found = installed_.find(activity::AsciiLower(window_class));
  if (found != installed_.end() && !found->second.name.empty()) {
    return found->second;
  }
  return {activity::KeptTitle(window_class),
          found != installed_.end() && found->second.opens_web_links,
          found != installed_.end()};
}

std::vector<std::pair<std::string, std::string>>
ActivityRecorder::RunningApps() {
  std::vector<std::pair<std::string, std::string>> out;
  Display* display = XDisplay();
  if (display == nullptr || !Supported()) return out;
  const XErrors errors;
  const std::string own = activity::AsciiLower(gdk_get_program_class());
  std::set<std::string> taken = {own};
  for (const Window window : WindowsOf(
           display, DefaultRootWindow(display), "_NET_CLIENT_LIST")) {
    const std::string window_class =
        activity::CleanUtf8(ClassOf(display, window));
    const std::string id = activity::AsciiLower(window_class);
    if (id.empty() || !taken.insert(id).second) continue;
    out.emplace_back(id, ProgramFor(window_class).name);
  }
  return out;
}

// The answers below. One that was cancelled must touch nothing: |data| may be
// gone. Any other failure is an answer too: a sleep still shows as a tick that
// never came, and a lock as idle.
void ActivityRecorder::Answered() {
  if (asking_ > 0 && --asking_ == 0) {
    ReadFront();
    activity::ScrubStack();
  }
}

ActivityRecorder* ActivityRecorder::AskedBy(gpointer data) {
  const std::unique_ptr<std::weak_ptr<ActivityRecorder*>> asked(
      static_cast<std::weak_ptr<ActivityRecorder*>*>(data));
  const Token recording = asked->lock();
  return recording != nullptr ? *recording : nullptr;
}

void ActivityRecorder::OnSystemBus(GObject*, GAsyncResult* result,
                                   gpointer data) {
  g_autoptr(GError) error = nullptr;
  GDBusConnection* bus = g_bus_get_finish(result, &error);
  ActivityRecorder* self = AskedBy(data);
  if (self == nullptr) {
    g_clear_object(&bus);
    return;
  }
  if (bus != nullptr) {
    self->system_ = bus;
    // Else GIO ends the app when the system's bus goes.
    g_dbus_connection_set_exit_on_close(bus, FALSE);
    self->system_ids_.push_back(g_dbus_connection_signal_subscribe(
        bus, kLogin, kLoginManager, "PrepareForSleep", kLoginPath, nullptr,
        G_DBUS_SIGNAL_FLAGS_NONE, OnSignal, self, nullptr));
    // A program started from GNOME's dock isn't told its session: "auto" is
    // then the user's own on the screen.
    const gchar* session = g_getenv("XDG_SESSION_ID");
    self->Asked();
    g_dbus_connection_call(
        bus, kLogin, kLoginPath, kLoginManager, "GetSession",
        g_variant_new("(s)", session != nullptr ? session : "auto"),
        G_VARIANT_TYPE("(o)"), G_DBUS_CALL_FLAGS_NONE, 2000, self->cancel_,
        OnSessionPath, self);
  }
  self->Answered();
}

void ActivityRecorder::OnSessionPath(GObject* source, GAsyncResult* result,
                                     gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  auto* self = static_cast<ActivityRecorder*>(data);
  if (answer != nullptr) {
    const gchar* path = nullptr;
    g_variant_get(answer, "(&o)", &path);
    self->system_ids_.push_back(g_dbus_connection_signal_subscribe(
        self->system_, kLogin, kProperties, "PropertiesChanged", path,
        kLoginSession, G_DBUS_SIGNAL_FLAGS_NONE, OnSignal, self, nullptr));
    self->Asked();
    g_dbus_connection_call(self->system_, kLogin, path, kProperties, "GetAll",
                           g_variant_new("(s)", kLoginSession),
                           G_VARIANT_TYPE("(a{sv})"), G_DBUS_CALL_FLAGS_NONE,
                           2000, self->cancel_, OnSessionState, self);
  }
  self->Answered();
}

void ActivityRecorder::OnSessionState(GObject* source, GAsyncResult* result,
                                      gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  auto* self = static_cast<ActivityRecorder*>(data);
  if (answer != nullptr) {
    g_autoptr(GVariant) properties = g_variant_get_child_value(answer, 0);
    self->TakeSessionState(properties);
  }
  self->Answered();
}

void ActivityRecorder::OnSessionBus(GObject*, GAsyncResult* result,
                                    gpointer data) {
  g_autoptr(GError) error = nullptr;
  GDBusConnection* bus = g_bus_get_finish(result, &error);
  ActivityRecorder* self = AskedBy(data);
  if (self == nullptr) {
    g_clear_object(&bus);
    return;
  }
  if (bus != nullptr) {
    self->session_ = bus;
    // The same on every desktop, each under a name of its own.
    static constexpr const char* kScreenSavers[][2] = {
        {"org.freedesktop.ScreenSaver", "/org/freedesktop/ScreenSaver"},
        {"org.gnome.ScreenSaver", "/org/gnome/ScreenSaver"},
        {"org.cinnamon.ScreenSaver", "/org/cinnamon/ScreenSaver"},
        {"org.mate.ScreenSaver", "/org/mate/ScreenSaver"},
        {"org.xfce.ScreenSaver", "/org/xfce/ScreenSaver"},
    };
    for (const auto& [name, path] : kScreenSavers) {
      self->session_ids_.push_back(g_dbus_connection_signal_subscribe(
          bus, nullptr, name, "ActiveChanged", nullptr, nullptr,
          G_DBUS_SIGNAL_FLAGS_NONE, OnSignal, self, nullptr));
      self->Asked();
      g_dbus_connection_call(bus, name, path, name, "GetActive", nullptr,
                             G_VARIANT_TYPE("(b)"),
                             G_DBUS_CALL_FLAGS_NO_AUTO_START, 2000,
                             self->cancel_, OnScreenSaverState, self);
    }
  }
  self->Answered();
}

void ActivityRecorder::OnScreenSaverState(GObject* source,
                                          GAsyncResult* result,
                                          gpointer data) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) answer = g_dbus_connection_call_finish(
      G_DBUS_CONNECTION(source), result, &error);
  if (g_error_matches(error, G_IO_ERROR, G_IO_ERROR_CANCELLED)) return;
  auto* self = static_cast<ActivityRecorder*>(data);
  gboolean on = FALSE;
  if (answer != nullptr) g_variant_get(answer, "(b)", &on);
  // Only a yes: one that is off says nothing of another that is on.
  if (on) self->Set(AwayReason::kDisplay, true);
  self->Answered();
}

void ActivityRecorder::OnSignal(GDBusConnection*, const gchar*, const gchar*,
                                const gchar*, const gchar* signal,
                                GVariant* args, gpointer data) {
  static_cast<ActivityRecorder*>(data)->TakeSignal(signal, args);
  activity::ScrubStack();
}

void ActivityRecorder::TakeSignal(const gchar* signal, GVariant* args) {
  if (g_strcmp0(signal, "PropertiesChanged") == 0) {
    if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(sa{sv}as)"))) return;
    g_autoptr(GVariant) changed = g_variant_get_child_value(args, 1);
    TakeSessionState(changed);
    return;
  }
  if (!g_variant_is_of_type(args, G_VARIANT_TYPE("(b)"))) return;
  gboolean on = FALSE;
  g_variant_get(args, "(b)", &on);
  Set(g_strcmp0(signal, "PrepareForSleep") == 0 ? AwayReason::kSleep
                                                : AwayReason::kDisplay,
      on);
}

// Whether the session is locked, or another user's is on the screen.
void ActivityRecorder::TakeSessionState(GVariant* properties) {
  gboolean value = FALSE;
  if (g_variant_lookup(properties, "LockedHint", "b", &value)) {
    Set(AwayReason::kLocked, value);
  }
  if (g_variant_lookup(properties, "Active", "b", &value)) {
    Set(AwayReason::kSession, !value);
  }
}
