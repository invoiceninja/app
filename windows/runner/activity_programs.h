#ifndef RUNNER_ACTIVITY_PROGRAMS_H_
#define RUNNER_ACTIVITY_PROGRAMS_H_

#include <cstddef>
#include <string>

// How automatic timesheets names a Windows program
// (docs/automatic-timesheets.md § The Windows recorder). Plain C++, no Windows
// headers, so a unit test runs it anywhere (native_tests/cpp).

// The process that draws the frame around a Store app; never the app.
inline constexpr char kStoreAppFrame[] = "applicationframehost.exe";

// A program's id: its file's name in small letters, `winword.exe`. Windows
// ignores case there, and the folder changes with an update.
inline std::string ProgramId(const std::string& path) {
  const size_t slash = path.find_last_of("\\/");
  std::string id = slash == std::string::npos ? path : path.substr(slash + 1);
  for (char& c : id) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return id;
}

// What a program that gives itself no name is called: its file's, without the
// ending.
inline std::string ProgramName(const std::string& path) {
  const size_t slash = path.find_last_of("\\/");
  const std::string file =
      slash == std::string::npos ? path : path.substr(slash + 1);
  const size_t dot = file.find_last_of('.');
  return dot == std::string::npos || dot == 0 ? file : file.substr(0, dot);
}

// What Windows puts in front while nobody is at the PC: the lock and sign-in
// screens, and a screen saver (`*.scr`).
inline bool IsAwayProgram(const std::string& id) {
  if (id == "lockapp.exe" || id == "logonui.exe") return true;
  return id.size() > 4 && id.compare(id.size() - 4, 4, ".scr") == 0;
}

// The desktop's own window has a name that is no document's.
inline bool IsShellTitle(const std::string& id, const std::string& title) {
  return id == "explorer.exe" && title == "Program Manager";
}

#endif  // RUNNER_ACTIVITY_PROGRAMS_H_
