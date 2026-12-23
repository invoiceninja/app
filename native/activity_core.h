#ifndef NATIVE_ACTIVITY_CORE_H_
#define NATIVE_ACTIVITY_CORE_H_

// Automatic timesheets' recorder, the part with nothing of Win32, GTK or
// Flutter in it (docs/automatic-timesheets.md § The Windows and Linux
// recorders share one core): how a window title is kept, which apps are never
// looked at, and how the app in front, its title, idle and away become spans.
// The same rules as macos/Runner/NinjaActivityCore.swift; native_tests/cpp
// repeats its tests case by case, so the platforms can't drift apart.
//
// Text is UTF-8, times are milliseconds since 1970.

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <string>
#include <utility>
#include <vector>

// Not inlined, so ScrubStack in the caller covers what it held.
#if defined(_MSC_VER)
#define ACTIVITY_NOINLINE __declspec(noinline)
#else
#define ACTIVITY_NOINLINE __attribute__((noinline))
#endif

namespace activity {

// Writes over the stack below the caller. A crash or freeze report holds every
// thread's stack, and a later call can keep an old title in a slot it never
// wrote (docs/automatic-timesheets.md § Nothing recorded reaches a log). What
// the caller itself holds stays, so whatever handles a title is
// ACTIVITY_NOINLINE and called before this.
ACTIVITY_NOINLINE inline void ScrubStack() {
  volatile char old[32 * 1024];
  for (size_t i = 0; i < sizeof(old); ++i) old[i] = 0;
}

// What stands in for an app the user excluded: its stretch ends the span
// before it, with neither its id, its name nor its title. Dart never stores
// it (`kExcludedAppMarker`).
inline constexpr char kExcludedAppId[] = "excluded";

// The longest title kept, in characters; a longer one is cut between two.
inline constexpr size_t kMaxTitleLength = 300;

inline std::string AsciiLower(std::string text) {
  for (char& c : text) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return text;
}

// The length of the valid UTF-8 character at |i|, or 0: a stray byte, a cut
// character, an overlong form, a surrogate, or past U+10FFFF.
inline size_t Utf8LengthAt(const std::string& s, size_t i) {
  const auto at = [&s](size_t k) { return static_cast<unsigned char>(s[k]); };
  const unsigned char c = at(i);
  if (c < 0x80) return 1;
  size_t n = 0;
  unsigned char low = 0x80;
  unsigned char high = 0xBF;
  if (c >= 0xC2 && c <= 0xDF) {
    n = 2;
  } else if (c >= 0xE0 && c <= 0xEF) {
    n = 3;
    if (c == 0xE0) low = 0xA0;
    if (c == 0xED) high = 0x9F;
  } else if (c >= 0xF0 && c <= 0xF4) {
    n = 4;
    if (c == 0xF0) low = 0x90;
    if (c == 0xF4) high = 0x8F;
  } else {
    return 0;
  }
  if (s.size() - i < n) return 0;
  if (at(i + 1) < low || at(i + 1) > high) return 0;
  for (size_t k = 2; k < n; ++k) {
    if (at(i + k) < 0x80 || at(i + k) > 0xBF) return 0;
  }
  return n;
}

// |s| without its invalid bytes: another program chose them, and one bad byte
// makes Dart refuse the whole message.
inline std::string CleanUtf8(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    const size_t n = Utf8LengthAt(s, i);
    if (n == 0) {
      ++i;
      continue;
    }
    out.append(s, i, n);
    i += n;
  }
  return out;
}

// Whether one of |entries| is |id| or an id it is under: `<entry>.<more>`.
inline bool Covered(const std::string& id,
                    const std::vector<std::string>& entries) {
  const std::string app = AsciiLower(id);
  for (const std::string& entry : entries) {
    const std::string e = AsciiLower(entry);
    if (e.empty()) continue;
    if (app == e) return true;
    if (app.size() > e.size() && app.compare(0, e.size(), e) == 0 &&
        app[e.size()] == '.') {
      return true;
    }
  }
  return false;
}

