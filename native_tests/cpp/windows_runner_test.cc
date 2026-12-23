// windows/runner's pure logic: the freeze detector and the tray's text.
#include <cstdint>
#include <string>

#include "activity_programs.h"
#include "check.h"
#include "global_hotkey_keys.h"
#include "hang_detector.h"
#include "tray_text.h"

namespace {

using Kind = HangDetector::Kind;
constexpr uint64_t kTick = 500;

// Steps |detector| |ticks| times, |shown|, with a heartbeat every |ping_every|
// ticks (0: none) saying |frame_pending|; returns the first detection.
HangDetector::Step Run(HangDetector& detector, int ticks, bool shown,
                       int ping_every, bool frame_pending, int* at = nullptr) {
  for (int i = 1; i <= ticks; ++i) {
    const bool pinged = ping_every > 0 && i % ping_every == 0;
    const HangDetector::Step step =
        detector.Tick(pinged, frame_pending, shown, kTick);
    if (step.detected != Kind::kNone) {
      if (at != nullptr) *at = i;
      return step;
    }
  }
  return HangDetector::Step();
}

}  // namespace

TEST(heartbeat_missing_for_twelve_seconds_is_a_ui_hang) {
  HangDetector detector;
  int at = 0;
  const auto step = Run(detector, 100, true, 0, false, &at);
  CHECK(step.detected == Kind::kUi);
  CHECK_EQ(at, 24);  // 24 ticks of 500 ms.
  CHECK_EQ(step.stalled_ms, HangDetector::kThresholdMs);
  CHECK(detector.kind() == Kind::kUi);
}

TEST(a_steady_heartbeat_is_never_a_hang) {
  HangDetector detector;
  CHECK(Run(detector, 10000, true, 2, false).detected == Kind::kNone);
}

TEST(a_hidden_window_or_a_sleeping_machine_is_never_a_hang) {
  HangDetector detector;
  CHECK(Run(detector, 10000, false, 0, false).detected == Kind::kNone);
  CHECK(Run(detector, 10000, false, 0, true).detected == Kind::kNone);
}

TEST(a_frame_stuck_while_heartbeats_arrive_is_a_raster_hang) {
  HangDetector detector;
  int at = 0;
  const auto step = Run(detector, 100, true, 2, true, &at);
  CHECK(step.detected == Kind::kRaster);
  CHECK_EQ(at, 24);
}

TEST(a_stuck_frame_stops_counting_once_heartbeats_stop) {
  HangDetector detector;
  // Pinged, frame pending, then silence: the stall is the UI's, found at the
  // UI's threshold, never a raster hang counted off a stale flag.
  detector.Tick(true, true, true, kTick);
  int at = 0;
  const auto step = Run(detector, 100, true, 0, true, &at);
  CHECK(step.detected == Kind::kUi);
}

TEST(one_report_per_episode_and_rearmed_by_the_heartbeat) {
  HangDetector detector;
  CHECK(Run(detector, 100, true, 0, false).detected == Kind::kUi);
  // Still stuck: no second detection.
  CHECK(Run(detector, 1000, true, 0, false).detected == Kind::kNone);
  const auto back = detector.Tick(true, false, true, kTick);
  CHECK(back.recovered);
  CHECK(detector.kind() == Kind::kNone);
  // A new episode can be found.
  CHECK(Run(detector, 100, true, 0, false).detected == Kind::kUi);
}

TEST(a_raster_hang_is_over_only_once_the_frame_got_through) {
  HangDetector detector;
  CHECK(Run(detector, 100, true, 2, true).detected == Kind::kRaster);
  CHECK(!detector.Tick(true, true, true, kTick).recovered);
  CHECK(detector.Tick(true, false, true, kTick).recovered);
}

TEST(a_long_tick_counts_as_two_seconds) {
  CHECK_EQ(HangDetector::Delta(1000, 1500), 500u);
  CHECK_EQ(HangDetector::Delta(1000, 1000 + 60 * 60 * 1000),
           HangDetector::kMaxTickDeltaMs);
  // A clock that went back wraps, and still counts as at most two seconds.
  CHECK_EQ(HangDetector::Delta(5000, 4000), HangDetector::kMaxTickDeltaMs);
  // A suspended watchdog (a dump being written) is never one jump past the
  // threshold: six ticks of two seconds.
  HangDetector detector;
  int ticks = 0;
  HangDetector::Step step;
  while (step.detected == Kind::kNone && ticks < 100) {
    step = detector.Tick(false, false, true,
                         HangDetector::Delta(0, 3600 * 1000));
    ++ticks;
  }
  CHECK_EQ(ticks, 6);
}

TEST(menu_labels) {
  CHECK_EQ(TrayMenuLabel("Homepage", "1:02:03"), "Homepage\t1:02:03");
  CHECK_EQ(TrayMenuLabel("Bramble & Oak", ""), "Bramble && Oak");
  CHECK_EQ(TrayMenuLabel("a\tb", "0:01"), "a b\t0:01");
  CHECK_EQ(TrayMenuLabel("&&", ""), "&&&&");
  CHECK_EQ(TrayMenuLabel("", ""), "");
  // Multi-byte UTF-8 passes through whole.
  CHECK_EQ(TrayMenuLabel("Caf\xC3\xA9 \xF0\x9F\xA5\xB7", ""), "Caf\xC3\xA9 \xF0\x9F\xA5\xB7");
}

TEST(icon_sizes) {
  CHECK(TrayIconFits(16, 16 * 16 * 4));
  CHECK(TrayIconFits(256, 256 * 256 * 4));
  CHECK(!TrayIconFits(257, 257 * 257 * 4));
  CHECK(!TrayIconFits(0, 0));
  CHECK(!TrayIconFits(-4, 64));
  CHECK(!TrayIconFits(16, 16 * 16 * 4 - 1));
  CHECK(!TrayIconFits(16, 16 * 16 * 4 + 4));
  CHECK(!TrayIconFits(1LL << 33, 0));
}

