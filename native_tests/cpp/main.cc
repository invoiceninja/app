// The Windows and Linux runners' pure logic (docs/native-tests.md): built by
// native_tests/cpp/CMakeLists.txt and run in CI's build-windows and
// build-linux. Exits non-zero on any failed CHECK.
#include <cstdio>

#include "check.h"

int main() {
  int run = 0;
  for (const auto& test : native_tests::Registry()) {
    const int before = native_tests::Failures();
    test.body();
    ++run;
    std::printf("%s %s\n", native_tests::Failures() == before ? "ok  " : "FAIL",
                test.name);
  }
  std::printf("%d tests, %d failed checks\n", run, native_tests::Failures());
  return native_tests::Failures() == 0 && run > 0 ? 0 : 1;
}
