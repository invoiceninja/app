#include "secret_service.h"

#include <libsecret/secret.h>

// This app's own item in the host keyring (secret_service.h): not the
// plugin's, whose schema flutter_secure_storage_linux builds from a dangling
// pointer (it is stored as "+"), and one per packaging.
namespace {

struct Item {
  gchar* name;
  gchar* account;
  gchar* package;
  SecretSchema schema;
  GHashTable* attributes;

  Item(const gchar* app_id, const gchar* package_name)
      : name(g_strdup_printf("%s/SecretService", app_id)),
        account(g_strdup_printf("%s.secretService", app_id)),
        package(g_strdup(package_name)),
        schema{},
        attributes(g_hash_table_new(g_str_hash, g_str_equal)) {
    schema.name = name;
    schema.flags = SECRET_SCHEMA_NONE;
    schema.attributes[0] = {"account", SECRET_SCHEMA_ATTRIBUTE_STRING};
    schema.attributes[1] = {"package", SECRET_SCHEMA_ATTRIBUTE_STRING};
    schema.attributes[2] = {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING};
    g_hash_table_insert(attributes, const_cast<gchar*>("account"), account);
    g_hash_table_insert(attributes, const_cast<gchar*>("package"), package);
  }

  ~Item() {
    g_hash_table_unref(attributes);
    g_free(package);
    g_free(account);
    g_free(name);
  }

  Item(const Item&) = delete;
  Item& operator=(const Item&) = delete;
};

}  // namespace

gboolean ninja_secret_service_lookup(const gchar* keyring_app_id,
                                     const gchar* package, gchar** value,
                                     GError** error) {
  *value = nullptr;
  Item item(keyring_app_id, package);
  // Not secret_service_lookup_sync: on a locked item whose unlock prompt is
  // dismissed it returns null with no error, which would read as "no key"
  // and have a new one minted over the store. A search reports each item
  // with its lock state, so a locked one is an error. A null service: libsecret
  // opens the session-bus SecretService itself, whatever backend its Simple
  // API chose for this process.
  GError* search_error = nullptr;
  GList* items = secret_service_search_sync(
      nullptr, &item.schema, item.attributes,
      static_cast<SecretSearchFlags>(SECRET_SEARCH_ALL | SECRET_SEARCH_UNLOCK |
                                     SECRET_SEARCH_LOAD_SECRETS),
      nullptr, &search_error);
  if (search_error != nullptr) {
    g_propagate_error(error, search_error);
    return FALSE;
  }
  if (items == nullptr) return TRUE;  // No such item: genuinely no key.

  gboolean found = FALSE;
  for (GList* l = items; l != nullptr; l = l->next) {
    if (secret_item_get_locked(SECRET_ITEM(l->data))) {
      g_set_error(error, SECRET_ERROR, SECRET_ERROR_IS_LOCKED,
                  "KeyringLocked: the keyring was not unlocked");
      g_list_free_full(items, g_object_unref);
      return FALSE;
    }
  }
  SecretValue* secret = secret_item_get_secret(SECRET_ITEM(items->data));
  if (secret == nullptr) {
    g_set_error(error, SECRET_ERROR, SECRET_ERROR_IS_LOCKED,
                "KeyringLocked: the item's secret could not be read");
  } else {
    const gchar* text = secret_value_get_text(secret);
    if (text == nullptr) {
      g_set_error(error, SECRET_ERROR, SECRET_ERROR_PROTOCOL,
                  "the item's secret is not text");
    } else {
      *value = g_strdup(text);
      found = TRUE;
    }
    secret_value_unref(secret);
  }
  g_list_free_full(items, g_object_unref);
  return found;
}

gboolean ninja_secret_service_store(const gchar* keyring_app_id,
                                    const gchar* package, const gchar* value,
                                    GError** error) {
  Item item(keyring_app_id, package);
  SecretValue* secret = secret_value_new(value, -1, "text/plain");
  gboolean stored = secret_service_store_sync(
      nullptr, &item.schema, item.attributes, SECRET_COLLECTION_DEFAULT,
      item.name, secret, nullptr, error);
  secret_value_unref(secret);
  return stored;
}

gboolean ninja_secret_service_clear(const gchar* keyring_app_id,
                                    const gchar* package, GError** error) {
  Item item(keyring_app_id, package);
  GError* clear_error = nullptr;
  secret_service_clear_sync(nullptr, &item.schema, item.attributes, nullptr,
                            &clear_error);
  if (clear_error != nullptr) {
    g_propagate_error(error, clear_error);
    return FALSE;
  }
  return TRUE;
}
