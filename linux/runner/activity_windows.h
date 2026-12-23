#ifndef RUNNER_ACTIVITY_WINDOWS_H_
#define RUNNER_ACTIVITY_WINDOWS_H_

#include <set>
#include <string>
#include <vector>

#include "../../native/activity_core.h"

// How automatic timesheets tells X11 programs apart
// (docs/automatic-timesheets.md § The Linux recorder). Plain C++, so a unit
// test runs it anywhere (native_tests/cpp).

// The window classes a program's windows may carry, in small letters: the one
// its desktop file declares, and the file's own name, whole and its last part
// (`org.gnome.Epiphany.desktop` runs as `epiphany`).
inline std::set<std::string> ProgramKeys(const std::string& desktop_id,
                                         const std::string& window_class) {
  std::set<std::string> keys;
  if (!window_class.empty()) keys.insert(activity::AsciiLower(window_class));
  std::string id = activity::AsciiLower(desktop_id);
  const std::string ending = ".desktop";
  if (id.size() > ending.size() &&
      id.compare(id.size() - ending.size(), ending.size(), ending) == 0) {
    id.resize(id.size() - ending.size());
  }
  if (id.empty()) return keys;
  keys.insert(id);
  const size_t dot = id.find_last_of('.');
  if (dot != std::string::npos && dot + 1 < id.size()) {
    keys.insert(id.substr(dot + 1));
  }
  return keys;
}

// Whether a window itself says it shows web pages: Firefox and Chromium name
// its role, and a site installed from Chromium has a class of its own.
inline bool IsBrowserWindow(const std::string& id, const std::string& role) {
  return role == "browser" || role == "pop-up" || id.compare(0, 4, "crx_") == 0;
}

// Whether a program's titles may be web pages. Any doubt is a yes: one that no
// desktop file matches (|installed|) may be a browser run from its download,
// and only some of a browser's windows say so, so |roles| are those of the
// window in front and of every window it belongs to.
inline bool MayShowWebPages(const std::string& id, bool installed,
                            bool opens_web_links,
                            const std::vector<std::string>& roles) {
  if (!installed || opens_web_links) return true;
  for (const std::string& role : roles) {
    if (IsBrowserWindow(id, role)) return true;
  }
  return IsBrowserWindow(id, "");
}

#endif  // RUNNER_ACTIVITY_WINDOWS_H_
