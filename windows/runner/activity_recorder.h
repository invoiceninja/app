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
#include "activity_programs.h"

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
  ACTIVITY_NOINLINE LRESULT Handle(HWND window, UINT message, WPARAM wparam,
                                   LPARAM lparam);
  static void CALLBACK ForegroundChanged(HWINEVENTHOOK hook, DWORD event,
                                         HWND window, LONG object, LONG child,
                                         DWORD thread, DWORD time);

  bool Start(const flutter::EncodableMap& args);
  activity::Spans Stop();
  ACTIVITY_NOINLINE void AnswerStart(
      const flutter::EncodableMap* args,
      flutter::MethodResult<flutter::EncodableValue>& result);
  ACTIVITY_NOINLINE void AnswerStop(
      flutter::MethodResult<flutter::EncodableValue>& result);
  ACTIVITY_NOINLINE void KeepOpenSpan();
  ACTIVITY_NOINLINE void ReadFront();
  void Tick();
  void Away(activity::AwayReason reason);
  void Back(activity::AwayReason reason);
  void Deliver(const activity::Spans& spans);

  struct Lookups;
  void LookUp(const std::wstring& path);
  void TakeAnswers();
  flutter::EncodableList RunningApps();

  std::unique_ptr<flutter::MethodChannel<>> channel_;

  activity::SpanBuilder builder_;
  bool running_ = false;
  bool titles_ = false;
  std::vector<std::string> excluded_;
  std::vector<std::string> browsers_;
  // Who is recording: a quit's span is kept for them alone.
  std::string owner_;
  // Looks left at a window that would not say whose it is.
  int retries_ = 0;

  // Only while recording: a hidden top-level window for the timers, the power
  // broadcasts and the session's lock.
  HWND window_ = nullptr;
  HWINEVENTHOOK hook_ = nullptr;
  HPOWERNOTIFY display_ = nullptr;
  HPOWERNOTIFY suspend_ = nullptr;

  std::shared_ptr<Lookups> lookups_;
  // The programs looked up or being so, and the names they give themselves.
  std::set<std::wstring> asked_;
  std::map<std::wstring, std::string> names_;
  // The ones Windows offers for opening web links, as it said last, and the
  // programs it said so for since they came forward: only their titles are
  // read. For |unanswered_| it said nothing.
  std::set<std::wstring> web_checked_;
  std::set<std::wstring> unanswered_;
  WebPrograms web_;
};

#endif  // RUNNER_ACTIVITY_RECORDER_H_
