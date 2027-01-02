module nativefs

#flag windows -ladvapi32
#include <windows.h>
#include <winreg.h>

#define hashish_open_environment(user, path, out) RegOpenKeyExW((user) ? HKEY_CURRENT_USER : HKEY_LOCAL_MACHINE, (path), 0, KEY_NOTIFY, (PHKEY)(out))
#define hashish_open_user_root(out) RegOpenCurrentUser(KEY_NOTIFY, (PHKEY)(out))
#define hashish_arm_key(key, filter, event) RegNotifyChangeKeyValue((HKEY)(key), FALSE, (filter) | 0x10000000u, (HANDLE)(event), TRUE)

fn C.hashish_open_environment(user bool, path &u16, out &voidptr) i32
fn C.hashish_open_user_root(out &voidptr) i32
fn C.hashish_arm_key(key voidptr, filter u32, event voidptr) i32
fn C.CreateEventW(attributes voidptr, manual bool, initial bool, name &u16) voidptr
fn C.ResetEvent(handle voidptr) i32

// Windows 8+ REG_NOTIFY_THREAD_AGNOSTIC keeps the wait alive across
// host thread changes. Neither key is opened with query or write rights.
fn environment_key(user bool) !voidptr {
	path := if user { 'Environment' } else { r'SYSTEM\CurrentControlSet\Control\Session Manager\Environment' }
	wide := path.to_wide()
	defer { unsafe { free(wide) } }
	mut key := unsafe { nil }
	code := C.hashish_open_environment(user, wide, &key)
	if code == 0 { return key }
	if user && code == C.ERROR_FILE_NOT_FOUND { return unsafe { nil } }
	return error(notify_error)
}

fn (mut n Notification) arm_key() !bool {
	if C.ResetEvent(n.handle) == 0 { return error(notify_error) }
	if C.hashish_arm_key(n.key, if n.parent { u32(1) } else { u32(4) }, n.handle) != 0 {
		return error(notify_error)
	}
	if !n.parent { return true }
	// Arm before testing for creation so a key made during the initial
	// open cannot be missed. Ignore changes to other user subkeys.
	child := environment_key(true)!
	if isnil(child) { return false }
	C.RegCloseKey(n.key)
	n.key = child
	n.parent = false
	if C.ResetEvent(n.handle) == 0 || C.hashish_arm_key(n.key, 4, n.handle) != 0 {
		return error(notify_error)
	}
	return true
}

fn notify_windows_key(user bool) !&Notification {
	mut key := environment_key(user)!
	parent := isnil(key)
	if parent && C.hashish_open_user_root(&key) != 0 { return error(notify_error) }
	// A manual-reset event remains observable after the group wait.
	handle := C.CreateEventW(unsafe { nil }, true, false, unsafe { nil })
	if isnil(handle) {
		C.RegCloseKey(key)
		return error(notify_error)
	}
	mut n := &Notification{handle: handle, key: key, parent: parent, registry: true}
	n.arm_key() or {
		n.close()
		return error(notify_error)
	}
	return n
}
