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
// fails ("user interaction failed": gnome-keyring before 42 answers the portal
// only from a keyring named "login"), granting the host keyring changes
// nothing. These functions skip the backend choice and talk to the service
// directly.
//
// The item is this app's own, never the plugin's: schema and label
// "<keyring app id>/SecretService", attributes account =
// "<keyring app id>.secretService" and package = |package| ("flatpak" or
// "snap"), so a Flatpak and a Snap on one machine, and an AppImage using the
// plugin's item, never share a key. Its value is the same JSON object of keys
// the plugin keeps.
//
// No Flutter here, so the container test compiles it on its own.

// The JSON blob, or null only when no such item exists. An item that is still
// locked after the unlock prompt (dismissed, or no prompt could be shown), or
// whose secret can't be read, is an error (SECRET_ERROR_IS_LOCKED), never
// null: a read that could not see the key must not look like "no key".
gboolean ninja_secret_service_lookup(const gchar* keyring_app_id,
                                     const gchar* package, gchar** value,
                                     GError** error);

// Replaces the blob, in the default collection.
gboolean ninja_secret_service_store(const gchar* keyring_app_id,
                                    const gchar* package, const gchar* value,
                                    GError** error);

// Removes the blob. TRUE when there was none.
gboolean ninja_secret_service_clear(const gchar* keyring_app_id,
                                    const gchar* package, GError** error);

#endif  // RUNNER_SECRET_SERVICE_H_
