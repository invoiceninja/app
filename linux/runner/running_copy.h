#ifndef RUNNER_RUNNING_COPY_H_
#define RUNNER_RUNNING_COPY_H_

#include <gtk/gtk.h>

// One copy of the app runs at a time, since the store takes one (store_lock.dart).
// Opening it again brings the first forward, which is also the way back to a
// window closed into the system tray (docs/menu-bar-timer.md).
//
// Over a socket beside the store, and not GApplication's own uniqueness, which
// needs a name on the session bus that a snap isn't allowed.

// Asks a copy that is already running to show itself. TRUE when it has, and
// this one is done. Before GTK starts, which takes the token that lets the
// window come to the front out of the environment.
// With |command| (a global shortcut's, docs/global-hotkeys.md) the running
// copy runs it rather than only coming forward.
gboolean ninja_show_running_copy(const gchar* command);

// Calls |show| with that token, or null, whenever another copy asks. Does
// nothing until there is somewhere to listen, so it is called again later.
void ninja_listen_for_copies(void (*show)(const gchar* token,
                                          const gchar* command, gpointer data),
                             gpointer data);

void ninja_stop_listening_for_copies();

#endif  // RUNNER_RUNNING_COPY_H_
