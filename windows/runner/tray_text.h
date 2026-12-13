#ifndef RUNNER_TRAY_TEXT_H_
#define RUNNER_TRAY_TEXT_H_

#include <cstddef>
#include <string>

// The tray timer's words and pictures as Dart sends them, made safe for the
// Win32 calls that take them (tray_timer.cpp, docs/menu-bar-timer.md). Plain
// C++, no Windows headers, so a unit test runs them anywhere
// (native_tests/cpp, docs/native-tests.md).

// A menu row's text, UTF-8: a tab in the title becomes a space and `&` is
// doubled (a menu takes one `&` for its underlined letter, and lines up what
// follows a tab at its far edge); the time goes after a tab, as a shortcut
// does.
inline std::string TrayMenuLabel(const std::string& title,
                                 const std::string& time) {
  std::string text;
  text.reserve(title.size() + time.size() + 1);
  for (const char c : title) {
    text += c == '\t' ? ' ' : c;
    if (c == '&') text += c;
  }
  if (!time.empty()) text += '\t' + time;
  return text;
}

// Whether |bytes| of straight RGBA make a |size| square icon a taskbar can
// take: 1 to 256 pixels a side, four bytes each, nothing over or short.
inline bool TrayIconFits(long long size, size_t bytes) {
  return size > 0 && size <= 256 &&
         bytes == static_cast<size_t>(size) * static_cast<size_t>(size) * 4;
}

// |text| cut to fit a fixed buffer of |capacity| UTF-16 units with its
// terminator (NOTIFYICONDATA's tooltip and balloon), never between the two
// halves of a surrogate pair: lstrcpyn cuts at the unit, and half an emoji
// draws as a box.
template <typename Char>
std::basic_string<Char> TrayFit(const std::basic_string<Char>& text,
                                size_t capacity) {
  if (capacity == 0) return std::basic_string<Char>();
  if (text.size() < capacity) return text;
  size_t end = capacity - 1;
  // A high surrogate (D800-DBFF) last would lose its low half.
  if (end > 0) {
    const unsigned long last = static_cast<unsigned long>(text[end - 1]);
    if (last >= 0xD800 && last <= 0xDBFF) --end;
  }
  return text.substr(0, end);
}

#endif  // RUNNER_TRAY_TEXT_H_
