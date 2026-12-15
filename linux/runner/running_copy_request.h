#ifndef RUNNER_RUNNING_COPY_REQUEST_H_
#define RUNNER_RUNNING_COPY_REQUEST_H_

#include <cstddef>
#include <cstring>
#include <string>

// What a second copy of the app sends the running one to bring it forward
// (running_copy.cc): the screen it is on and its activation token, each with
// its terminating NUL. Plain C++, so a unit test runs it (native_tests/cpp,
// docs/native-tests.md).
inline std::string ninja_show_request(const char* screen, const char* token,
                                      const char* command = nullptr) {
  std::string request(screen != nullptr ? screen : "");
  request += '\0';
  request += token != nullptr ? token : "";
  request += '\0';
  // A global shortcut's command (`--toggle-timer`, `--log-time`,
  // docs/global-hotkeys.md), a third field an older copy never reads.
  if (command != nullptr && command[0] != '\0') {
    request += command;
    request += '\0';
  }
  return request;
}

// The command in |request| after its token, or nullptr when it carries none.
// |request| must already be whole (ninja_show_request_token).
inline const char* ninja_show_request_command(const char* request,
                                              long length) {
  if (request == nullptr || length <= 1 || request[length - 1] != '\0') {
    return nullptr;
  }
  const char* token = request + strlen(request) + 1;
  if (token >= request + length) return nullptr;
  const char* command = token + strlen(token) + 1;
  if (command >= request + length || command[0] == '\0') return nullptr;
  return command;
}

// The command a launch asks the running copy for, from its arguments:
// "toggle-timer" for --toggle-timer, "log-time" for --log-time, else nullptr.
inline const char* ninja_command_of(int argc, char** argv) {
  for (int i = 1; i < argc; ++i) {
    if (argv[i] == nullptr) continue;
    if (strcmp(argv[i], "--toggle-timer") == 0) return "toggle-timer";
    if (strcmp(argv[i], "--log-time") == 0) return "log-time";
  }
  return nullptr;
}

// The token in |request| (|length| bytes read) when it is a whole request
// from a copy on the screen |here|; nullptr otherwise. All of it, or it isn't
// from a copy of this app: it ends in a NUL, and a screen and a token fit.
inline const char* ninja_show_request_token(const char* request, long length,
                                            const char* here) {
  if (request == nullptr || here == nullptr || length <= 1 ||
      request[length - 1] != '\0') {
    return nullptr;
  }
  const char* token = request + strlen(request) + 1;
  if (token >= request + length || strcmp(request, here) != 0) return nullptr;
  return token;
}

#endif  // RUNNER_RUNNING_COPY_REQUEST_H_
