module keystore

#flag linux -l:libsecret-1.so.0
#flag linux -l:libglib-2.0.so.0
#flag linux -l:libgobject-2.0.so.0
#flag linux -I @VMODROOT/hashish/internal/keystore
#include "secret_abi.h"

fn C.secret_schema_new(&char, int, ...voidptr) voidptr
fn C.secret_schema_unref(voidptr)
fn C.secret_attributes_build(voidptr, ...voidptr) voidptr
fn C.secret_value_new(&char, int, &char) voidptr
fn C.secret_value_unref(voidptr)
fn C.secret_value_get(voidptr, &uint) &char
fn C.secret_service_store_sync(voidptr, voidptr, voidptr, voidptr, &char, voidptr, voidptr, &voidptr) int
fn C.secret_service_lookup_sync(voidptr, voidptr, voidptr, voidptr, &voidptr) voidptr
fn C.secret_service_clear_sync(voidptr, voidptr, voidptr, voidptr, &voidptr) int
fn C.g_hash_table_unref(voidptr)
fn C.g_error_free(voidptr)
fn C.secret_service_search_sync(voidptr, voidptr, voidptr, int, voidptr, &voidptr) voidptr
fn C.hashish_free_secret_items(voidptr)

// Use the D-Bus Secret Service API explicitly so backend selection cannot
// redirect the session into a libsecret file. Only the account is searchable.
fn secret_query(account string) !(voidptr, voidptr) {
	schema := C.secret_schema_new(c'org.hashwarlock.hashish.oauth', 0, c'account', 0, unsafe { nil })
	if isnil(schema) { return error(unavailable) }
	attrs := C.secret_attributes_build(schema, c'account', account.str, unsafe { nil })
	if isnil(attrs) {
		C.secret_schema_unref(schema)
		return error(unavailable)
	}
	return schema, attrs
}

fn platform_put(account string, data string) ! {
	schema, attrs := secret_query(account)!
	defer {
		C.g_hash_table_unref(attrs)
		C.secret_schema_unref(schema)
	}
	value := C.secret_value_new(&char(data.str), data.len, c'text/plain')
	if isnil(value) { return error(unavailable) }
	defer { C.secret_value_unref(value) }
	mut problem := voidptr(0)
	label := match account {
		'github-v1' { 'Hashish GitHub' }
		'mongodb-v1' { 'Hashish MongoDB' }
		'neo4j-v1' { 'Hashish Neo4j' }
		else {
			if account.starts_with('vault-v1-') {
				'Hashish Vroom vault'
			} else if account.starts_with('vroom-v1-') {
				'Hashish Vroom local session'
			} else if account.starts_with('deferred-v1-') {
				'Hashish private model job'
			} else {
				'Hashish OAuth session'
			}
		}
	}
	ok := C.secret_service_store_sync(0, schema, attrs, 0, &char(label.str), value, 0, &problem)
	if !isnil(problem) {
		C.g_error_free(problem)
		return error(unavailable)
	}
	if ok == 0 { return error(unavailable) }
}

// The directory guard serializes cooperating Vroom writers. A lookup
// may be empty for a locked item, so also check metadata without asking
// for secrets or unlocking an item. Never replace an inaccessible key.
fn vault_item_exists(schema voidptr, attrs voidptr) !bool {
	mut problem := voidptr(0)
	items := C.secret_service_search_sync(0, schema, attrs, 0, 0, &problem)
	defer { if !isnil(items) { C.hashish_free_secret_items(items) } }
	if !isnil(problem) {
		C.g_error_free(problem)
		return error(unavailable)
	}
	return !isnil(items)
}

fn platform_add_vault(account string, data string) ! {
	schema, attrs := secret_query(account)!
	defer {
		C.g_hash_table_unref(attrs)
		C.secret_schema_unref(schema)
	}
	if vault_item_exists(schema, attrs)! { return }
	platform_put(account, data)!
}

fn platform_get(account string) !string {
	schema, attrs := secret_query(account)!
	defer {
		C.g_hash_table_unref(attrs)
		C.secret_schema_unref(schema)
	}
	mut problem := voidptr(0)
	value := C.secret_service_lookup_sync(0, schema, attrs, 0, &problem)
	defer { if !isnil(value) { C.secret_value_unref(value) } }
	if !isnil(problem) {
		C.g_error_free(problem)
		return error(unavailable)
	}
	if isnil(value) {
		if (account.starts_with('vault-v1-') || account.starts_with('signin-v1-')
			|| account.starts_with('mcp-files-v1-'))
			&& vault_item_exists(schema, attrs)! {
			return error(unavailable)
		}
		return ''
	}
	mut length := uint(0)
	bytes := C.secret_value_get(value, &length)
	if isnil(bytes) || length == 0 || length > 65536 { return error(unavailable) }
	return unsafe { (&u8(bytes)).vstring_with_len(int(length)).clone() }
}

fn platform_delete(account string) ! {
	schema, attrs := secret_query(account)!
	defer {
		C.g_hash_table_unref(attrs)
		C.secret_schema_unref(schema)
	}
	mut problem := voidptr(0)
	// FALSE without a GError means there was no matching credential.
	C.secret_service_clear_sync(0, schema, attrs, 0, &problem)
	if !isnil(problem) {
		C.g_error_free(problem)
		return error(unavailable)
	}
}
