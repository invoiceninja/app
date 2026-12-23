# The Windows and Linux runners' pure logic, as one test executable
# (docs/native-tests.md). It compiles the runners' own headers — nothing of
# Flutter, Win32 or GTK — so it builds on any compiler, and CI runs it on the
# runner it belongs to: build-windows (MSVC) and build-linux (GCC, with the
# address and undefined-behaviour sanitizers).
#
#   tools/native_tests_cpp.sh
cmake_minimum_required(VERSION 3.14)
project(native_tests LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

add_executable(native_tests
  main.cc
  activity_core_test.cc
  linux_runner_test.cc
  windows_runner_test.cc
)
target_include_directories(native_tests PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}"
  "${CMAKE_CURRENT_SOURCE_DIR}/../../native"
  "${CMAKE_CURRENT_SOURCE_DIR}/../../windows/runner"
  "${CMAKE_CURRENT_SOURCE_DIR}/../../linux/runner"
)

option(NATIVE_TESTS_SANITIZE "Build with ASan and UBSan (not MSVC)" ON)
if(MSVC)
  # As strict as the runner (apply_standard_settings), exceptions off too.
  target_compile_options(native_tests PRIVATE /W4 /WX /utf-8 /EHs-c-)
  target_compile_definitions(native_tests PRIVATE _HAS_EXCEPTIONS=0)
else()
  target_compile_options(native_tests PRIVATE -Wall -Wextra -Werror)
  if(NATIVE_TESTS_SANITIZE)
    target_compile_options(native_tests PRIVATE
      -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer)
    target_link_options(native_tests PRIVATE -fsanitize=address,undefined)
  endif()
endif()

enable_testing()
add_test(NAME native_tests COMMAND native_tests)
