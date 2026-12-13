// linux/runner's pure logic: the content size guard and the request a second
// copy sends the running one.
#include <cmath>
#include <cstring>
#include <limits>
#include <string>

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
