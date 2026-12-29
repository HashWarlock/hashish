module keystore

import crypto.subtle

// platform_get returns a newly allocated string on each successful
// lookup on all three systems. This is its sole owner. Wipe that copy
// before handing an independently owned byte array to the decoder.
fn vault_read_owned(name string) ![]u8 {
	item := platform_get(name)!
	if item.len == 0 { return []u8{} }
	mut bytes := unsafe { item.str.vbytes(item.len) }
	defer { subtle.secure_zero(mut bytes) }
	return bytes.clone()
}

// Each adapter consumes the explicit length synchronously. No retained
// string or command argument contains the generated hex characters.
fn vault_write_borrowed(name string, encoded []u8) ! {
	if encoded.len != 64 { return error(vault_failed) }
	data := unsafe { (&u8(encoded.data)).vstring_with_len(encoded.len) }
	platform_add_vault(name, data)!
}
