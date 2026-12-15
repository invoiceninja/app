#include "running_copy.h"

#include <fcntl.h>
#include <glib-unix.h>
#include <glib/gstdio.h>
#include <poll.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>
#include <string>

#include "running_copy_request.h"

// A copy that takes longer than this to answer is stuck.
static constexpr int kAnswerMs = 2000;
// Sent as it connects, so the rest is only scheduling.
static constexpr int kRequestMs = 200;
static constexpr char kAnswer = '1';

static int listen_fd = -1;
static guint listen_source = 0;
// Held for as long as this copy may listen, so that of two that start at once
// one doesn't take the other's socket away.
static int lock_fd = -1;
// A copy that is running but didn't answer keeps its socket.
static gboolean socket_is_taken = FALSE;

static gchar* in_data_dir(const gchar* name) {
  return g_build_filename(g_get_user_data_dir(), APPLICATION_ID, name, nullptr);
}

// FALSE when |path| is longer than a socket's may be.
static gboolean address_of(const gchar* path, sockaddr_un* address) {
  memset(address, 0, sizeof(*address));
  address->sun_family = AF_UNIX;
  if (strlen(path) >= sizeof(address->sun_path)) return FALSE;
  g_strlcpy(address->sun_path, path, sizeof(address->sun_path));
  return TRUE;
}

static gboolean readable_within(int fd, int ms) {
  pollfd waiting = {fd, POLLIN, 0};
  int ready;
  do {
    ready = poll(&waiting, 1, ms);
  } while (ready < 0 && errno == EINTR);
  return ready > 0;
}

// The screen this copy is on. One that is running on another, at the office
// while its user signs in from home, can't be brought to this one.
static gchar* screen() {
  const gchar* wayland = g_getenv("WAYLAND_DISPLAY");
  const gchar* x11 = g_getenv("DISPLAY");
  return g_strdup_printf("%s %s", wayland != nullptr ? wayland : "",
                         x11 != nullptr ? x11 : "");
}

gboolean ninja_show_running_copy(const gchar* command) {
  g_autofree gchar* path = in_data_dir("show.sock");
  sockaddr_un address;
  if (!address_of(path, &address)) return FALSE;
  // Never waiting to connect, which a stuck copy would have it do for ever.
  const int fd =
      socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) return FALSE;
  gboolean shown = FALSE;
  if (connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) ==
      0) {
    socket_is_taken = TRUE;
    const gchar* token = g_getenv("XDG_ACTIVATION_TOKEN");
    if (token == nullptr) token = g_getenv("DESKTOP_STARTUP_ID");
    if (token == nullptr) token = "";
    // The screen and the token, each with its end.
    g_autofree gchar* here = screen();
    const std::string request = ninja_show_request(here, token, command);
    char answer = 0;
    shown = send(fd, request.data(), request.size(), MSG_NOSIGNAL) ==
                static_cast<ssize_t>(request.size()) &&
            readable_within(fd, kAnswerMs) && read(fd, &answer, 1) == 1 &&
            answer == kAnswer;
  } else if (errno == EAGAIN) {
    // Stuck, with others waiting on it. Refused, or no such file, is none.
    socket_is_taken = TRUE;
  }
  close(fd);
  return shown;
}

struct Listener {
  void (*show)(const gchar* token, const gchar* command, gpointer data);
  gpointer data;
};

static gboolean accept_cb(gint fd, GIOCondition condition, gpointer data) {
  const Listener* listener = static_cast<Listener*>(data);
  const int peer = accept4(fd, nullptr, nullptr, SOCK_CLOEXEC | SOCK_NONBLOCK);
  if (peer < 0) return G_SOURCE_CONTINUE;
  char request[1024];
  const ssize_t length = readable_within(peer, kRequestMs)
                             ? read(peer, request, sizeof(request))
                             : 0;
  // All of it, or it isn't from a copy of this app.
  g_autofree gchar* here = screen();
  const char* token = ninja_show_request_token(request, length, here);
  if (token != nullptr) {
    // GTK is handed this.
    const gboolean usable =
        token[0] != '\0' && g_utf8_validate(token, -1, nullptr);
    const char* command = ninja_show_request_command(request, length);
    const gboolean known =
        command != nullptr && (g_strcmp0(command, "toggle-timer") == 0 ||
                               g_strcmp0(command, "log-time") == 0);
    listener->show(usable ? token : nullptr, known ? command : nullptr,
                   listener->data);
    if (send(peer, &kAnswer, 1, MSG_NOSIGNAL) < 0) {
      g_debug("No answer to the other copy: %s", g_strerror(errno));
    }
  }
  close(peer);
  return G_SOURCE_CONTINUE;
}

void ninja_listen_for_copies(void (*show)(const gchar* token,
                                          const gchar* command, gpointer data),
                             gpointer data) {
  if (listen_fd >= 0 || socket_is_taken) return;
  g_autofree gchar* path = in_data_dir("show.sock");
  sockaddr_un address;
  if (!address_of(path, &address)) return;
  if (lock_fd < 0) {
    // Not made here if there is no such directory: where the app keeps its
    // data is settled by which of two there is (path_provider_linux).
    g_autofree gchar* lock = in_data_dir("show.lock");
    const int fd = open(lock, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0) return;
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
      close(fd);
      socket_is_taken = TRUE;
      return;
    }
    lock_fd = fd;
  }
  const int fd =
      socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
  if (fd < 0) return;
  // Left by a copy that crashed, since this one has the lock.
  g_unlink(path);
  const mode_t mask = umask(0077);
  const int bound =
      bind(fd, reinterpret_cast<sockaddr*>(&address), sizeof(address));
  umask(mask);
  if (bound != 0 || listen(fd, 4) != 0) {
    g_warning("Can't listen on %s: %s", path, g_strerror(errno));
    close(fd);
    return;
  }
  listen_fd = fd;
  listen_source = g_unix_fd_add_full(
      G_PRIORITY_DEFAULT, fd, G_IO_IN, accept_cb, new Listener{show, data},
      [](gpointer listener) { delete static_cast<Listener*>(listener); });
}

void ninja_stop_listening_for_copies() {
  // Nor start again: it is on its way out.
  socket_is_taken = TRUE;
  if (listen_fd >= 0) {
    g_source_remove(listen_source);
    listen_source = 0;
    close(listen_fd);
    listen_fd = -1;
    g_autofree gchar* path = in_data_dir("show.sock");
    g_unlink(path);
  }
  if (lock_fd >= 0) {
    close(lock_fd);
    lock_fd = -1;
  }
}
