#ifndef RUNNER_ACTIVITY_CHANNEL_H_
#define RUNNER_ACTIVITY_CHANNEL_H_

#include <flutter_linux/flutter_linux.h>

#include <memory>

#include "activity_recorder.h"

// The `invoice_ninja/activity` channel on Linux: automatic timesheets'
// recorder (docs/automatic-timesheets.md § The Linux recorder). Idle for the
// timer's question is Dart's own (docs/idle-detection.md).
class ActivityChannel {
 public:
  explicit ActivityChannel(FlBinaryMessenger* messenger);
  ~ActivityChannel();

  ActivityChannel(const ActivityChannel&) = delete;
  ActivityChannel& operator=(const ActivityChannel&) = delete;

 private:
  static void OnCall(FlMethodChannel* channel, FlMethodCall* call,
                     gpointer data);
  ACTIVITY_NOINLINE void Answer(FlMethodCall* call);

  FlMethodChannel* channel_ = nullptr;
  std::unique_ptr<ActivityRecorder> recorder_;
};

#endif  // RUNNER_ACTIVITY_CHANNEL_H_