// What the recorder may note of the app in front.
struct Shown {
  std::string id;
  std::string name;
  bool read_title = false;
};

// The app itself, or for an excluded one only the marker: never its name, and
// never a title. No title either for a browser (one of |browsers|, or an app
// that |opens_web_links|): its title is the page.
inline Shown ShownApp(const std::string& id, const std::string& name,
                      const std::vector<std::string>& excluded,
                      const std::vector<std::string>& browsers,
                      bool opens_web_links) {
  if (Covered(id, excluded)) return {kExcludedAppId, "", false};
  return {id, name, !opens_web_links && !Covered(id, browsers)};
}

// What is kept of a window's title: one line, trimmed, cut to
// |kMaxTitleLength| characters. Blank means none.
inline std::string KeptTitle(const std::string& raw) {
  const std::string s = CleanUtf8(raw);
  std::string line;
  bool gap = false;  // A line break is waiting to become one space.
  for (size_t i = 0; i < s.size();) {
    const size_t n = Utf8LengthAt(s, i);
    const std::string c = s.substr(i, n);
    i += n;
    const bool line_break = (n == 1 && c[0] >= '\n' && c[0] <= '\r') ||
                            c == "\xC2\x85" || c == "\xE2\x80\xA8" ||
                            c == "\xE2\x80\xA9";
    if (line_break) {
      gap = !line.empty();
      continue;
    }
    if (n == 1 && static_cast<unsigned char>(c[0]) < 0x20 && c[0] != '\t') {
      continue;  // A control character, a NUL included.
    }
    const bool space = c == " " || c == "\t" || c == "\xC2\xA0";
    if (line.empty() && space) continue;
    if (gap) {
      line += ' ';
      gap = false;
    }
    line += c;
  }
  const auto trim_end = [&line]() {
    for (;;) {
      const size_t n = line.size();
      if (n >= 1 && (line[n - 1] == ' ' || line[n - 1] == '\t')) {
        line.resize(n - 1);
      } else if (n >= 2 && line.compare(n - 2, 2, "\xC2\xA0") == 0) {
        line.resize(n - 2);
      } else {
        return;
      }
    }
  };
  trim_end();
  size_t end = 0;
  for (size_t chars = 0; end < line.size() && chars < kMaxTitleLength;
       ++chars) {
    end += Utf8LengthAt(line, end);
  }
  line.resize(end);
  return line;
}

// Part of a span when the user was not working: idle (no input with an app in
// front) or away (asleep, locked, another user's session).
struct Gap {
  int64_t start = 0;
  int64_t end = 0;
  bool away = false;
  bool operator==(const Gap& o) const {
    return start == o.start && end == o.end && away == o.away;
  }
};

// One stretch with one app (and title) in front, as Dart stores it
// (`ActivityRecord`). A blank title is none.
struct Span {
  std::string app_id;
  std::string app_name;
  std::string title;
  int64_t start = 0;
  int64_t end = 0;
  std::vector<Gap> gaps;
};

using Spans = std::vector<Span>;

enum class AwayReason : unsigned {
  kSleep = 1,
  kDisplay = 2,
  kLocked = 4,
  kSession = 8,
};

// Builds spans from what the recorder sees. Every call returns the spans it
// finished, for Dart to store.
//
// - A switch counts once the new app (or title) has stayed |settle|: Alt+Tab
//   passing through an app, or a title that flickers, is folded into the span
//   it interrupted.
// - Idle opens a gap back at the last input once there has been none for
//   |idle_after|, and closes it at the next input.
// - Away closes nothing: it is a gap, so the day's Away group can show it.
//   The span so far is handed over as it begins, so a PC that never wakes
//   loses nothing.
// - A span is handed over every |checkpoint| while the user works, so a crash
//   loses at most that much; never while idle or away.
class SpanBuilder {
 public:
  int64_t settle = 2 * 1000;
  int64_t idle_after = 300 * 1000;
  int64_t checkpoint = 600 * 1000;
  // Not heard from for this long, the recorder did not run (CatchUp).
  int64_t stalled = 120 * 1000;
  // Whether input counted in another user's session could be this user's: true
  // where the system counts it for each session (Windows).
  bool input_is_own_session = false;

