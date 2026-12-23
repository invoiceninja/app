#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>
#include <libsecret/secret.h>

#include <cerrno>

#include "activity_channel.h"
#include "flutter/generated_plugin_registrant.h"
#include "running_copy.h"
#include "secret_service.h"
#include "window_size.h"

// Channel behind the app-painted title bar. The window is frameless (client-
// side decorations with an empty titlebar), so every affordance a header bar
// used to provide is routed back here from Flutter.
static constexpr char kWindowChannel[] = "invoice_ninja/native_window";

// The window's part in the system tray timer, whose icon and menu are Dart's
// (docs/menu-bar-timer.md).
static constexpr char kTrayChannel[] = "invoice_ninja/menu_bar_timer";

// The host keyring without libsecret's backend choice, for a sandbox whose
// Secret portal fails (secret_service.h, linux_secret_storage.dart).
static constexpr char kSecretServiceChannel[] = "invoice_ninja/secret_service";

// Flattens the CSD titlebar we install in place of the GtkHeaderBar. Without
// it a theme can still allocate the `.titlebar` node a minimum height, leaving
// a phantom band above the Flutter surface.
static constexpr char kTitlebarCss[] =
    "window.csd > .titlebar:not(headerbar) {"
    "  min-height: 0px; padding: 0px; margin: 0px;"
    "  border: none; background: none; box-shadow: none;"
    "}";

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  FlMethodChannel* tray_channel;
  FlMethodChannel* secret_service_channel;
  // Global shortcuts (docs/global-hotkeys.md): this desktop registers none, so
  // `register` answers unsupported; a `--toggle-timer` / `--log-time` launch
  // reaches Dart here as `pressed`.
  FlMethodChannel* hotkeys_channel;
  // Closing the window hides it: a timer is running, and shows in the tray.
  gboolean tray_keeps_running;
  gboolean tray_is_quitting;
  gboolean is_fullscreen;
  // Last pointer press, cached for gtk_window_begin_move_drag. See
  // ninja_event_handler.
  guint drag_button;
  gint drag_x_root;
  gint drag_y_root;
  guint32 drag_time;
  // Automatic timesheets' recorder (docs/automatic-timesheets.md).
  ActivityChannel* activity;
  // Shows the window when no frame has come; see first_frame_timeout_cb.
  guint first_frame_timeout_id;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Builds the chrome payload behind both the `windowChrome` pull and the
// `windowChromeChanged` push, so the two can never disagree.
//
// `maximized` and `active` are passed IN rather than read back off the window,
// because the push path cannot read them: GtkWidget::window-state-event is
// G_SIGNAL_RUN_LAST, so a handler installed with g_signal_connect runs BEFORE
// GtkWindow's class closure — and that class closure is what assigns
// priv->maximized from the event. gtk_window_is_maximized() would therefore
// return the PREVIOUS value on every maximize, restore and snap, which is
// exactly the desync `native_window.dart` says this channel exists to prevent.
// The pull path has no such constraint and passes the live values.
static FlValue* window_chrome_value(MyApplication* self, gboolean maximized,
                                    gboolean active) {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "fullscreen",
                           fl_value_new_bool(self->is_fullscreen));
  // Strictly maximized, never tiled: a half-snapped GNOME window is
  // GDK_WINDOW_STATE_TILED, and the drawn glyph must not offer "restore" for it.
  fl_value_set_string_take(map, "maximized", fl_value_new_bool(maximized));
  fl_value_set_string_take(map, "active", fl_value_new_bool(active));
  // Always true here: the GTK runner has no kill switch — it hides the title
  // bar unconditionally in `activate`, so there is never an OS caption for the
  // app's own band to double up on. Sent explicitly all the same, so the field
  // means the same thing on both frameless platforms.
  fl_value_set_string_take(map, "customFrame", fl_value_new_bool(TRUE));
  // Explicit zero, and it must be explicit: WindowChrome.fromMap falls back to
  // the macOS default of 70 when the KEY IS ABSENT, and only preserves a zero
  // that was actually sent. No native buttons float over this window's content.
  // Deliberately no `captionHeight` — Dart owns the band height here.
  fl_value_set_string_take(map, "buttonsTrailingX", fl_value_new_float(0.0));
  return map;
}

// The pull path: reads the window directly, which is safe outside the signal.
static FlValue* window_chrome_now(MyApplication* self) {
  const gboolean maximized =
      self->window != nullptr && gtk_window_is_maximized(self->window);
  const gboolean active =
      self->window != nullptr && gtk_window_is_active(self->window);
  return window_chrome_value(self, maximized, active);
}

