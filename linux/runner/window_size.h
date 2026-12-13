#ifndef RUNNER_WINDOW_SIZE_H_
#define RUNNER_WINDOW_SIZE_H_

// Whether a content size Dart asked for (`setContentSize`, the Debug Panel)
// can be handed to GTK: 1 to 100000 pixels a side. Not NaN or infinite,
// which `width < 1.0` let through, and a cast to gint of one is undefined —
// the same guard as the Windows runner's (win32_window.cpp). Plain C++, so a
// unit test runs it (native_tests/cpp, docs/native-tests.md).
inline bool ninja_content_size_ok(double width, double height) {
  return width >= 1.0 && height >= 1.0 && width <= 100000.0 &&
         height <= 100000.0;
}

#endif  // RUNNER_WINDOW_SIZE_H_
