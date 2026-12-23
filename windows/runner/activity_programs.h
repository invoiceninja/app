#ifndef RUNNER_ACTIVITY_PROGRAMS_H_
#define RUNNER_ACTIVITY_PROGRAMS_H_

#include <cstddef>
#include <cstdint>
#include <set>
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

// The programs Windows offers for opening web links, as it names them: a
// desktop program by its file, a Store app by its application ID
// (`Family_id!App`). A browser's title is the page, so any doubt is a yes: it
// costs a title, never the time.
class WebPrograms {
 public:
  WebPrograms() = default;
  explicit WebPrograms(const std::set<std::string>& names) {
    for (const std::string& name : names) {
      if (name.find('!') != std::string::npos) {
        store_.insert(Lower(name));
      } else if (name.find_last_of("\\/") != std::string::npos) {
        // By file name: the same program has other paths (a link to its
        // folder, a short name).
        files_.insert(ProgramId(name));
      } else {
        unread_ = true;
      }
    }
  }

  // |app_id|: the program's application ID, empty for a desktop program.
  bool Has(const std::string& program_id, const std::string& app_id) const {
    // Every Windows has a browser, so none means Windows didn't answer.
    if (files_.empty() && store_.empty()) return true;
    if (files_.count(program_id) != 0) return true;
    return !app_id.empty() && (unread_ || store_.count(Lower(app_id)) != 0);
  }

 private:
  static std::string Lower(std::string text) {
    for (char& c : text) {
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return text;
  }

  std::set<std::string> files_;
  std::set<std::string> store_;
  // A name that is neither: which Store app it is can't be told.
  bool unread_ = false;
};

// Milliseconds since the last input from two 32-bit tick counts, right over
// their rollover. A program can stamp its input a little ahead of now: none.
inline uint32_t SinceTick(uint32_t now, uint32_t then) {
  const uint32_t since = now - then;
  return since > 0x7FFFFFFFu ? 0 : since;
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
