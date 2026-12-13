#ifndef NATIVE_TESTS_CHECK_H_
#define NATIVE_TESTS_CHECK_H_

// A test framework of one macro: no download in CI, and nothing that needs
// exceptions (the Windows runner builds without them). docs/native-tests.md.

#include <cstdio>
#include <functional>
#include <string>
#include <vector>

namespace native_tests {

struct Test {
  const char* name;
  std::function<void()> body;
};

inline std::vector<Test>& Registry() {
  static std::vector<Test> tests;
  return tests;
}

inline int& Failures() {
  static int failures = 0;
  return failures;
}

struct Register {
  Register(const char* name, std::function<void()> body) {
    Registry().push_back({name, std::move(body)});
  }
};

}  // namespace native_tests

#define NT_CONCAT2(a, b) a##b
#define NT_CONCAT(a, b) NT_CONCAT2(a, b)

// TEST(name) { ... } registers a test.
#define TEST(name)                                                    \
  static void name();                                                 \
  static native_tests::Register NT_CONCAT(register_, name)(#name, name); \
  static void name()

// CHECK(condition) records a failure with its line and goes on.
#define CHECK(condition)                                                \
  do {                                                                  \
    if (!(condition)) {                                                 \
      ++native_tests::Failures();                                       \
      std::fprintf(stderr, "%s:%d: FAILED: %s\n", __FILE__, __LINE__, \
                   #condition);                                         \
    }                                                                   \
  } while (0)

#define CHECK_EQ(a, b) CHECK((a) == (b))

#endif  // NATIVE_TESTS_CHECK_H_
