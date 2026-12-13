#ifndef RUNNER_HANG_DETECTOR_H_
#define RUNNER_HANG_DETECTOR_H_

#include <algorithm>
#include <cstdint>

// When a heartbeat that stopped, or every heartbeat saying a frame is stuck,
// is a freeze (docs/windows-hang-reports.md): HangWatchdog's arithmetic,
// apart from the clocks, the window and the files it reads and writes, so a
// unit test can step it (native_tests/cpp, docs/native-tests.md). Plain C++,
// no Windows headers.
class HangDetector {
 public:
  enum class Kind { kNone, kUi, kRaster };

  // How long the heartbeat may be missing (or every heartbeat may report a
  // frame stuck short of the screen) before it is a hang. Counted only while
  // the window is on screen and the machine is awake.
  static constexpr uint64_t kThresholdMs = 12000;
  // A stuck frame counts only while heartbeats arrive at least this often.
  static constexpr uint64_t kRasterNeedsPingsMs = 2500;
  // A tick longer than this (the watchdog itself starved, or suspended while
  // a dump was taken) counts as this much — never one jump past the
  // threshold.
  static constexpr uint64_t kMaxTickDeltaMs = 2000;

  struct Step {
    // A hang that starts with this tick, and how long it has been stuck.
    Kind detected = Kind::kNone;
    uint64_t stalled_ms = 0;
    // The open hang is over.
    bool recovered = false;
  };

  // How much of the time since |last_ms| a tick at |now_ms| counts.
  static uint64_t Delta(uint64_t last_ms, uint64_t now_ms) {
    return std::min<uint64_t>(now_ms - last_ms, kMaxTickDeltaMs);
  }

  // One tick, |delta_ms| after the last: |pinged| whether a heartbeat came
  // since, |frame_pending| what the latest one said, |shown| whether the
  // window is on the user's desktop.
  Step Tick(bool pinged, bool frame_pending, bool shown, uint64_t delta_ms) {
    Step step;
    if (pinged) {
      silent_ms_ = 0;
      if (!frame_pending) raster_ms_ = 0;
    } else if (shown) {
      silent_ms_ += delta_ms;
    }
    // On every tick, not only those a heartbeat landed on (it is half as
    // frequent as the tick) — but only while heartbeats are arriving: once
    // they stop, |frame_pending| is stale and the stall is the UI's.
    if (frame_pending && shown && silent_ms_ < kRasterNeedsPingsMs) {
      raster_ms_ += delta_ms;
    }

    if (kind_ == Kind::kNone) {
      if (silent_ms_ >= kThresholdMs) {
        step.detected = Kind::kUi;
        step.stalled_ms = silent_ms_;
      } else if (raster_ms_ >= kThresholdMs) {
        step.detected = Kind::kRaster;
        step.stalled_ms = raster_ms_;
      }
      if (step.detected != Kind::kNone) kind_ = step.detected;
    } else {
      // Over once the heartbeat is back — for a raster stall, once it also
      // says the frame got through. One report per episode: only then can
      // another be detected.
      step.recovered = pinged && (kind_ == Kind::kUi || !frame_pending);
      if (step.recovered) {
        kind_ = Kind::kNone;
        raster_ms_ = 0;
      }
    }
    return step;
  }

  // The open episode's kind, or kNone.
  Kind kind() const { return kind_; }

 private:
  // Awake, on-screen time with no heartbeat / with every heartbeat saying a
  // frame is stuck.
  uint64_t silent_ms_ = 0;
  uint64_t raster_ms_ = 0;
  Kind kind_ = Kind::kNone;
};

#endif  // RUNNER_HANG_DETECTOR_H_
