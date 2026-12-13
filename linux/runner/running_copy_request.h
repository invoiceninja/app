#ifndef RUNNER_RUNNING_COPY_REQUEST_H_
#define RUNNER_RUNNING_COPY_REQUEST_H_

#include <cstddef>
#include <cstring>
#include <string>

// What a second copy of the app sends the running one to bring it forward
// (running_copy.cc): the screen it is on and its activation token, each with
// its terminating NUL. Plain C++, so a unit test runs it (native_tests/cpp,
// docs/native-tests.md).
inline std::string ninja_show_request(const char* screen, const char* token) {
  std::string request(screen != nullptr ? screen : "");
  request += '\0';
  request += token != nullptr ? token : "";
  request += '\0';
  return request;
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
