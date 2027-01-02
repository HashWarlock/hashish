module keystore

// Store adopted provider grants only in the native keychain. The host
// supplies a digest of the authorized identity, flow and destination.
// Account names are independent of the integration and login slots.
import crypto.rand as secure
import crypto.sha256
import crypto.subtle

fn sign_in_account(scope string, token string) !string {
	if !service_token(scope) || !service_token(token) { return error(unavailable) }
	return 'signin-v1-' + sha256.hexhash(scope + '.' + token)
}

pub fn put_sign_in(scope string, data []u8) !string {
	if data.len < 1 || data.len > 65536 || 0 in data { return error(unavailable) }
	token := secure.bytes(32)!.hex()
	key := sign_in_account(scope, token)!
	put_sign_in_bytes(key, data) or { return error(unavailable) }
	mut confirmed := false
	defer { if !confirmed { platform_delete(key) or {} } }
	mut stored := vault_read_owned(key) or { return error(unavailable) }
	defer { subtle.secure_zero(mut stored) }
	if stored != data { return error(unavailable) }
	confirmed = true
	return token
}

pub fn get_sign_in(scope string, token string) ![]u8 {
	key := sign_in_account(scope, token)!
	mut data := vault_read_owned(key) or { return error(unavailable) }
	if data.len < 1 || data.len > 65536 || 0 in data {
		subtle.secure_zero(mut data)
		return error(unavailable)
	}
	return data
}

pub fn erase_sign_in(scope string, token string) ! {
	key := sign_in_account(scope, token)!
	platform_delete(key) or { return error(unavailable) }
	mut data := vault_read_owned(key) or { return error(unavailable) }
	defer { subtle.secure_zero(mut data) }
	if data.len != 0 { return error(unavailable) }
}
