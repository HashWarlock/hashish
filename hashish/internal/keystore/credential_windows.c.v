module keystore

import crypto.aes
import crypto.rand as csrand
import crypto.sha256
import encoding.binary

#flag windows -ladvapi32
#include <windows.h>
#include <wincred.h>

@[typedef]
struct C.CREDENTIALW {
mut:
	Type               u32
	TargetName         &u16
	CredentialBlobSize u32
	CredentialBlob     &u8
	Persist            u32
	UserName           &u16
}

fn C.CredWriteW(&C.CREDENTIALW, u32) bool
fn C.CredReadW(&u16, u32, u32, &&C.CREDENTIALW) bool
fn C.CredDeleteW(&u16, u32, u32) bool
fn C.CredFree(voidptr)
fn C.CreateMutexW(voidptr, bool, &u16) voidptr
fn C.SecureZeroMemory(voidptr, uint) voidptr

const win_service = 'org.hashwarlock.hashish.oauth'
const cred_error = 'Cannot access Windows Credential Manager'
const cred_invalid = 'Invalid Windows credential'
const blob_limit = 2560 // CRED_MAX_CREDENTIAL_BLOB_SIZE on supported Windows versions
const session_limit = 65536

fn win_target(account string) !string {
	if account.len !in 1 .. 129 || !account.bytes().all((it >= `a` && it <= `z`) || it.is_digit() || it in [
		`.`,
		`_`,
		`-`,
	]) {
		return error(cred_invalid)
	}
	return win_service + '/' + account
}

fn win_write(target string, bytes []u8) ! {
	if bytes.len !in 1 .. (blob_limit + 1) { return error(cred_invalid) }
	name := target.to_wide()
	user := win_service.to_wide()
	defer { unsafe {
		free(name)
		free(user)
	}
	 }
	mut item := C.CREDENTIALW{}
	item.Type = C.CRED_TYPE_GENERIC
	item.TargetName = name
	item.UserName = user
	item.Persist = C.CRED_PERSIST_LOCAL_MACHINE
	item.CredentialBlobSize = u32(bytes.len)
	item.CredentialBlob = bytes.data
	if !C.CredWriteW(&item, 0) { return error(cred_error) }
}

fn win_read(target string) ![]u8 {
	name := target.to_wide()
	defer { unsafe { free(name) } }
	mut item := unsafe { &C.CREDENTIALW(nil) }
	if !C.CredReadW(name, C.CRED_TYPE_GENERIC, 0, &item) {
		if C.GetLastError() == C.ERROR_NOT_FOUND { return []u8{} }
		return error(cred_error)
	}
	if isnil(item) { return error(cred_error) }
	defer { C.CredFree(item) }
	size := item.CredentialBlobSize
	if item.Type != C.CRED_TYPE_GENERIC || item.Persist != C.CRED_PERSIST_LOCAL_MACHINE
		|| size == 0 || size > blob_limit || isnil(item.CredentialBlob) {
		return error(cred_invalid)
	}
	defer { C.SecureZeroMemory(item.CredentialBlob, size) }
	return unsafe { item.CredentialBlob.vbytes(int(size)).clone() }
}

fn win_remove(target string) ! {
	name := target.to_wide()
	defer { unsafe { free(name) } }
	if !C.CredDeleteW(name, C.CRED_TYPE_GENERIC, 0) && C.GetLastError() != C.ERROR_NOT_FOUND {
		return error(cred_error)
	}
}

// The vault is per-user and shared across logon sessions. A bounded named
// mutex serializes readers, replacement and logout across Hashish processes.
fn win_lock(target string) !voidptr {
	mut user := [257]u16{}
	mut size := u32(user.len)
	if !C.GetUserNameW(&user[0], voidptr(&size)) { return error(cred_error) }
	username := unsafe { string_from_wide(&user[0]) }
	id := sha256.hexhash(username + '/' + target)
	name := ('Global\\' + win_service + '-' + id).to_wide()
	handle := C.CreateMutexW(0, false, name)
	unsafe { free(name) }
	if isnil(handle) { return error(cred_error) }
	status := C.WaitForSingleObject(handle, 5000)
	if status != C.WAIT_OBJECT_0 && status != C.WAIT_ABANDONED {
		C.CloseHandle(handle)
		return error(cred_error)
	}
	return handle
}

fn win_unlock(handle voidptr) {
	C.ReleaseMutex(handle)
	C.CloseHandle(handle)
}

