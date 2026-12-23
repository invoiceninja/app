// native/activity_core.h: automatic timesheets' span builder, which the
// Windows and Linux runners share. Case by case the tests of the Mac's
// (native_tests/apple/Tests/ActivityTests): a rule changed there changes here.
#include "activity_core.h"

#include <string>
#include <vector>

#include "check.h"

namespace {

using activity::AwayReason;
using activity::Gap;
using activity::Span;
using activity::SpanBuilder;
using activity::Spans;

constexpr int64_t kT0 = 1800000000000;
int64_t At(double seconds) {
  return kT0 + static_cast<int64_t>(seconds * 1000);
}
constexpr int64_t S(int64_t seconds) { return seconds * 1000; }

void Add(Spans* to, const Spans& more) {
  to->insert(to->end(), more.begin(), more.end());
}

std::vector<Gap> One(int64_t start, int64_t end, bool away) {
  return {{start, end, away}};
}

}  // namespace

TEST(activity_an_entry_covers_itself_and_the_ids_under_it) {
  const std::vector<std::string> list = {"chrome.exe", "org.mozilla.firefox",
                                         ""};
  CHECK(activity::Covered("chrome.exe", list));
  CHECK(activity::Covered("CHROME.EXE", list));
  CHECK(activity::Covered("org.mozilla.Firefox.beta", list));
  CHECK(!activity::Covered("chrome.exec", list));
  CHECK(!activity::Covered("org.mozilla.firefoxish", list));
  CHECK(!activity::Covered("winword.exe", list));
  CHECK(!activity::Covered("", list));
}

TEST(activity_an_excluded_app_is_only_the_marker) {
  const std::vector<std::string> excluded = {"1password.exe"};
  const std::vector<std::string> browsers = {"chrome.exe"};
  const auto hidden = activity::ShownApp("1Password.exe", "1Password", excluded,
                                         browsers, false);
  CHECK_EQ(hidden.id, activity::kExcludedAppId);
  CHECK_EQ(hidden.name, "");
  CHECK(!hidden.read_title);
  const auto word =
      activity::ShownApp("WINWORD.EXE", "Word", excluded, browsers, false);
  CHECK_EQ(word.id, "WINWORD.EXE");
  CHECK_EQ(word.name, "Word");
  CHECK(word.read_title);
  CHECK(!activity::ShownApp("chrome.exe", "Chrome", excluded, browsers, false)
             .read_title);
  // A browser the list has never heard of: the system opens links with it.
  const auto unknown =
      activity::ShownApp("new.exe", "New", excluded, browsers, true);
  CHECK_EQ(unknown.id, "new.exe");
  CHECK(!unknown.read_title);
}

TEST(activity_a_title_is_one_line_and_capped) {
  CHECK_EQ(activity::KeptTitle("  a\nb  "), "a b");
  CHECK_EQ(activity::KeptTitle("a\r\n\r\nb\n"), "a b");
  CHECK_EQ(activity::KeptTitle("a\xE2\x80\xA8" "b\xC2\xA0"), "a b");
  CHECK_EQ(activity::KeptTitle("   \n "), "");
  CHECK_EQ(activity::KeptTitle(std::string("a\0b", 3)), "ab");
  std::string accents;
  for (int i = 0; i < 500; ++i) accents += "\xC3\xA9";
  const std::string kept = activity::KeptTitle(accents);
  CHECK_EQ(kept.size(), activity::kMaxTitleLength * 2);
  CHECK_EQ(kept, activity::CleanUtf8(kept));
}

TEST(activity_a_title_reaches_dart_as_valid_utf8) {
  CHECK_EQ(activity::CleanUtf8("caf\xE9 \xF0\x9F\x98\x80"),
           "caf \xF0\x9F\x98\x80");
  CHECK_EQ(activity::CleanUtf8("cut \xF0\x9F\x98"), "cut ");
  CHECK_EQ(activity::CleanUtf8("\xC0\xAF\xED\xA0\x80\xF4\x90\x80\x80x"), "x");
  CHECK_EQ(activity::KeptTitle("\xFF doc \xE2\x82"), "doc");
}

TEST(activity_a_switch_counts_once_it_settles) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  CHECK(b.Front("b", "B", "", At(10)).empty());
  const Spans done = b.Tick(0, At(13));
  CHECK_EQ(done.size(), 1u);
  if (done.size() != 1) return;
  CHECK_EQ(done[0].app_id, "a");
  CHECK_EQ(done[0].end, At(10));  // Where the switch was, not where it was seen.
  const Spans rest = b.Finish(At(20));
  CHECK(rest.size() == 1 && rest[0].app_id == "b" && rest[0].start == At(10));
}

