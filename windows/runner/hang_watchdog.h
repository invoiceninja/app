#ifndef RUNNER_HANG_WATCHDOG_H_
#define RUNNER_HANG_WATCHDOG_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <mutex>
#include <string>
#include <thread>

// The Windows half of `invoice_ninja/hang_watchdog` (`HangWatchdog` in
// lib/app/hang_watchdog.dart, docs/windows-hang-reports.md).
//
// A freeze on Windows reports nothing on its own: the message loop can stay
// alive while the Dart UI isolate or the raster thread is stuck, and Sentry
// has no app-hang detection on this platform. So Dart sends a heartbeat
// (`ping`, every second) and a background thread here watches for it to stop.
//
// `ping {report, framePending}` replies true when a hang this process
// recorded has ended and its report is ready to send. `report` is whether
// the user's crash-reporting opt-in allows a report at all (nothing is
// written to disk otherwise); `framePending` is Dart's view that a frame it
// built has not reached the screen for a few seconds (a raster stall, which
// leaves the heartbeat itself running). `reportsDirectory` replies the folder
// the reports go to.
//
// A hang is declared after kHangThresholdMs of AWAKE time (unbiased interrupt
// time, which stops while the machine sleeps) with the window visible on the
// user's desktop and no heartbeat, or with every heartbeat reporting a
// pending frame. Then a child process (this exe, `--in-hang-dump=`) writes a
// minidump of this one, and a JSON sidecar is written beside it. One report
// per episode: the watchdog re-arms only once the heartbeat comes back.
class HangWatchdog {
 public:
  HangWatchdog(flutter::BinaryMessenger* messenger, HWND window);
  // Stops and joins the watchdog thread (prompt even mid-dump).
  ~HangWatchdog();

  HangWatchdog(const HangWatchdog&) = delete;
  HangWatchdog& operator=(const HangWatchdog&) = delete;

 private:
  enum class Kind { kNone, kUi, kRaster };

  // A point to measure CPU use from: when, and the process's and the platform
  // thread's CPU time then (100-ns units).
  struct CpuMark {
    ULONGLONG at_ms = 0;
    ULONGLONG process = 0;
    ULONGLONG thread = 0;
  };

  // Platform thread: records a heartbeat, starting the thread on the first.
  // Returns whether a recovered report is ready (and clears that flag).
  bool Heartbeat(bool report, bool frame_pending);

  void Run();
  // Watchdog thread: one step, every 500 ms.
  void Tick(ULONGLONG now_ms, ULONGLONG delta_ms);
  // Watchdog thread: writes the dump and the sidecar for a new episode.
  void Record(Kind kind, ULONGLONG stalled_ms, const CpuMark& mark,
              ULONGLONG now_ms);
  // Watchdog thread: (re)writes the current episode's sidecar.
  bool WriteSidecar();

  std::unique_ptr<flutter::MethodChannel<>> channel_;
  HWND window_;
  // This process's pid and creation time; see LaunchId().
  std::string launch_id_;
  // A handle to the platform thread (the one that constructs this object),
  // for its CPU time across a stall.
  HANDLE platform_thread_ = nullptr;
  HANDLE stop_event_ = nullptr;
  std::thread worker_;

  // Guards the fields from here to |kind_|, which the platform thread's
  // heartbeat and the watchdog thread share. Never held across file I/O or
  // the dump.
  std::mutex mutex_;
  bool started_ = false;
  bool report_ = false;
  bool frame_pending_ = false;
  ULONGLONG pings_ = 0;
  bool ready_ = false;
  ULONGLONG seen_pings_ = 0;
  // Awake, on-screen time with no heartbeat / with every heartbeat saying a
  // frame is stuck.
  ULONGLONG silent_ms_ = 0;
  ULONGLONG raster_ms_ = 0;
  // At the last heartbeat, and at the last one with no frame stuck.
  CpuMark ui_mark_;
  CpuMark raster_mark_;
  // The open episode's kind, or kNone.
  Kind kind_ = Kind::kNone;

  // Watchdog thread only.
  ULONGLONG hang_started_ms_ = 0;
  ULONGLONG last_rewrite_ms_ = 0;
  std::wstring dir_;
  // The open episode's file stem; empty when nothing was written for it.
  std::wstring stem_;
  // The sidecar's members up to the episode's changing state, built once at
  // detection so a rewrite only appends `recovered` and `durationMs`.
  std::string facts_json_;
  bool recovered_ = false;
  ULONGLONG duration_ms_ = 0;
  // Read once when the thread starts, while the process is healthy: a DXGI
  // call during a GPU hang could block on the same driver.
  std::string gpus_json_ = "[]";
};

// When this process was launched as the dump writer (`--in-hang-dump=<pid>
// <path>`), writes the minidump of <pid> to <path>, sets |exit_code| and
// returns true. Called first thing in wWinMain, before the single-instance
// check (which would otherwise hand the "launch" to the hung window).
bool RunHangDumpWriterIfRequested(int* exit_code);

#endif  // RUNNER_HANG_WATCHDOG_H_