static void publish_window_chrome(MyApplication* self, gboolean maximized,
                                  gboolean active) {
  if (self->window_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) value = window_chrome_value(self, maximized, active);
  fl_method_channel_invoke_method(self->window_channel, "windowChromeChanged",
                                  value, nullptr, nullptr, nullptr);
}

static gboolean window_state_cb(GtkWidget* widget, GdkEventWindowState* event,
                                gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  // Every flag comes from the event, never from the window — see
  // window_chrome_value for why reading the window here is a transition stale.
  // GDK_WINDOW_STATE_TILED is included in the mask because a GNOME half-snap
  // changes focus without changing maximized, and the glyph and the dim both
  // need refreshing; `maximized` itself deliberately ignores the tiled bit.
  const GdkWindowState mask =
      static_cast<GdkWindowState>(GDK_WINDOW_STATE_MAXIMIZED |
                                  GDK_WINDOW_STATE_FULLSCREEN |
                                  GDK_WINDOW_STATE_FOCUSED |
                                  GDK_WINDOW_STATE_TILED);
  if (event->changed_mask & mask) {
    self->is_fullscreen =
        (event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
    publish_window_chrome(
        self, (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0,
        (event->new_window_state & GDK_WINDOW_STATE_FOCUSED) != 0);
  }
  // LOAD-BEARING: returning TRUE stops propagation, and GTK's own CSD handler
  // needs this event too — it is what applies the .maximized style class and
  // drops the shadow when tiled. It is also what updates the state this
  // handler deliberately does not read.
  return FALSE;
}

// Caches the last pointer press so `startDrag` has a valid grab serial.
//
// Platform-channel calls are dispatched from the GTK main loop but OUTSIDE
// gtk_main_do_event, so gtk_get_current_event() returns NULL and
// gtk_get_current_event_time() returns GDK_CURRENT_TIME (0). X11 usually
// tolerates a zero timestamp; Wayland's xdg_toplevel.move requires a real grab
// serial and the compositor may simply drop the request — i.e. the band would
// silently not drag on GNOME Wayland.
//
// gdk_event_handler_set is process-global and singular. None of the registered
// Linux plugins uses it today, but a future one could clash.
// GDK's default dispatcher, restored in dispose. GTK installs
// `(GdkEventFunc) gtk_main_do_event` itself in do_post_parse_initialization();
// this trampoline reaches the same place without the function-pointer cast.
static void default_event_handler(GdkEvent* event, gpointer) {
  gtk_main_do_event(event);
}

static void ninja_event_handler(GdkEvent* event, gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (event->type == GDK_BUTTON_PRESS) {
    self->drag_button = event->button.button;
    self->drag_x_root = static_cast<gint>(event->button.x_root);
    self->drag_y_root = static_cast<gint>(event->button.y_root);
    self->drag_time = event->button.time;
  }
  gtk_main_do_event(event);
}

static void window_method_cb(FlMethodChannel* channel,
                             FlMethodCall* method_call, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  GtkWindow* window = self->window;
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "windowChrome") == 0) {
    // Answered before the null-window guard on purpose: replying with null
    // here would leave Dart on WindowChrome's macOS defaults, which reserve
    // 70 logical px of empty leading space for traffic lights that do not
    // exist on this platform.
    g_autoptr(FlValue) value = window_chrome_now(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
  } else if (window == nullptr) {
    // Every remaining method acts on the window. It can legitimately be gone —
    // `close` destroys it while the engine is still draining calls.
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "startDrag") == 0) {
    // Refuse rather than drag from a bogus origin. With no cached press the
    // fields are all 0, and X11's _NET_WM_MOVERESIZE would compute the grab
    // offset against the screen origin — the window jumps to the top-left on
    // the first pixel of movement. (The `button != 0` fallback covers only the
    // button, not the coordinates.)
    if (self->drag_time != 0) {
      gtk_window_begin_move_drag(window, self->drag_button, self->drag_x_root,
                                 self->drag_y_root, self->drag_time);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "minimize") == 0) {
    gtk_window_iconify(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "toggleMaximize") == 0 ||
             g_strcmp0(method, "doubleClick") == 0) {
    if (gtk_window_is_maximized(window)) {
      gtk_window_unmaximize(window);
    } else {
      gtk_window_maximize(window);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "close") == 0) {
    gtk_window_close(window);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "setWindowButtonsHidden") == 0) {
    // No native buttons here — the cluster is Flutter's own, so hiding it is a
    // Dart-side concern. Succeed rather than returning NotImplemented, or the
    // Debug Panel logs an error on every toggle.
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (g_strcmp0(method, "setContentSize") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    double width = 0;
    double height = 0;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* w = fl_value_lookup_string(args, "width");
      FlValue* h = fl_value_lookup_string(args, "height");
      // fl_value_get_float is g_return_val_if_fail'd on the type; an int on the
      // wire would log a GLib-CRITICAL and silently yield 0.0.
      if (w != nullptr && fl_value_get_type(w) == FL_VALUE_TYPE_FLOAT) {
        width = fl_value_get_float(w);
      }
      if (h != nullptr && fl_value_get_type(h) == FL_VALUE_TYPE_FLOAT) {
        height = fl_value_get_float(h);
      }
    }
    // gtk_window_resize is g_return_if_fail'd on width > 0 && height > 0, which
    // logs two Gtk-CRITICALs and aborts outright under G_DEBUG=fatal-criticals.
    // Bail BEFORE unmaximizing, or a bad payload leaves the window restored
    // with no resize applied.
    // And never NaN, infinite or huge: static_cast<gint> of one is undefined.
    if (!ninja_content_size_ok(width, height)) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "bad_args", "width and height must be 1 to 100000", nullptr));
    } else {
      if (gtk_window_is_maximized(window)) {
        gtk_window_unmaximize(window);
      }
      gtk_window_resize(window, static_cast<gint>(width),
                        static_cast<gint>(height));
      // gtk_window_resize is a REQUEST the window manager must ack, so the
      // achieved size is not knowable synchronously. Reporting the request back
      // means the Debug Panel's clamp warning cannot fire on Linux; detecting a
      // clamp would need a one-shot configure-event handler with a timeout.
      g_autoptr(FlValue) value = fl_value_new_map();
      fl_value_set_string_take(value, "width", fl_value_new_float(width));
      fl_value_set_string_take(value, "height", fl_value_new_float(height));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(value));
    }
  } else {
    // `showSystemMenu` lands here on purpose. GDK's own
    // gdk_window_show_window_menu needs a live GdkEvent, which a channel call
    // does not have, and keeping a copied one alive is more machinery than the
    // affordance is worth — Linux users reach the same menu through their
    // window manager (Alt+Space on GNOME and KDE). `NativeWindow._invoke`
    // swallows the resulting error, so the right-click is simply inert.
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

static void show_window(const gchar* token, const gchar* command,
                        gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->window == nullptr) return;
  // A global shortcut's command: Start or stop happens behind; Log time
  // comes forward with the panel.
  if (command != nullptr && self->hotkeys_channel != nullptr) {
    const gboolean toggle = g_strcmp0(command, "toggle-timer") == 0;
    g_autoptr(FlValue) args = fl_value_new_map();
    fl_value_set_string_take(
        args, "action",
        fl_value_new_string(toggle ? "toggle_timer" : "quick_entry"));
    fl_method_channel_invoke_method(self->hotkeys_channel, "pressed", args,
                                    nullptr, nullptr, nullptr);
    if (toggle) return;
  }
  // Lets it take the focus on Wayland, which otherwise only says it wants to.
  if (token != nullptr) gtk_window_set_startup_id(self->window, token);
  gtk_window_present(self->window);
}

