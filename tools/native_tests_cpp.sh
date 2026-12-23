#!/usr/bin/env bash
# Builds and runs native_tests/cpp: the Windows and Linux runners' pure logic
# (docs/native-tests.md). With CMake when it is installed (as CI has it),
# else with the system's C++ compiler directly. Exits non-zero on any failure.
set -euo pipefail
cd "$(dirname "$0")/../native_tests/cpp"
out="${NATIVE_TESTS_BUILD:-../../build/native_tests/cpp}"
mkdir -p "$out"

if command -v cmake >/dev/null 2>&1; then
  cmake -S . -B "$out" -DCMAKE_BUILD_TYPE=Debug
  cmake --build "$out" --config Debug
  ctest --test-dir "$out" -C Debug --output-on-failure
else
  "${CXX:-c++}" -std=c++17 -Wall -Wextra -Werror \
    -fsanitize=address,undefined -fno-sanitize-recover=all \
    -I. -I../../native -I../../windows/runner -I../../linux/runner \
    main.cc activity_core_test.cc linux_runner_test.cc windows_runner_test.cc -o "$out/native_tests"
  "$out/native_tests"
fi
