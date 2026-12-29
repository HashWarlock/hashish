// Linux libsecret-1 stable ABI. Opaque objects stay owned by the library.
// These declarations let the native adapter use the versioned runtime
// without installing the GLib and GObject development toolchains.
#ifndef HASHISH_SECRET_ABI_H
#define HASHISH_SECRET_ABI_H
extern void *secret_schema_new(const char *, int, ...);
extern void secret_schema_unref(void *);
extern void *secret_attributes_build(const void *, ...);
extern void *secret_value_new(const char *, long, const char *);
extern void secret_value_unref(void *);
extern const char *secret_value_get(void *, unsigned long *);
extern int secret_service_store_sync(void *, const void *, void *, const char *, const char *, void *, void *, void **);
extern void *secret_service_lookup_sync(void *, const void *, void *, void *, void **);
extern int secret_service_clear_sync(void *, const void *, void *, void *, void **);
extern void g_hash_table_unref(void *);
extern void g_error_free(void *);
extern void *secret_service_search_sync(void *, const void *, void *, int, void *, void **);
extern void g_list_free_full(void *, void (*)(void *));
extern void g_object_unref(void *);
static inline void hashish_free_secret_items(void *items) {
    g_list_free_full(items, g_object_unref);
}
#endif
