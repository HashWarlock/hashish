module keystore

#flag darwin -framework Security
#flag darwin -framework CoreFoundation
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>

fn C.CFDictionaryCreateMutable(voidptr, i64, voidptr, voidptr) voidptr
fn C.CFDictionarySetValue(voidptr, voidptr, voidptr)
fn C.CFDictionaryRemoveValue(voidptr, voidptr)
fn C.CFStringCreateWithBytes(voidptr, &u8, i64, u32, bool) voidptr
fn C.CFDataCreate(voidptr, &u8, i64) voidptr
fn C.CFDataGetLength(voidptr) i64
fn C.CFDataGetBytePtr(voidptr) &u8
fn C.CFDataGetTypeID() u64
fn C.CFGetTypeID(voidptr) u64
fn C.CFRelease(voidptr)
fn C.SecItemAdd(voidptr, voidptr) i32
fn C.SecItemUpdate(voidptr, voidptr) i32
fn C.SecItemCopyMatching(voidptr, voidptr) i32
fn C.SecItemDelete(voidptr) i32

fn keychain_dictionary() !voidptr {
	// The standard callbacks retain inserted objects until the dictionary is released.
	dict := C.CFDictionaryCreateMutable(C.kCFAllocatorDefault, 0, &C.kCFTypeDictionaryKeyCallBacks,
		&C.kCFTypeDictionaryValueCallBacks)
	if isnil(dict) { return error('Cannot allocate Keychain query') }
	return dict
}

fn keychain_string(value string) !voidptr {
	if value == '' { return error('Invalid Keychain identifier') }
	text := voidptr(C.CFStringCreateWithBytes(C.kCFAllocatorDefault, value.str, value.len,
		C.kCFStringEncodingUTF8, false))
	if isnil(text) { return error('Invalid Keychain identifier') }
	return text
}

fn keychain_query(account string) !voidptr {
	service := keychain_string('org.hashwarlock.hashish.oauth')!
	defer { C.CFRelease(service) }
	name := keychain_string(account)!
	defer { C.CFRelease(name) }
	query := keychain_dictionary()!
	C.CFDictionarySetValue(query, C.kSecClass, C.kSecClassGenericPassword)
	C.CFDictionarySetValue(query, C.kSecAttrService, service)
	C.CFDictionarySetValue(query, C.kSecAttrAccount, name)
	C.CFDictionarySetValue(query, C.kSecAttrSynchronizable, C.kCFBooleanFalse)
	return query
}

fn platform_put(account string, data string) ! {
	write_credential(account, data, true)!
}

fn platform_add_vault(account string, data string) ! {
	write_credential(account, data, false)!
}

fn write_credential(account string, data string, replace bool) ! {
	if data == '' { return error('Empty Keychain credential') }
	query := keychain_query(account)!
	defer { C.CFRelease(query) }
	value := voidptr(C.CFDataCreate(C.kCFAllocatorDefault, data.str, data.len))
	if isnil(value) { return error('Cannot allocate Keychain credential') }
	defer { C.CFRelease(value) }
	C.CFDictionarySetValue(query, C.kSecValueData, value)
	mut status := C.SecItemAdd(query, unsafe { nil })
	if status == C.errSecDuplicateItem {
		if !replace { return }
		// Updating in place preserves the item's access controls and keeps
		// the previous credential intact if the replacement is denied.
		C.CFDictionaryRemoveValue(query, C.kSecValueData)
		changes := keychain_dictionary()!
		defer { C.CFRelease(changes) }
		C.CFDictionarySetValue(changes, C.kSecValueData, value)
		status = C.SecItemUpdate(query, changes)
	}
	if status != C.errSecSuccess { return error('Cannot store credential in Keychain') }
}

fn platform_get(account string) !string {
	query := keychain_query(account)!
	defer { C.CFRelease(query) }
	C.CFDictionarySetValue(query, C.kSecMatchLimit, C.kSecMatchLimitOne)
	C.CFDictionarySetValue(query, C.kSecReturnData, C.kCFBooleanTrue)
	mut value := unsafe { nil }
	status := C.SecItemCopyMatching(query, voidptr(&value))
	if status == C.errSecItemNotFound { return '' }
	if status != C.errSecSuccess || isnil(value) { return error('Cannot read Keychain credential') }
	defer { C.CFRelease(value) }
	if C.CFGetTypeID(value) != C.CFDataGetTypeID() { return error('Invalid Keychain credential') }
	length := C.CFDataGetLength(value)
	bytes := &u8(C.CFDataGetBytePtr(value))
	if length <= 0 || length > 65536 || isnil(bytes) {
		return error('Invalid Keychain credential')
	}
	return unsafe { bytes.vstring_with_len(int(length)).clone() }
}

fn platform_delete(account string) ! {
	query := keychain_query(account)!
	defer { C.CFRelease(query) }
	status := C.SecItemDelete(query)
	if status != C.errSecSuccess && status != C.errSecItemNotFound {
		return error('Cannot remove Keychain credential')
	}
}
