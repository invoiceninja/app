#ifndef RUNNER_ACTIVITY_RECORDER_H_
#define RUNNER_ACTIVITY_RECORDER_H_

#include <gtk/gtk.h>

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "../../native/activity_core.h"

// Automatic timesheets' recorder on a Linux desktop that runs X11
// (docs/automatic-timesheets.md § The Linux recorder): the program in front,
// its window's title (never a browser's or an excluded program's), idle, and
// sleep, a locked screen and another user's session as away. On Wayland a
// program can't see another's window, so there it never starts. The rules are
// native/activity_core.h's; Flutter's part is activity_channel.cc.
class ActivityRecorder {
 public:
  struct Settings {
    bool titles = false;
    std::vector<std::string> excluded;
    std::vector<std::string> browsers;
  };
  using OnSpans = std::function<void(const activity::Spans&)>;

  explicit ActivityRecorder(OnSpans on_spans);
  ~ActivityRecorder();

  ActivityRecorder(const ActivityRecorder&) = delete;
  ActivityRecorder& operator=(const ActivityRecorder&) = delete;

  // Whether this session's windows can be seen: X11, not XWayland, which
  // shows only some of them, and not from inside a sandbox.
  static bool Supported();

  // Milliseconds since the last input: when it was, never what it was. None
  // where the display can't say.
  static std::optional<int64_t> SinceInput();

  // Whether titles may be read: only where the installed browsers can be told.
  bool TitlesReadable();

  // False when it can't record here. While recording it only takes |settings|.
  bool Start(const Settings& settings);
  activity::Spans Stop();

  // The programs open now, as id and name, for Never recorded's Add app.
  std::vector<std::pair<std::string, std::string>> RunningApps();

 private:
  struct Program {
    std::string name;
    bool opens_web_links = false;
    bool installed = false;
  };

  static GdkFilterReturn OnXEvent(GdkXEvent* xevent, GdkEvent* event,
                                  gpointer data);
  static gboolean OnTick(gpointer data);
  static void OnSignal(GDBusConnection* bus, const gchar* sender,
                       const gchar* path, const gchar* interface,
                       const gchar* signal, GVariant* args, gpointer data);
  static void OnSystemBus(GObject* source, GAsyncResult* result, gpointer data);
  static void OnSessionBus(GObject* source, GAsyncResult* result,
                           gpointer data);
  static void OnSessionPath(GObject* source, GAsyncResult* result,
                            gpointer data);
  static void OnSessionState(GObject* source, GAsyncResult* result,
                             gpointer data);
  static void OnScreenSaverState(GObject* source, GAsyncResult* result,
                                 gpointer data);

  ACTIVITY_NOINLINE void ReadFront();
  ACTIVITY_NOINLINE void Tick();
  ACTIVITY_NOINLINE void TakeSignal(const gchar* signal, GVariant* args);
  void TakeSessionState(GVariant* properties);
  void Asked() { ++asking_; }
  void Answered();
  void Set(activity::AwayReason reason, bool away);
  void Deliver(const activity::Spans& spans);
  void ReadInstalled();
  Program ProgramFor(const std::string& window_class);

  OnSpans on_spans_;
  activity::SpanBuilder builder_;
  Settings settings_;
  bool running_ = false;
  guint tick_ = 0;
  // The recording that is on: an answer to an earlier one finds it gone.
  using Token = std::shared_ptr<ActivityRecorder*>;
  Token recording_;
  // The recorder that asked for a bus, or null when that recording is over.
  static ActivityRecorder* AskedBy(gpointer data);

  // The buses told of sleep and the lock, and what was asked of them. A stop
  // cancels |cancel_|, so no answer reaches a recorder that is gone.
  GCancellable* cancel_ = nullptr;
  GDBusConnection* system_ = nullptr;
  GDBusConnection* session_ = nullptr;
  std::vector<guint> system_ids_;
  std::vector<guint> session_ids_;
  // Questions at the start with no answer yet: until it is known whether the
  // screen is locked, nothing is read.
  int asking_ = 0;

  // The installed programs by window class and desktop file, small letters.
  std::map<std::string, Program> installed_;
  bool read_installed_ = false;
  bool browsers_known_ = false;
  // The programs, by id, one of whose windows said it shows web pages.
  std::set<std::string> seen_browsing_;
  // The ones whose open windows were all asked.
  std::set<std::string> looked_through_;
  GAppInfoMonitor* monitor_ = nullptr;
};

#endif  // RUNNER_ACTIVITY_RECORDER_H_
