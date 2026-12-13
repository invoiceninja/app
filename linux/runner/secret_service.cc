#include "secret_service.h"

#include <libsecret/secret.h>

// flutter_secure_storage_linux_plugin.cc: the schema and the label are
// "<APPLICATION_ID>/FlutterSecureStorage", the one attribute is
// account = "<APPLICATION_ID>.secureStorage", and the value is a JSON object of
// every key the app stores. A different name here would be a different item.
namespace {

struct Item {
  gchar* name;
  gchar* account;
  SecretSchema schema;
  GHashTable* attributes;

  explicit Item(const gchar* app_id)
      : name(g_strdup_printf("%s/SecretService", app_id)),
        account(g_strdup_printf("%s.secretService", app_id)),
        schema{},
        attributes(g_hash_table_new(g_str_hash, g_str_equal)) {
    schema.name = name;
    schema.flags = SECRET_SCHEMA_NONE;
    schema.attributes[0] = {"account", SECRET_SCHEMA_ATTRIBUTE_STRING};
    schema.attributes[1] = {nullptr, SECRET_SCHEMA_ATTRIBUTE_STRING};
    g_hash_table_insert(attributes, const_cast<gchar*>("account"), account);
  }

  ~Item() {
    g_hash_table_unref(attributes);
    g_free(account);
    g_free(name);
  }

  Item(const Item&) = delete;
  Item& operator=(const Item&) = delete;
};

}  // namespace

gboolean ninja_secret_service_lookup(const gchar* keyring_app_id,
                                     gchar** value, GError** error) {
  *value = nullptr;
  Item item(keyring_app_id);
  // A null service: libsecret opens the session-bus SecretService itself,
  // whatever backend its Simple API chose for this process.
  SecretValue* secret = secret_service_lookup_sync(
      nullptr, &item.schema, item.attributes, nullptr, error);
  if (secret == nullptr) {
    return error == nullptr || *error == nullptr;
  }
  const gchar* text = secret_value_get_text(secret);
  *value = g_strdup(text == nullptr ? "" : text);
  secret_value_unref(secret);
  return TRUE;
}

gboolean ninja_secret_service_store(const gchar* keyring_app_id,
                                    const gchar* value, GError** error) {
  Item item(keyring_app_id);
  SecretValue* secret = secret_value_new(value, -1, "text/plain");
  gboolean stored = secret_service_store_sync(
      nullptr, &item.schema, item.attributes, SECRET_COLLECTION_DEFAULT,
      item.name, secret, nullptr, error);
  secret_value_unref(secret);
  return stored;
}

gboolean ninja_secret_service_clear(const gchar* keyring_app_id,
                                    GError** error) {
  Item item(keyring_app_id);
  secret_service_clear_sync(nullptr, &item.schema, item.attributes, nullptr,
                            error);
  return error == nullptr || *error == nullptr;
}