TEST(activity_a_title_change_is_a_switch) {
  SpanBuilder b;
  b.Front("a", "A", "one", At(0));
  b.Front("a", "A", "two", At(100));
  Spans spans = b.Tick(0, At(105));
  Add(&spans, b.Finish(At(200)));
  CHECK(spans.size() == 2 && spans[0].title == "one" &&
        spans[1].title == "two" && spans[1].start == At(100));
}

TEST(activity_passing_through_an_app_is_folded) {
  SpanBuilder b;
  b.Front("a", "A", "doc", At(0));
  b.Front("b", "B", "", At(10));
  b.Front("a", "A", "doc", At(11));
  const Spans spans = b.Finish(At(100));
  CHECK(spans.size() == 1 && spans[0].start == At(0) &&
        spans[0].end == At(100));
}

TEST(activity_idle_is_a_gap_from_the_last_input) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Tick(0, At(60));
  b.Tick(S(400), At(460));
  CHECK(b.is_idle());
  b.Tick(S(1), At(500));
  CHECK(!b.is_idle());
  const Spans spans = b.Finish(At(550));
  CHECK_EQ(spans.size(), 1u);
  if (spans.size() != 1) return;
  CHECK(spans[0].gaps == One(At(60), At(499), false));
}

TEST(activity_a_stop_while_idle_ends_with_the_gap) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Tick(S(400), At(500));
  const Spans spans = b.Finish(At(900));
  CHECK(spans.size() == 1 && spans[0].end == At(900) &&
        spans[0].gaps == One(At(100), At(900), false));
}

TEST(activity_nothing_is_handed_over_while_idle) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Tick(S(400), At(500));
  CHECK(b.Tick(S(1100), At(1200)).empty());
  CHECK(b.Tick(S(2900), At(3000)).empty());
}

TEST(activity_work_is_handed_over_at_each_checkpoint) {
  SpanBuilder b;
  b.Front("a", "A", "doc", At(0));
  const Spans first = b.Tick(0, At(600));
  CHECK(first.size() == 1 && first[0].end == At(600));
  CHECK(b.open() != nullptr && b.open()->start == At(600) &&
        b.open()->title == "doc");
}

TEST(activity_away_hands_over_the_span_and_is_a_gap) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  const Spans handed = b.Away(AwayReason::kLocked, At(100));
  CHECK(handed.size() == 1 && handed[0].end == At(100));
  CHECK(b.Tick(0, At(900)).empty());  // No checkpoint while away.
  b.Back(AwayReason::kLocked, At(1000));
  const Spans spans = b.Finish(At(1100));
  CHECK(spans.size() == 1 && spans[0].start == At(100) &&
        spans[0].gaps == One(At(100), At(1000), true));
}

TEST(activity_idle_that_runs_into_away_is_away_from_where_it_began) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Tick(S(400), At(500));
  const Spans handed = b.Away(AwayReason::kDisplay, At(700));
  CHECK(handed.size() == 1 && handed[0].end == At(100) &&
        handed[0].gaps.empty());
  b.Back(AwayReason::kDisplay, At(900));
  const Spans spans = b.Finish(At(1000));
  CHECK(spans.size() == 1 &&
        spans[0].gaps == One(At(100), At(900), true));
}

TEST(activity_away_lasts_until_every_reason_has_gone) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kLocked, At(10));
  b.Away(AwayReason::kSleep, At(20));
  b.Back(AwayReason::kSleep, At(500));
  CHECK(b.is_away());  // Woken, but the screen is still locked.
  b.Back(AwayReason::kLocked, At(600));
  CHECK(!b.is_away());
  const Spans spans = b.Finish(At(700));
  CHECK(spans.size() == 1 &&
        spans[0].gaps == One(At(10), At(600), true));
}

TEST(activity_working_on_after_a_missed_unlock_ends_the_away) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kLocked, At(100));
  CHECK(!b.SeenWhileAway(0, true, At(104)));      // The lock itself.
  CHECK(!b.SeenWhileAway(S(5), true, At(900)));   // One look.
  CHECK(b.is_away());
  CHECK(b.SeenWhileAway(S(5), true, At(915)));
  CHECK(!b.is_away());
  const Spans spans = b.Finish(At(1000));
  CHECK(spans.size() == 1 &&
        spans[0].gaps == One(At(100), At(895), true));
}

