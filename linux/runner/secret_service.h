#ifndef RUNNER_SECRET_SERVICE_H_
#define RUNNER_SECRET_SERVICE_H_

#include <glib.h>

// The host keyring (org.freedesktop.secrets) by libsecret's SecretService API,
// never its Simple API (docs/flatpak.md § A Flatpak whose Secret portal fails
// falls back to the host keyring).
//
// Inside a Flatpak or Snap, libsecret's Simple API, which
// flutter_secure_storage_linux uses, picks its file backend whenever the
// desktop's Secret portal answers, and SECRET_BACKEND cannot override that
// (secret-backend.c checks the sandbox first). When the portal's backend then
// fails ("user interaction failed": gnome-keyring 3.36's portal reads only a
// collection named "login"), granting the host keyring changes nothing. These
// functions skip the backend choice and talk to the service directly, with the
// plugin's schema and attribute, so the item is the very one the plugin reads
// and writes outside a sandbox.
//
// No Flutter here, so the container test compiles it on its own.

// The plugin's JSON blob, or null when there is none. FALSE on an error.
gboolean ninja_secret_service_lookup(const gchar* keyring_app_id,
                                     gchar** value, GError** error);

// Replaces the blob, in the default collection, as the plugin's store does.
gboolean ninja_secret_service_store(const gchar* keyring_app_id,
                                    const gchar* value, GError** error);

// Removes the blob. TRUE when there was none.
gboolean ninja_secret_service_clear(const gchar* keyring_app_id,
                                    GError** error);

#endif  // RUNNER_SECRET_SERVICE_H_
