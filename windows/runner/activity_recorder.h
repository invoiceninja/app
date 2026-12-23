#ifndef RUNNER_ACTIVITY_RECORDER_H_
#define RUNNER_ACTIVITY_RECORDER_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

#include "../../native/activity_core.h"

// The `invoice_ninja/activity` channel: how long the keyboard and mouse have
// been idle (docs/idle-detection.md), and automatic timesheets' recorder on
// Windows (docs/automatic-timesheets.md § The Windows recorder).
//
// It records only between Dart's `recorderStart` and a stop: the program in
// front, its window's title (never a browser's or an excluded program's), idle
// from GetLastInputInfo, and sleep, a locked screen, a display gone off and
// another user's session as away. It asks Windows only what any program may
// ask, needs no permission, reads no key and no picture of the screen, and
// logs nothing. The rules are native/activity_core.h's.
class ActivityRecorder {
 public:
  explicit ActivityRecorder(flutter::BinaryMessenger* messenger);
  ~ActivityRecorder();

  ActivityRecorder(const ActivityRecorder&) = delete;
  ActivityRecorder& operator=(const ActivityRecorder&) = delete;

  // The app is ending: recording stops, and the span it was in is kept,
  // encrypted, for the next launch.
  void StopForQuit();

 private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  LRESULT Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam);
  static void CALLBACK ForegroundChanged(HWINEVENTHOOK hook, DWORD event,
                                         HWND window, LONG object, LONG child,
                                         DWORD thread, DWORD time);

  void Start(const flutter::EncodableMap& args);
  activity::Spans Stop();
  void ReadFront();
  void Tick();
  void Away(activity::AwayReason reason);
  void Back(activity::AwayReason reason);
  void Deliver(const activity::Spans& spans);

  // The name a program gives itself, else its file's; read once a program.
  std::string NameOf(const std::wstring& path);
  // Whether Windows offers the program at |path| for opening web links.
  bool OpensWebLinks(const std::wstring& path);
  flutter::EncodableList RunningApps();

  std::unique_ptr<flutter::MethodChannel<>> channel_;

  activity::SpanBuilder builder_;
  bool running_ = false;
  bool titles_ = false;
  std::vector<std::string> excluded_;
  std::vector<std::string> browsers_;
  // Who is recording: a quit's span is kept for them alone.
  std::string owner_;
  int64_t last_tick_ = 0;
  // Looks left at a window that would not say whose it is.
  int retries_ = 0;
  // Asking about web links can run other messages, a switch of program among
  // them.
  bool reading_ = false;

  // Only while recording: a hidden top-level window for the timers, the power
  // broadcasts and the session's lock.
  HWND window_ = nullptr;
  HWINEVENTHOOK hook_ = nullptr;
  HPOWERNOTIFY display_ = nullptr;

  std::map<std::wstring, std::string> names_;
  std::set<std::wstring> seen_;
  std::set<std::wstring> web_apps_;
};

#endif  // RUNNER_ACTIVITY_RECORDER_H_
