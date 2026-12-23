// linux/runner's pure logic: the content size guard and the request a second
// copy sends the running one.
#include <cmath>
#include <cstring>
#include <limits>
#include <string>

#include "activity_windows.h"
#include "check.h"
#include "running_copy_request.h"
#include "window_size.h"

TEST(content_sizes) {
  CHECK(ninja_content_size_ok(1, 1));
  CHECK(ninja_content_size_ok(1280, 800));
  CHECK(ninja_content_size_ok(100000, 100000));
  CHECK(!ninja_content_size_ok(0.5, 800));
  CHECK(!ninja_content_size_ok(800, 0));
  CHECK(!ninja_content_size_ok(-1, 800));
  CHECK(!ninja_content_size_ok(100001, 800));
  const double nan = std::numeric_limits<double>::quiet_NaN();
  const double inf = std::numeric_limits<double>::infinity();
  // A NaN passed `width < 1.0` and was cast to gint.
  CHECK(!ninja_content_size_ok(nan, 800));
  CHECK(!ninja_content_size_ok(800, nan));
  CHECK(!ninja_content_size_ok(inf, 800));
  CHECK(!ninja_content_size_ok(800, -inf));
  CHECK(!ninja_content_size_ok(1e300, 1e300));
}

TEST(a_request_round_trips) {
  const std::string request = ninja_show_request(":0 wayland-0", "token-123");
  CHECK_EQ(request.size(), std::strlen(":0 wayland-0") + 1 + std::strlen("token-123") + 1);
  const char* token = ninja_show_request_token(
      request.data(), static_cast<long>(request.size()), ":0 wayland-0");
  CHECK(token != nullptr && std::string(token) == "token-123");
  // No token: still a request, with an empty one.
  const std::string bare = ninja_show_request("s", nullptr);
  const char* empty = ninja_show_request_token(bare.data(), static_cast<long>(bare.size()), "s");
  CHECK(empty != nullptr && *empty == '\0');
}

TEST(a_request_from_another_screen_is_refused) {
  const std::string request = ninja_show_request(":1", "t");
  CHECK(ninja_show_request_token(request.data(), static_cast<long>(request.size()), ":0") == nullptr);
}

TEST(a_partial_or_garbled_request_is_refused) {
  const std::string request = ninja_show_request("screen", "token");
  const long size = static_cast<long>(request.size());
  // Cut anywhere: no final NUL, or the screen with no token.
  for (long length = -1; length < size; ++length) {
    CHECK(ninja_show_request_token(request.data(), length, "screen") == nullptr);
  }
  // The screen alone, with its NUL: no room for a token.
  const std::string screen_only("screen\0", 7);
  CHECK(ninja_show_request_token(screen_only.data(), 7, "screen") == nullptr);
  CHECK(ninja_show_request_token(nullptr, 10, "screen") == nullptr);
  CHECK(ninja_show_request_token(request.data(), size, nullptr) == nullptr);
  // Bytes that are no request at all.
  const char junk[] = {'\xff', '\x00', '\x01', '\x00'};
  CHECK(ninja_show_request_token(junk, 4, "screen") == nullptr);
  const std::string zeros(1024, '\0');
  CHECK(ninja_show_request_token(zeros.data(), 1024, "") != nullptr);
}

// A global shortcut's command rides after the token (docs/global-hotkeys.md),
// and an older request without one still reads as a plain "show".
TEST(a_running_copy_request_carries_a_command) {
  const std::string with = ninja_show_request(":0", "tok", "toggle-timer");
  CHECK(ninja_show_request_token(with.data(), static_cast<long>(with.size()), ":0") != nullptr);
  CHECK(std::string(ninja_show_request_token(with.data(), static_cast<long>(with.size()), ":0")) ==
        "tok");
  CHECK(std::string(ninja_show_request_command(with.data(), static_cast<long>(with.size()))) ==
        "toggle-timer");
  const std::string without = ninja_show_request(":0", "tok");
  CHECK(ninja_show_request_command(without.data(), static_cast<long>(without.size())) == nullptr);
  const std::string empty_token = ninja_show_request(":0", "", "log-time");
  CHECK(std::string(ninja_show_request_command(empty_token.data(),
                                               static_cast<long>(empty_token.size()))) ==
        "log-time");
}

TEST(a_launch_names_its_command) {
  char app[] = "invoiceninja";
  char toggle[] = "--toggle-timer";
  char log[] = "--log-time";
  char other[] = "--verbose";
  char* a[] = {app, other, toggle};
  CHECK(std::string(ninja_command_of(3, a)) == "toggle-timer");
  char* b[] = {app, log};
  CHECK(std::string(ninja_command_of(2, b)) == "log-time");
  char* c[] = {app, other};
  CHECK(ninja_command_of(2, c) == nullptr);
}

TEST(a_linux_programs_windows_are_matched_to_its_desktop_file) {
  using Keys = std::set<std::string>;
  CHECK(ProgramKeys("firefox.desktop", "") == (Keys{"firefox"}));
  CHECK(ProgramKeys("org.gnome.Epiphany.desktop", "") ==
        (Keys{"org.gnome.epiphany", "epiphany"}));
  CHECK(ProgramKeys("code.desktop", "Code") == (Keys{"code"}));
  CHECK(ProgramKeys("x.desktop", "Writer") == (Keys{"x", "writer"}));
  CHECK(ProgramKeys(".desktop", "").count("") == 0);
  CHECK(ProgramKeys("", "").empty());
}

TEST(a_linux_window_that_shows_web_pages_says_so) {
  CHECK(IsBrowserWindow("anything", "browser"));
  CHECK(IsBrowserWindow("anything", "pop-up"));
  CHECK(IsBrowserWindow("crx_abcdef", ""));
  CHECK(!IsBrowserWindow("code", "browser-window"));
  CHECK(!IsBrowserWindow("code", ""));
}

TEST(a_linux_programs_titles_are_pages_when_in_doubt) {
  CHECK(!MayShowWebPages("code", true, false, {""}));
  CHECK(!MayShowWebPages("code", true, false, {"", "editor"}));
  CHECK(MayShowWebPages("code", false, false, {""}));
  CHECK(MayShowWebPages("surf", true, true, {""}));
  // A dialog of a browser's window: the owner says so.
  CHECK(MayShowWebPages("x", true, false, {"", "browser"}));
  CHECK(MayShowWebPages("crx_abc", true, false, {}));
}
