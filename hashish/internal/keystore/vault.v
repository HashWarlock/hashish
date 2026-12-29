module keystore

// Key custody for an admitted Vroom host. The caller determines its
// approved product and principal scope. Nothing here makes an admission
// decision or gives a plugin direct access to an account name.
import crypto.rand as csrand
import crypto.sha256
import crypto.subtle
import hashish.internal.contracts
import os

const vault_failed = 'Secret vault failed'
const vault_hex = '0123456789abcdef'

pub struct VaultKeyMissing {
	Error
}

pub fn (_ VaultKeyMissing) msg() string {
	return 'Secret vault key is missing'
}

@[noinit]
pub struct SystemVault {
	directory string
	scope     string
}

pub fn system_vault(directory string, scope string) !SystemVault {
	if !os.is_abs_path(directory) || directory.contains_u8(0) || !os.is_dir(directory)
		|| !service_token(scope) {
		return error(vault_failed)
	}
	path := os.real_path(directory)
	if !os.is_abs_path(path) || !os.is_dir(path) { return error(vault_failed) }
	return SystemVault{path, scope}
}

fn (v SystemVault) account(id string) !string {
	if !contracts.vault_identity(v.directory != '', service_token(v.scope), id.len,
		id.len <= 128 && id.bytes().all(it.is_alnum() || it in [`-`, `_`])) {
		return error(vault_failed)
	}
	return 'vault-v1-' + sha256.hexhash(v.directory + '\x00' + v.scope + '\x00' + id)
}

fn (v SystemVault) guard(account string) !MigrationGuard {
	if os.real_path(v.directory) != v.directory || !os.is_dir(v.directory) {
		return error(vault_failed)
	}
	return vault_lock(v.directory, account) or { return error(vault_failed) }
}

fn vault_nibble(ch u8) u8 {
	return if ch <= `9` { ch - `0` } else { ch - `a` + 10 }
}

// The OS adapter returns its own buffer. Accept the exact lowercase
// encoding only. A corrupt credential must never look unprovisioned.
fn read_vault(account string, provision bool) !(int, []u8) {
	mut raw := vault_read_owned(account) or { return error(vault_failed) }
	defer { subtle.secure_zero(mut raw) }
	return decode_vault_record(raw, provision)!
}

fn decode_vault_record(raw []u8, provision bool) !(int, []u8) {
	step := contracts.vault_record(true, true, raw.len,
		raw.len == 64 && raw.all(it.is_digit() || (it >= `a` && it <= `f`)), provision)
	if step == 0 { return error(vault_failed) }
	if step != 3 { return step, []u8{} }
	mut key := []u8{len: 32}
	for i in 0 .. key.len {
		key[i] = (vault_nibble(raw[2 * i]) << 4) | vault_nibble(raw[2 * i + 1])
	}
	return step, key
}

fn create_vault_key(account string) ! {
	mut key := []u8{len: 32}
	defer { subtle.secure_zero(mut key) }
	csrand.read(mut key) or { return error(vault_failed) }
	mut encoded := []u8{len: 64, cap: 65}
	defer { subtle.secure_zero(mut encoded) }
	for i, b in key {
		encoded[2 * i] = vault_hex[b >> 4]
		encoded[2 * i + 1] = vault_hex[b & 15]
	}
	vault_write_borrowed(account, encoded) or { return error(vault_failed) }
}

// A second provision returns the stored fingerprint. When adding a
// credential, report only the key actually read back under the guard.
pub fn (v SystemVault) provision(id string) !string {
	name := v.account(id)!
	guard := v.guard(name)!
	defer { guard.release() }
	step, mut key := read_vault(name, true)!
	defer { subtle.secure_zero(mut key) }
	if step == 3 { return sha256.sum(key).hex() }
	if step != 2 { return error(vault_failed) }
	create_vault_key(name)!
	record, mut stored := read_vault(name, false)!
	defer { subtle.secure_zero(mut stored) }
	if record != 3 { return error(vault_failed) }
	return sha256.sum(stored).hex()
}

fn (v SystemVault) use_key(id string, fingerprint string, retire bool) ![]u8 {
	name := v.account(id)!
	guard := v.guard(name)!
	defer { guard.release() }
	record, mut key := read_vault(name, false)!
	valid := service_token(fingerprint)
	matches := valid && key.len == 32 && subtle.constant_time_compare(
		sha256.sum(key).hex().bytes(), fingerprint.bytes()) == 1
	action := contracts.vault_use(record, key.len, valid, matches, retire)
	if action == 2 { return key }
	subtle.secure_zero(mut key)
	if action == 1 { return VaultKeyMissing{} }
	if action != 3 { return error(vault_failed) }
	platform_delete(name) or { return error(vault_failed) }
	state, mut checked := read_vault(name, false)!
	defer { subtle.secure_zero(mut checked) }
	if state != 1 { return error(vault_failed) }
	return []u8{}
}

// Every successful load transfers a new buffer. The consuming host must
// clear it with subtle.secure_zero immediately after use.
pub fn (v SystemVault) load(id string, fingerprint string) ![]u8 {
	return v.use_key(id, fingerprint, false)!
}

// Explicit host cleanup only, conditional on the current fingerprint.
pub fn (v SystemVault) retire(id string, fingerprint string) ! {
	v.use_key(id, fingerprint, true)!
}