// A single CredWrite publishes the only copy of this generation's key.
// Header = version, slot, plaintext length, AES-256 key and 96-bit nonce.
// Small sessions fit inline. Larger ciphertext lives in alternating slots.
// An interruption before publication leaves the prior credential intact.
// After publication the previous slot has no remaining key in the vault.
const key_start = 6
const nonce_start = key_start + 32
const header_size = nonce_start + aes.gcm_nonce_size
const max_parts = (session_limit + aes.gcm_tag_size + blob_limit - 1) / blob_limit

fn win_parts(length int) int {
	sealed := length + aes.gcm_tag_size
	if sealed + header_size <= blob_limit { return 0 }
	return (sealed + blob_limit - 1) / blob_limit
}

fn win_length(root []u8) !int {
	if root.len < header_size || root[0] != 1 || root[1] > 1 { return error(cred_invalid) }
	size := binary.big_endian_u32(root[2..key_start])
	if size == 0 || size > session_limit { return error(cred_invalid) }
	expected := if win_parts(int(size)) == 0 {
		header_size + int(size) + aes.gcm_tag_size
	} else {
		header_size
	}
	if root.len != expected { return error(cred_invalid) }
	return int(size)
}

fn win_part(target string, slot u8, index int) string {
	return '${target}/${slot}/${index}'
}

fn platform_put(account string, data string) ! {
	write_credential(account, data, true)!
}

fn platform_add_vault(account string, data string) ! {
	write_credential(account, data, false)!
}

fn write_credential(account string, data string, replace bool) ! {
	if data.len == 0 || data.len > session_limit { return error(cred_invalid) }
	target := win_target(account)!
	guard := win_lock(target)!
	defer { win_unlock(guard) }
	old := win_read(target)!
	defer { if old.len > 0 { C.SecureZeroMemory(old.data, old.len) } }
	if !replace && old.len != 0 { return }
	previous := if old.len == 0 { 0 } else { win_parts(win_length(old)!) }
	mut root := []u8{len: header_size, cap: blob_limit}
	defer { C.SecureZeroMemory(root.data, root.len) }
	csrand.read(mut root) or { return error(cred_error) }
	root[0] = 1
	root[1] = if old.len == 0 { u8(0) } else { u8(1 - old[1]) }
	binary.big_endian_put_u32_at(mut root, u32(data.len), 2)
	cipher := aes.new_aes_gcm(root[key_start..nonce_start])!
	// Encrypt from the caller's immutable string without creating another
	// plaintext buffer. No secret occurs in a target name or an error.
	plain := unsafe { data.str.vbytes(data.len) }
	body := cipher.encrypt(plain, root[nonce_start..header_size], (target + '/' + root[1].str()).bytes())!
	parts := win_parts(data.len)
	if parts == 0 { root << body }
	for i in 0 .. parts {
		start := i * blob_limit
		win_write(win_part(target, root[1], i), body[start..int_min(start + blob_limit, body.len)])!
	}
	win_write(target, root)!
	// The credential is now committed. Cleanup of retired ciphertext cannot
	// undo the write. Logout also sweeps both slots and reports failures.
	for i in 0 .. previous { win_remove(win_part(target, old[1], i)) or {} }
}

fn platform_get(account string) !string {
	target := win_target(account)!
	guard := win_lock(target)!
	defer { win_unlock(guard) }
	root := win_read(target)!
	if root.len == 0 { return '' }
	defer { C.SecureZeroMemory(root.data, root.len) }
	length := win_length(root)!
	mut body := root[header_size..].clone()
	for i in 0 .. win_parts(length) {
		chunk := win_read(win_part(target, root[1], i))!
		if chunk.len != int_min(blob_limit, length + aes.gcm_tag_size - body.len) {
			return error(cred_invalid)
		}
		body << chunk
	}
	cipher := aes.new_aes_gcm(root[key_start..nonce_start])!
	plain := cipher.decrypt(body, root[nonce_start..header_size], (target + '/' + root[1].str()).bytes()) or { return error(cred_invalid) }
	defer { C.SecureZeroMemory(plain.data, plain.len) }
	return plain.bytestr()
}

fn platform_delete(account string) ! {
	target := win_target(account)!
	guard := win_lock(target)!
	defer { win_unlock(guard) }
	// Remove the key first. Sweep both bounded slots, including chunks
	// staged by a process that exited before replacing its root.
	win_remove(target)!
	mut failed := false
	for slot in [u8(0), 1] {
		for i in 0 .. max_parts {
			win_remove(win_part(target, slot, i)) or { failed = true }
		}
	}
	if failed { return error(cred_error) }
}
