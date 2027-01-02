module keystore

// The rotation journal allocates a fresh random slot before each write.
// No SQLite page holds the wrapped payload or its key. Account names
// cannot collide with vault keys or sign-in credentials.
import crypto.sha256
import crypto.subtle

fn (v SystemVault) part_name(slot string, part int) !string {
	if !service_token(slot) || part !in [0, 1] { return error(vault_failed) }
	return 'vault-v1-item-' + sha256.hexhash(v.directory + '\x00' + v.scope + '\x00' + slot + part.str())
}

pub fn (v SystemVault) store_part(slot string, part int, data []u8) ! {
	if data.len == 0 || data.len > 65536 || 0 in data { return error(vault_failed) }
	name := v.part_name(slot, part)!
	put_sign_in_bytes(name, data) or { return error(vault_failed) }
	mut stored := vault_read_owned(name) or { return error(vault_failed) }
	defer { subtle.secure_zero(mut stored) }
	if stored != data { return error(vault_failed) }
}

pub fn (v SystemVault) read_part(slot string, part int) ![]u8 {
	name := v.part_name(slot, part)!
	return vault_read_owned(name) or { return error(vault_failed) }
}

pub fn (v SystemVault) erase_part(slot string, part int) ! {
	name := v.part_name(slot, part)!
	platform_delete(name) or { return error(vault_failed) }
	mut stored := vault_read_owned(name) or { return error(vault_failed) }
	defer { subtle.secure_zero(mut stored) }
	if stored.len != 0 { return error(vault_failed) }
}