  bool is_idle() const { return idle_; }
  bool is_away() const { return reasons_ != 0; }
  // Asleep, with no lock or other session on top.
  bool is_only_asleep() const {
    return reasons_ == static_cast<unsigned>(AwayReason::kSleep);
  }
  const Span* open() const { return has_open_ ? &open_ : nullptr; }

  // The app in front now, as ShownApp noted it, with its window title when
  // titles are read.
  Spans Front(const std::string& id, const std::string& name,
              const std::string& raw_title, int64_t at) {
    Spans done;
    SettlePending(at, &done);
    // Nothing comes forward while the user is away.
    if (is_away()) {
      has_pending_ = false;
      return done;
    }
    Span next;
    next.app_id = CleanUtf8(id);
    next.app_name = CleanUtf8(name);
    next.title = KeptTitle(raw_title);
    next.start = next.end = at;
    if (!has_open_) {
      open_ = std::move(next);
      has_open_ = true;
      return done;
    }
    has_pending_ = open_.app_id != next.app_id || open_.title != next.title;
    if (has_pending_) {
      pending_ = std::move(next);
    } else {
      // Its own name may be learned a moment after it came forward.
      open_.app_name = std::move(next.app_name);
    }
    return done;
  }

  // |since_input|: how long since the last keyboard or mouse input, read now.
  Spans Tick(int64_t since_input, int64_t at) {
    Spans done;
    SettlePending(at, &done);
    if (!has_open_ || is_away()) return done;
    const int64_t last_input = at - std::max<int64_t>(0, since_input);
    if (idle_) {
      if (since_input < idle_after) {
        CloseGap(idle_since_, std::max(last_input, idle_since_), false);
        idle_ = false;
      }
    } else if (since_input >= idle_after) {
      idle_ = true;
      idle_since_ = std::max(last_input, open_.start);
    }
    if (!idle_ && at - open_.start >= checkpoint) Close(at, true, &done);
    return done;
  }

  Spans Away(AwayReason reason, int64_t at) {
    Spans done;
    SettlePending(at, &done);
    // A switch still settling when the user went away was the lock screen
    // coming forward, or not worth a span: the open one ends at the away.
    has_pending_ = false;
    const bool was_away = is_away();
    reasons_ |= static_cast<unsigned>(reason);
    last_away_ = at;
    input_seen_ = false;
    if (was_away || !has_open_) return done;
    // Idle that runs into away is away from where the idle began.
    const int64_t from = idle_ ? idle_since_ : at;
    idle_ = false;
    Close(from, true, &done);
    away_open_ = true;
    away_since_ = from;
    return done;
  }

  void Back(AwayReason reason, int64_t at) {
    const unsigned bit = static_cast<unsigned>(reason);
    if ((reasons_ & bit) == 0) return;
    reasons_ &= ~bit;
    if (reasons_ != 0) return;
    if (away_open_ && has_open_) {
      CloseGap(away_since_, std::max(at, away_since_), true);
    }
    away_open_ = false;
  }

  // The lock screen or the screen saver is in front: never what the user
  // worked in, so a switch still settling goes, and the span before it keeps
  // the time until the system says they are away.
  Spans LockScreenInFront(int64_t at) {
    Spans done;
    SettlePending(at, &done);
    has_pending_ = false;
    return done;
  }

  // Called with the time before anything else is: when nothing was heard for
  // |stalled|, the time since is away. The news that comes first after a sleep
  // may be the sleep itself, told of late, or a switch of program.
  Spans CatchUp(int64_t at) {
    const int64_t before = std::exchange(heard_, at);
    if (before == 0 || at - before <= stalled) return {};
    return Stalled(before, at);
  }