TEST(tooltips_are_never_cut_inside_an_emoji) {
  const std::u16string ninja = u"\xD83E\xDD77";  // U+1F977
  // 128 units with its terminator: 127 of text.
  const std::u16string text = std::u16string(126, u'a') + ninja + u"tail";
  const std::u16string fit = TrayFit(text, 128);
  CHECK_EQ(fit.size(), 126u);
  CHECK_EQ(fit, std::u16string(126, u'a'));
  const std::u16string whole = std::u16string(125, u'a') + ninja + u"tail";
  CHECK_EQ(TrayFit(whole, 128), std::u16string(125, u'a') + ninja);
  CHECK_EQ(TrayFit(std::u16string(u"short"), 128), u"short");
  CHECK_EQ(TrayFit(std::u16string(u"x"), 1), u"");
  CHECK_EQ(TrayFit(std::u16string(u"x"), 0), u"");
  CHECK_EQ(TrayFit(ninja, 2), u"");
  CHECK_EQ(TrayFit(std::u16string(200, u'b'), 128).size(), 127u);
}

// The global shortcuts' keys (global_hotkey_keys.h): every key Dart may send
// has a virtual-key code, and the modifiers never repeat.
TEST(every_global_hotkey_key_has_a_virtual_key) {
  for (char c = 'A'; c <= 'Z'; ++c) {
    CHECK_EQ(NinjaHotkeyVirtualKey(std::string(1, c)), static_cast<uint32_t>(c));
  }
  for (char c = '0'; c <= '9'; ++c) {
    CHECK(NinjaHotkeyVirtualKey(std::string(1, c)) != 0);
  }
  CHECK_EQ(NinjaHotkeyVirtualKey("F1"), 0x70u);
  CHECK_EQ(NinjaHotkeyVirtualKey("F12"), 0x7Bu);
  CHECK_EQ(NinjaHotkeyVirtualKey("Space"), 0x20u);
  CHECK_EQ(NinjaHotkeyVirtualKey("F13"), 0u);
  CHECK_EQ(NinjaHotkeyVirtualKey("Esc"), 0u);
  CHECK_EQ(NinjaHotkeyVirtualKey("a"), 0u);
}

TEST(global_hotkey_modifiers_never_repeat) {
  CHECK_EQ(NinjaHotkeyModifiers(true, true, true, false),
           kHotkeyModNoRepeat | kHotkeyModControl | kHotkeyModAlt |
               kHotkeyModShift);
  CHECK_EQ(NinjaHotkeyModifiers(false, false, false, true),
           kHotkeyModNoRepeat | kHotkeyModWin);
}

TEST(a_windows_program_is_named_by_its_file) {
  CHECK_EQ(ProgramId("C:\\Program Files\\Office\\WINWORD.EXE"), "winword.exe");
  CHECK_EQ(ProgramId("chrome.exe"), "chrome.exe");
  CHECK_EQ(ProgramId(""), "");
  CHECK_EQ(ProgramId("C:\\x\\"), "");
  CHECK_EQ(ProgramId("C:\\Windows\\System32\\ApplicationFrameHost.exe"),
           kStoreAppFrame);
  CHECK_EQ(ProgramName("C:\\Tools\\My.Tool.exe"), "My.Tool");
  CHECK_EQ(ProgramName("C:\\Tools\\.hidden"), ".hidden");
}

TEST(a_browser_is_known_by_its_file_or_its_store_id_and_doubt_is_yes) {
  const WebPrograms web({"C:\\Program Files\\Acme\\Surf.EXE",
                         "Acme.Browser_8wekyb3d8bbwe!App"});
  CHECK(web.Has("surf.exe", ""));  // Wherever it runs from.
  CHECK(!web.Has("winword.exe", ""));
  CHECK(web.Has("other.exe", "ACME.browser_8wekyb3d8bbwe!App"));
  CHECK(!web.Has("notes.exe", "Acme.Notes_8wekyb3d8bbwe!App"));
  // Windows gave no answer: nothing's title is read.
  CHECK(WebPrograms().Has("winword.exe", ""));
  CHECK(WebPrograms(std::set<std::string>{"Mystery"}).Has("winword.exe", ""));
  // A name that says neither: no Store app's is.
  const WebPrograms unsure({"C:\\surf.exe", "AppXmystery"});
  CHECK(unsure.Has("notes.exe", "Acme.Notes_8wekyb3d8bbwe!App"));
  CHECK(!unsure.Has("winword.exe", ""));
}

TEST(idle_is_right_over_a_rollover_and_never_49_days) {
  CHECK_EQ(SinceTick(5000, 2000), 3000u);
  CHECK_EQ(SinceTick(1000, 0xFFFFFFFFu - 999), 2000u);
  CHECK_EQ(SinceTick(2000, 2010), 0u);  // Stamped ahead of now.
}

TEST(the_lock_screen_and_a_screen_saver_are_away) {
  CHECK(IsAwayProgram("lockapp.exe"));
  CHECK(IsAwayProgram("logonui.exe"));
  CHECK(IsAwayProgram("bubbles.scr"));
  CHECK(!IsAwayProgram(".scr"));
  CHECK(!IsAwayProgram("winword.exe"));
  CHECK(!IsAwayProgram(""));
}

TEST(the_desktop_has_no_title) {
  CHECK(IsShellTitle("explorer.exe", "Program Manager"));
  CHECK(!IsShellTitle("explorer.exe", "Documents"));
  CHECK(!IsShellTitle("winword.exe", "Program Manager"));
}
