module nativefs

import os

#include <windows.h>

fn C.FindFirstChangeNotificationW(path &u16, watch_subtree bool, filter u32) voidptr
fn C.FindNextChangeNotification(handle voidptr) bool
fn C.FindCloseChangeNotification(handle voidptr) bool
fn C.WaitForMultipleObjects(count u32, handles &voidptr, all bool, ms u32) u32

// Hold every checked ancestor against replacement until notification
// registration. Release those locks before returning to permit renames.
fn notify_windows(root string, parts []string) !&Notification {
	mut path := os.abs_path(root)
	mut parents := []voidptr{cap: parts.len + 1}
	defer { for h in parents { C.CloseHandle(h) } }
	parents << publication_directory(path)!
	for name in parts {
		path = os.join_path(path, name)
		parents << publication_directory(path)!
	}
	mut info := [13]u32{}
	if C.GetFileInformationByHandle(parents.last(), voidptr(&info[0])) == 0 {
		return error(notify_error)
	}
	identity := LocalIdentity{device: info[7], inode: (u64(info[11]) << 32) | info[12]}
	wide := path.replace('/', '\\').to_wide()
	defer { unsafe { free(wide) } }
	filter := u32(C.FILE_NOTIFY_CHANGE_FILE_NAME | C.FILE_NOTIFY_CHANGE_DIR_NAME
		| C.FILE_NOTIFY_CHANGE_SIZE | C.FILE_NOTIFY_CHANGE_LAST_WRITE | C.FILE_NOTIFY_CHANGE_ATTRIBUTES)
	handle := C.FindFirstChangeNotificationW(wide, false, filter)
	if handle == voidptr(-1) { return error(notify_error) }
	return &Notification{handle: handle, identity: identity}
}

fn (mut n Notification) close_windows() {
	if n.registry {
		C.RegCloseKey(n.key)
		C.CloseHandle(n.handle)
		return
	}
	C.FindCloseChangeNotification(n.handle)
}

fn wait_windows(sources []&Notification, ms int) !bool {
	mut handles := []voidptr{cap: sources.len}
	for src in sources { handles << src.handle }
	state := C.WaitForMultipleObjects(u32(sources.len), &handles[0], false, u32(ms))
	if state == u32(C.WAIT_TIMEOUT) { return false }
	if state >= u32(sources.len) { return error(notify_error) }
	return true
}

fn (mut n Notification) take_windows() !NativeChange {
	state := C.WaitForSingleObject(n.handle, 0)
	if state == C.WAIT_TIMEOUT { return NativeChange{} }
	if state != C.WAIT_OBJECT_0 { return error(notify_error) }
	if n.registry { return NativeChange{unknown: n.arm_key()!} }
	if !C.FindNextChangeNotification(n.handle) {
		return error(notify_error)
	}
	// A name-free signal is a comparison hint, never an instruction to
	// enumerate a folder or transmit a setting.
	return NativeChange{unknown: true}
}