  // The recorder itself did not run from |from| to |to|: the machine slept and
  // never said so. That was not work, whatever was in front.
  Spans Stalled(int64_t from, int64_t to) {
    if (is_away() || to <= from) return {};
    Spans done = Away(AwayReason::kSleep, from);
    Back(AwayReason::kSleep, to);
    return done;
  }

  // The user is plainly back though the system never said so: input at two
  // looks in a row, five seconds or more after the away began, with an app in
  // front (|app_in_front|: not the lock screen, not nothing). Without this a
  // missed unlock would stop recording until the next one. Never in another
  // user's session, unless |input_is_own_session|: that input is not theirs.
  bool SeenWhileAway(int64_t since_input, bool app_in_front, int64_t at) {
    if (!is_away() ||
        (!input_is_own_session &&
         (reasons_ & static_cast<unsigned>(AwayReason::kSession)) != 0)) {
      return false;
    }
    const int64_t input = at - std::max<int64_t>(0, since_input);
    if (!app_in_front || input - last_away_ < 5000 ||
        (input_seen_ && input <= input_while_away_)) {
      input_seen_ = false;
      return false;
    }
    if (!input_seen_) {
      input_seen_ = true;
      input_while_away_ = input;
      return false;
    }
    input_seen_ = false;
    for (const AwayReason reason :
         {AwayReason::kSleep, AwayReason::kDisplay, AwayReason::kLocked,
          AwayReason::kSession}) {
      Back(reason, input_while_away_);
    }
    return true;
  }

  // Recording stops: the open span is handed over up to |at|.
  Spans Finish(int64_t at) {
    Spans done;
    SettlePending(at, &done);
    has_pending_ = false;
    Close(at, false, &done);
    reasons_ = 0;
    return done;
  }

 private:
  void SettlePending(int64_t at, Spans* done) {
    if (!has_pending_ || at - pending_.start < settle) return;
    has_pending_ = false;
    Span next = std::move(pending_);
    // Never before the open span began: a checkpoint may have cut it after the
    // switch was seen.
    if (has_open_) next.start = std::max(next.start, open_.start);
    next.end = next.start;
    Close(next.start, false, done);
    open_ = std::move(next);
    has_open_ = true;
  }

  void CloseGap(int64_t from, int64_t to, bool away) {
    if (!has_open_) return;
    const int64_t start = std::max(from, open_.start);
    if (to > start) open_.gaps.push_back({start, to, away});
  }

  // Ends the open span at |at|, closing any open gap there, and hands it over
  // unless it is empty. |continuing| opens the same app again from |at|.
  void Close(int64_t at, bool continuing, Spans* done) {
    if (!has_open_) return;
    const int64_t end = std::max(at, open_.start);
    if (idle_) CloseGap(idle_since_, end, false);
    if (away_open_) CloseGap(away_since_, end, true);
    open_.end = end;
    Span closed = open_;
    if (continuing) {
      open_.start = open_.end = end;
      open_.gaps.clear();
      idle_since_ = away_since_ = end;
    } else {
      has_open_ = idle_ = away_open_ = false;
    }
    if (closed.end - closed.start >= 1000) done->push_back(std::move(closed));
  }

  Span open_;
  bool has_open_ = false;
  // A switch not settled yet; its |start| is when it was seen.
  Span pending_;
  bool has_pending_ = false;
  bool idle_ = false;
  int64_t idle_since_ = 0;
  bool away_open_ = false;
  int64_t away_since_ = 0;
  unsigned reasons_ = 0;
  // When the recorder last ran; 0 before it has.
  int64_t heard_ = 0;
  // When the last of |reasons_| began, and the first input seen after it.
  int64_t last_away_ = 0;
  bool input_seen_ = false;
  int64_t input_while_away_ = 0;
};