static void hotkeys_method_cb(FlMethodChannel* channel,
                              FlMethodCall* method_call, gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(method_call), "register") == 0) {
    g_autoptr(FlValue) answer = fl_value_new_map();
    fl_value_set_string_take(answer, "supported", fl_value_new_bool(FALSE));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(answer));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  fl_method_call_respond(method_call, response, nullptr);
}

// Connected ahead of Flutter's own handler, which asks Dart whether to quit.
static gboolean delete_event_cb(GtkWidget* widget, GdkEvent* event,
                                gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  if (self->tray_is_quitting || !self->tray_keeps_running) {
    // It is going, and can't be what another copy brings forward.
    ninja_stop_listening_for_copies();
    return FALSE;
  }
  gtk_widget_hide(widget);
  if (self->tray_channel != nullptr) {
    fl_method_channel_invoke_method(self->tray_channel, "closed", nullptr,
                                    nullptr, nullptr, nullptr);
  }
  return TRUE;
}

static void tray_method_cb(FlMethodChannel* channel, FlMethodCall* method_call,
                           gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response =
      FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));

  if (g_strcmp0(method, "keepRunning") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
    self->tray_keeps_running = args != nullptr &&
                               fl_value_get_type(args) == FL_VALUE_TYPE_BOOL &&
                               fl_value_get_bool(args);
  } else if (g_strcmp0(method, "showWindow") == 0) {
    show_window(nullptr, nullptr, self);
  } else if (g_strcmp0(method, "showIfHidden") == 0) {
    // The icon has gone, and with it the way back. Not before the first frame,
    // which is what shows it then.
    if (self->window != nullptr && self->first_frame_timeout_id == 0 &&
        !gtk_widget_get_visible(GTK_WIDGET(self->window))) {
      show_window(nullptr, nullptr, self);
    }
  } else if (g_strcmp0(method, "quit") == 0) {
    // As its close button does, so that Dart is asked, and saves what it has to.
    self->tray_is_quitting = TRUE;
    if (self->window != nullptr) gtk_window_close(self->window);
  } else {
    g_clear_object(&response);
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

// lookup / store / clear on this app's item in the host keyring, for the
// packaging named in the arguments map's "package" ("flatpak" or "snap"). A
// failure is a PlatformException carrying libsecret's message, as the plugin's
// is; a keyring left locked is code "KeyringLocked".
static void secret_service_method_cb(FlMethodChannel* channel,
                                     FlMethodCall* method_call,
                                     gpointer user_data) {
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;
  g_autoptr(GError) secret_error = nullptr;

  const gboolean is_map =
      args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP;
  FlValue* package_value =
      is_map ? fl_value_lookup_string(args, "package") : nullptr;
  FlValue* value_value = is_map ? fl_value_lookup_string(args, "value") : nullptr;
  const gchar* package =
      package_value != nullptr &&
              fl_value_get_type(package_value) == FL_VALUE_TYPE_STRING
          ? fl_value_get_string(package_value)
          : nullptr;

  if (package == nullptr || package[0] == '\0') {
    response = FL_METHOD_RESPONSE(fl_method_error_response_new(
        "Bad arguments", "the package is required", nullptr));
  } else if (g_strcmp0(method, "lookup") == 0) {
    g_autofree gchar* value = nullptr;
    if (ninja_secret_service_lookup(KEYRING_APPLICATION_ID, package, &value,
                                    &secret_error)) {
      g_autoptr(FlValue) result =
          value == nullptr ? fl_value_new_null() : fl_value_new_string(value);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  } else if (g_strcmp0(method, "store") == 0) {
    if (value_value == nullptr ||
        fl_value_get_type(value_value) != FL_VALUE_TYPE_STRING) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "Bad arguments", "store takes the value as a string", nullptr));
    } else if (ninja_secret_service_store(KEYRING_APPLICATION_ID, package,
                                          fl_value_get_string(value_value),
                                          &secret_error)) {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else if (g_strcmp0(method, "clear") == 0) {
    if (ninja_secret_service_clear(KEYRING_APPLICATION_ID, package,
                                   &secret_error)) {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  if (response == nullptr) {
    const gboolean locked =
        secret_error != nullptr &&
        g_error_matches(secret_error, SECRET_ERROR, SECRET_ERROR_IS_LOCKED);
    g_autofree gchar* message = g_utf8_make_valid(
        secret_error != nullptr ? secret_error->message : "Libsecret error",
        -1);
    g_warning("secret_service %s: %s", method, message);
    response = FL_METHOD_RESPONSE(fl_method_error_response_new(
        locked ? "KeyringLocked" : "Libsecret error", message, nullptr));
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method, error->message);
  }
}

// How long the window stays hidden waiting for the first frame.
static constexpr guint kFirstFrameTimeoutSeconds = 5;

static void cancel_first_frame_timeout(MyApplication* self) {
  if (self->first_frame_timeout_id != 0) {
    g_source_remove(self->first_frame_timeout_id);
    self->first_frame_timeout_id = 0;
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  cancel_first_frame_timeout(self);
  // Dart has a data directory by now, where the first launch had none.
  ninja_listen_for_copies(show_window, self);
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// The window is shown on the first frame, so a launch that never draws one
// (the GPU driver refusing the context inside a sandbox, or the Dart side
// stalling before runApp) used to leave a running process with no window and
// nothing on screen to close or report (invoiceninja/app#194). After
// kFirstFrameTimeoutSeconds the window is shown regardless: empty, but there,
// with a line on stderr saying why. A frame that comes later draws into it.
static gboolean first_frame_timeout_cb(gpointer data) {
  MyApplication* self = MY_APPLICATION(data);
  self->first_frame_timeout_id = 0;
  if (self->window != nullptr &&
      !gtk_widget_get_visible(GTK_WIDGET(self->window))) {
    g_warning(
        "No frame was drawn in %u seconds, so the window is shown empty. If it "
        "stays empty, the graphics driver or the app's startup is stuck: "
        "please report it with this output.",
        kFirstFrameTimeoutSeconds);
    gtk_widget_show(GTK_WIDGET(self->window));
  }
  return G_SOURCE_REMOVE;
}

// The engine honours FLUTTER_LINUX_RENDERER=software but still starts Impeller,
// which has no software backend: the first frame aborts with "Impeller DlText
// cannot be drawn to a Skia canvas" (docs/upstream-workarounds.md entry 30).
// So when a user chooses the software renderer, Impeller is turned off with it.
static void match_impeller_to_renderer(FlDartProject* project) {
  if (g_strcmp0(g_getenv("FLUTTER_LINUX_RENDERER"), "software") == 0) {
    fl_dart_project_set_enable_impeller(project, FALSE);
  }
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));

  self->window = window;
  // The window is finalized on close, long before the application is disposed
  // (main.cc unrefs the app only after g_application_run returns), so a raw
  // pointer here would dangle for every channel call in between — and the
  // `window == nullptr` guard in window_method_cb would never fire, because
  // the pointer would be non-null-but-freed. A weak pointer nulls it for us.
  g_object_add_weak_pointer(G_OBJECT(window),
                            reinterpret_cast<gpointer*>(&self->window));

  // Hide the OS title bar so Flutter can paint the app's own full-width band
  // (see `WindowFrame`).
  //
  // `gtk_window_set_titlebar` with an empty widget, NOT
  // `gtk_window_set_decorated(FALSE)` — these are not two spellings of the same
  // thing. set_titlebar is what turns client-side decorations ON, which keeps
  // _GTK_FRAME_EXTENTS, the automatic .maximized/.tiled handling and — the
  // decisive part — GTK's own resize handles.
  //
  // How much that buys depends on the compositor, and the earlier version of
  // this comment overstated it. set_titlebar first evaluates
  // gtk_window_supports_client_shadow(), which needs an RGBA visual AND
  // gdk_screen_is_composited(). With a compositor: wide invisible handles on
  // all four edges, a drop shadow and rounded corners. Without one (i3,
  // openbox, VNC, some remote desktops) GTK falls back to `.solid-csd` — square
  // corners, no shadow, and a resize border on the order of a single pixel. set_decorated(FALSE) leaves client_decorated
  // false, so GTK's edge hit-testing short-circuits and there is NO mouse
  // resize at all until we reimplement eight edges (and their cursors) over
  // Flutter's pointer stream. On Wayland it is worse still: no server-side
  // decorations exist to fall back to, so the window would be neither movable
  // nor resizable.
  //
  // This also collapses the old GNOME-vs-other-WM branch: with neither a header
  // bar nor a traditional title bar wanted, the X11 WM detection decided
  // nothing, so it (and <gdk/gdkx.h>) are gone. Leaving the unused locals
  // behind would fail the build outright — linux/CMakeLists.txt sets -Werror.
  GtkWidget* titlebar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
  gtk_widget_set_size_request(titlebar, -1, 0);
  gtk_widget_show(titlebar);
  gtk_window_set_titlebar(window, titlebar);

  g_autoptr(GtkCssProvider) css = gtk_css_provider_new();
  gtk_css_provider_load_from_data(css, kTitlebarCss, -1, nullptr);
  gtk_style_context_add_provider_for_screen(
      gdk_screen_get_default(), GTK_STYLE_PROVIDER(css),
      GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);

  // Still needed with no visible title: Alt-Tab, the taskbar and _NET_WM_NAME
  // all read it.
  gtk_window_set_title(window, "Invoice Ninja");

  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(window_state_cb), self);

  // Before the view, for the reason at delete_event_cb.
  g_signal_connect(window, "delete-event", G_CALLBACK(delete_event_cb), self);
  ninja_listen_for_copies(show_window, self);

  gtk_window_set_default_size(window, 1280, 720);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  // A way to run on the older renderer when Impeller draws nothing on a
  // machine (invoiceninja/app#194). The engine's own
  // FLUTTER_ENGINE_SWITCHES are compiled out of a release build, so this is
  // the only switch a user of a published build has.
  if (g_strcmp0(g_getenv("INVOICENINJA_NO_IMPELLER"), "1") == 0) {
    g_message("INVOICENINJA_NO_IMPELLER=1: Impeller is off.");
    fl_dart_project_set_enable_impeller(project, FALSE);
  }
  match_impeller_to_renderer(project);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  // activate can run more than once; one timer, for the newest window.
  cancel_first_frame_timeout(self);
  self->first_frame_timeout_id = g_timeout_add_seconds(
      kFirstFrameTimeoutSeconds, first_frame_timeout_cb, self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  // Drives the app-painted title bar (see WindowFrame on the Dart side).
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  // GApplication::activate can be emitted more than once; without this a second
  // activate leaks the previous channel.
  g_clear_object(&self->window_channel);
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), kWindowChannel,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);

  g_clear_object(&self->tray_channel);
  self->tray_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)), kTrayChannel,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->tray_channel, tray_method_cb,
                                            self, nullptr);

  g_clear_object(&self->hotkeys_channel);
  self->hotkeys_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "invoice_ninja/hotkeys", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->hotkeys_channel,
                                            hotkeys_method_cb, self, nullptr);

  g_clear_object(&self->secret_service_channel);
  self->secret_service_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      kSecretServiceChannel, FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->secret_service_channel, secret_service_method_cb, self, nullptr);

  delete self->activity;
  self->activity = new ActivityChannel(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)));

  // Must be installed before the first drag; see ninja_event_handler.
  gdk_event_handler_set(ninja_event_handler, self, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  // The timer holds a raw pointer to this object.
  cancel_first_frame_timeout(self);
  // Restore the default dispatcher before this object dies. `ninja_event_handler`
  // holds a raw MyApplication* and WRITES into it, so leaving it installed is a
  // use-after-free waiting for any GDK dispatch during teardown — a plugin
  // spinning a nested main-context iteration, a shutdown dialog, a crash
  // reporter. "The main loop has stopped" is not a guarantee g_application_run
  // returning actually gives.
  // Dropping our ref is not enough: fl_method_channel_new hands the messenger a
  // ref on `self` and leaves the handler registered, so an engine that outlives
  // this object would keep dispatching into freed memory.
  if (self->window_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->window_channel, nullptr,
                                              nullptr, nullptr);
  }
  if (self->tray_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->tray_channel, nullptr,
                                              nullptr, nullptr);
  }
  if (self->secret_service_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->secret_service_channel,
                                              nullptr, nullptr, nullptr);
  }
  if (self->hotkeys_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->hotkeys_channel, nullptr,
                                              nullptr, nullptr);
  }
  delete self->activity;
  self->activity = nullptr;
  ninja_stop_listening_for_copies();
  gdk_event_handler_set(default_event_handler, nullptr, nullptr);
  g_clear_object(&self->window_channel);
  g_clear_object(&self->tray_channel);
  g_clear_object(&self->secret_service_channel);
  g_clear_object(&self->hotkeys_channel);
  if (self->window != nullptr) {
    g_object_remove_weak_pointer(G_OBJECT(self->window),
                                 reinterpret_cast<gpointer*>(&self->window));
    self->window = nullptr;
  }
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

// The Linux app ID was com.invoiceninja.admin until it took over v1's Flathub
// ID (docs/flatpak.md § The Linux app ID is v1's Flathub ID). path_provider
// names the app's data directory after the GApplication ID, so an AppImage or
// Snap install from before the rename keeps its database, unsynced outbox and
// preferences only if that directory moves with it. A rename, once, before
// Flutter starts: never over an existing directory, and a failure leaves both
// where they are (the app then starts clean, as on a fresh install). Inside a
// Flatpak the data home is per app ID, so there is never a legacy directory.
static void migrate_legacy_data_dir() {
  const gchar* data_home = g_get_user_data_dir();
  g_autofree gchar* legacy =
      g_build_filename(data_home, LEGACY_APPLICATION_ID, nullptr);
  g_autofree gchar* current =
      g_build_filename(data_home, APPLICATION_ID, nullptr);
  if (!g_file_test(legacy, G_FILE_TEST_IS_DIR) ||
      g_file_test(current, G_FILE_TEST_EXISTS)) {
    return;
  }
  if (g_rename(legacy, current) != 0) {
    g_warning("Could not move %s to %s: %s", legacy, current,
              g_strerror(errno));
  }
}

MyApplication* my_application_new() {
  migrate_legacy_data_dir();

  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