TEST(activity_input_at_the_lock_screen_or_in_another_session_is_not_back) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kLocked, At(100));
  for (int t = 200; t < 260; t += 15) {
    CHECK(!b.SeenWhileAway(S(1), false, At(t)));
  }
  // One touch of the mouse, seen twice, is one input.
  b.SeenWhileAway(S(1), true, At(300));
  CHECK(!b.SeenWhileAway(S(16), true, At(315)));
  b.Away(AwayReason::kSession, At(400));
  for (int t = 500; t < 560; t += 15) {
    CHECK(!b.SeenWhileAway(S(1), true, At(t)));
  }
  CHECK(b.is_away());
}

TEST(activity_a_lock_just_after_a_switch_is_away_not_work) {
  SpanBuilder b;
  Spans spans = b.Front("a", "A", "", At(0));
  Add(&spans, b.Tick(S(1), At(100)));
  Add(&spans, b.Front("b", "B", "", At(200)));
  Add(&spans, b.Away(AwayReason::kLocked, At(200.5)));
  b.Back(AwayReason::kLocked, At(7400));
  Add(&spans, b.Front("a", "A", "", At(7400)));
  Add(&spans, b.Tick(S(1), At(7415)));
  Add(&spans, b.Finish(At(7500)));
  int64_t worked = 0;
  bool away = false;
  for (const Span& span : spans) {
    CHECK_EQ(span.app_id, "a");
    worked += span.end - span.start;
    for (const Gap& gap : span.gaps) {
      worked -= gap.end - gap.start;
      away = away || gap == One(At(200.5), At(7400), true)[0];
    }
  }
  CHECK_EQ(worked, 300500);  // Only before the lock and after it.
  CHECK(away);
}

TEST(activity_nothing_comes_forward_while_away) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kSleep, At(10));
  b.Front("b", "B", "", At(20));
  b.Tick(0, At(40));
  b.Back(AwayReason::kSleep, At(100));
  const Spans spans = b.Finish(At(110));
  CHECK(spans.size() == 1 && spans[0].app_id == "a");
}

TEST(activity_a_switch_seen_before_a_checkpoint_never_starts_before_it) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Front("b", "B", "", At(599));
  Spans spans = b.Tick(0, At(600));
  Add(&spans, b.Tick(0, At(615)));
  Add(&spans, b.Finish(At(700)));
  bool found = false;
  for (const Span& span : spans) {
    CHECK(span.end >= span.start);
    if (span.app_id == "b") {
      found = true;
      CHECK_EQ(span.start, At(600));
    }
  }
  CHECK(found);
}

TEST(activity_the_lock_screen_in_front_is_never_a_span) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Front("b", "B", "", At(99));
  CHECK(b.LockScreenInFront(At(100)).empty());
  b.Tick(0, At(110));
  const Spans spans = b.Finish(At(120));
  CHECK(spans.size() == 1 && spans[0].app_id == "a");
}

TEST(activity_a_sleep_nobody_told_of_is_away) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  b.Tick(0, At(60));
  Spans spans = b.Stalled(At(60), At(28800));
  CHECK(spans.size() == 1 && spans[0].end == At(60));
  CHECK(!b.is_away());
  Add(&spans, b.Tick(0, At(28800)));
  Add(&spans, b.Finish(At(28860)));
  CHECK(spans.size() == 2 || spans.size() == 3);
  int64_t worked = 0;
  for (const Span& span : spans) {
    worked += span.end - span.start;
    for (const Gap& gap : span.gaps) worked -= gap.end - gap.start;
  }
  CHECK_EQ(worked, 120000);
  // Told of after all: the away it knows of goes on as it was.
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kSleep, At(10));
  CHECK(b.Stalled(At(5), At(500)).empty());
  CHECK(b.is_away());
}

TEST(activity_a_sleep_told_of_late_is_away_whatever_is_told_first) {
  // The first news after an eight hour sleep: the sleep itself, a lock, or two
  // switches of program before any tick.
  for (int first = 0; first < 3; ++first) {
    SpanBuilder b;
    CHECK(b.CatchUp(At(0)).empty());
    Spans spans = b.Front("word", "Word", "", At(0));
    CHECK(b.CatchUp(At(15)).empty());
    Add(&spans, b.Tick(0, At(15)));
    Add(&spans, b.CatchUp(At(28800)));
    if (first < 2) {
      const AwayReason reason =
          first == 0 ? AwayReason::kSleep : AwayReason::kLocked;
      Add(&spans, b.Away(reason, At(28800)));
      CHECK(b.CatchUp(At(28801)).empty());
      b.Back(reason, At(28801));
    } else {
      Add(&spans, b.Front("mail", "Mail", "", At(28800)));
      CHECK(b.CatchUp(At(28803)).empty());
      Add(&spans, b.Front("word", "Word", "", At(28803)));
    }
    Add(&spans, b.Finish(At(28810)));
    int64_t worked = 0;
    for (const Span& span : spans) {
      worked += span.end - span.start;
      for (const Gap& gap : span.gaps) worked -= gap.end - gap.start;
    }
    CHECK(worked >= 15000 && worked <= 25000);
  }
}