// The spans a quit was in the middle of, kept for the next launch with the
// user they were recorded for. The runner encrypts these bytes before they
// reach a disk; nothing here does.
namespace pending {

inline constexpr char kMagic[] = "INACT1";
inline constexpr size_t kMagicSize = sizeof(kMagic) - 1;
// A quit keeps two spans at most, so more is not our file.
inline constexpr uint64_t kMaxItems = 10000;

inline void PutInt(std::string* out, int64_t value) {
  uint64_t v = static_cast<uint64_t>(value);
  for (int i = 0; i < 8; ++i) {
    out->push_back(static_cast<char>(v & 0xFF));
    v >>= 8;
  }
}

inline void PutText(std::string* out, const std::string& text) {
  PutInt(out, static_cast<int64_t>(text.size()));
  *out += text;
}

// Reads what Put wrote. Every read checks what is left, and one that fails
// makes every later one fail.
class Reader {
 public:
  explicit Reader(const std::string& bytes) : bytes_(bytes) {}

  bool ok() const { return ok_; }
  bool at_end() const { return ok_ && at_ == bytes_.size(); }

  int64_t Int() {
    if (!Has(8)) return 0;
    uint64_t v = 0;
    for (size_t i = 8; i-- > 0;) {
      v = (v << 8) | static_cast<unsigned char>(bytes_[at_ + i]);
    }
    at_ += 8;
    return static_cast<int64_t>(v);
  }

  uint64_t Count() {
    const uint64_t n = static_cast<uint64_t>(Int());
    if (n > kMaxItems) ok_ = false;
    return ok_ ? n : 0;
  }

  std::string Text() {
    const uint64_t n = static_cast<uint64_t>(Int());
    if (!Has(n)) return std::string();
    const size_t size = static_cast<size_t>(n);
    std::string text = bytes_.substr(at_, size);
    at_ += size;
    return text;
  }

  void Magic() {
    if (!Has(kMagicSize)) return;
    if (bytes_.compare(at_, kMagicSize, kMagic) != 0) ok_ = false;
    at_ += kMagicSize;
  }

 private:
  bool Has(uint64_t n) {
    if (n > bytes_.size() - at_) ok_ = false;
    return ok_;
  }

  const std::string& bytes_;
  size_t at_ = 0;
  bool ok_ = true;
};

// The bytes to keep, or none when there is nothing to keep or nobody it is
// for.
inline std::string Encode(const Spans& spans, const std::string& owner) {
  std::string out;
  if (spans.empty() || owner.empty()) return out;
  out.append(kMagic, kMagicSize);
  PutText(&out, owner);
  PutInt(&out, static_cast<int64_t>(spans.size()));
  for (const Span& span : spans) {
    PutText(&out, span.app_id);
    PutText(&out, span.app_name);
    PutText(&out, span.title);
    PutInt(&out, span.start);
    PutInt(&out, span.end);
    PutInt(&out, static_cast<int64_t>(span.gaps.size()));
    for (const Gap& gap : span.gaps) {
      PutInt(&out, gap.start);
      PutInt(&out, gap.end);
      PutInt(&out, gap.away ? 1 : 0);
    }
  }
  return out;
}

// The spans |owner| recorded, or none: another user's, or bytes that are not
// whole.
inline Spans Decode(const std::string& bytes, const std::string& owner) {
  if (bytes.empty() || owner.empty()) return {};
  Reader reader(bytes);
  reader.Magic();
  if (reader.Text() != owner || !reader.ok()) return {};
  Spans spans;
  const uint64_t count = reader.Count();
  for (uint64_t i = 0; i < count && reader.ok(); ++i) {
    Span span;
    span.app_id = reader.Text();
    span.app_name = reader.Text();
    span.title = reader.Text();
    span.start = reader.Int();
    span.end = reader.Int();
    const uint64_t gaps = reader.Count();
    for (uint64_t g = 0; g < gaps && reader.ok(); ++g) {
      Gap gap;
      gap.start = reader.Int();
      gap.end = reader.Int();
      gap.away = reader.Int() != 0;
      span.gaps.push_back(gap);
    }
    spans.push_back(std::move(span));
  }
  if (!reader.at_end()) return {};
  return spans;
}

}  // namespace pending
}  // namespace activity

#endif  // NATIVE_ACTIVITY_CORE_H_