TEST(activity_input_in_another_session_counts_where_it_is_this_ones) {
  SpanBuilder b;
  b.input_is_own_session = true;
  b.Front("a", "A", "", At(0));
  b.Away(AwayReason::kSession, At(100));
  CHECK(!b.SeenWhileAway(S(1), true, At(200)));
  CHECK(b.SeenWhileAway(S(1), true, At(215)));
  CHECK(!b.is_away());
}

TEST(activity_a_name_learned_a_moment_late_is_the_spans) {
  SpanBuilder b;
  b.Front("winword.exe", "WINWORD", "", At(0));
  b.Front("winword.exe", "Microsoft Word", "", At(1));
  const Spans spans = b.Finish(At(60));
  CHECK(spans.size() == 1 && spans[0].app_name == "Microsoft Word" &&
        spans[0].start == At(0));
}

TEST(activity_a_clock_set_back_never_makes_a_span_run_backwards) {
  SpanBuilder b;
  b.Front("a", "A", "", At(0));
  Spans spans = b.Front("b", "B", "", At(-3600));
  Add(&spans, b.Tick(0, At(-3500)));
  Add(&spans, b.Away(AwayReason::kSleep, At(-3400)));
  b.Back(AwayReason::kSleep, At(-3300));
  Add(&spans, b.Finish(At(-3200)));
  for (const Span& span : spans) {
    CHECK(span.end >= span.start);
    for (const Gap& gap : span.gaps) {
      CHECK(gap.end > gap.start && gap.start >= span.start &&
            gap.end <= span.end);
    }
  }
}

TEST(activity_a_quits_span_goes_only_to_its_own_user) {
  Span span;
  span.app_id = "a";
  span.app_name = "A";
  span.title = "Secret";
  span.start = At(0);
  span.end = At(60);
  span.gaps = {{At(10), At(20), true}, {At(30), At(40), false}};
  const std::string bytes = activity::pending::Encode({span, span}, "user-a");
  const Spans back = activity::pending::Decode(bytes, "user-a");
  CHECK_EQ(back.size(), 2u);
  if (back.size() != 2) return;
  CHECK_EQ(back[1].title, "Secret");
  CHECK_EQ(back[1].start, At(0));
  CHECK_EQ(back[1].end, At(60));
  CHECK(back[1].gaps == span.gaps);
  CHECK(activity::pending::Decode(bytes, "user-b").empty());
  CHECK(activity::pending::Decode(bytes, "").empty());
  CHECK(activity::pending::Encode({span}, "").empty());
  CHECK(activity::pending::Encode({}, "user-a").empty());
}

TEST(activity_a_quits_file_that_is_not_whole_gives_nothing) {
  Span span;
  span.app_id = "a";
  span.gaps = {{1, 2, true}};
  const std::string bytes = activity::pending::Encode({span}, "u");
  for (size_t n = 0; n < bytes.size(); ++n) {
    CHECK(activity::pending::Decode(bytes.substr(0, n), "u").empty());
  }
  CHECK(activity::pending::Decode(bytes + "x", "u").empty());
  // Any one byte turned over never reads past the end (the sanitizers say so).
  for (size_t n = 0; n < bytes.size(); ++n) {
    std::string bad = bytes;
    bad[n] = static_cast<char>(~bad[n]);
    activity::pending::Decode(bad, "u");
  }
}

TEST(activity_only_a_sleep_is_not_a_lock_or_another_session) {
  activity::SpanBuilder builder;
  CHECK(!builder.is_only_asleep());
  builder.Away(activity::AwayReason::kSleep, 1000);
  CHECK(builder.is_only_asleep());
  builder.Away(activity::AwayReason::kLocked, 2000);
  CHECK(!builder.is_only_asleep());
  builder.Back(activity::AwayReason::kSleep, 3000);
  CHECK(!builder.is_only_asleep());
}
