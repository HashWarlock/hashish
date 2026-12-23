module keystore

import hashish.internal.contracts

const session_account = 'session-v1'
const unavailable = 'OS credential store unavailable. Unlock your system keychain or configure the desktop Secret Service.'

// The current OS user's OAuth session has one fixed account. No file
// fallback, service or account can be selected by a caller or product.
pub struct SessionStore {}

pub fn (mut s SessionStore) put(data string) ! {
	if !contracts.session_size_allowed(u64(data.len), false) || data.contains('\x00') {
		return error('Invalid session credential')
	}
	platform_put(session_account, data) or { return error(unavailable) }
}

pub fn (_ SessionStore) get() !string {
	data := platform_get(session_account) or { return error(unavailable) }
	if data.len != 0 && (!contracts.session_size_allowed(u64(data.len), false) || data.contains('\x00')) {
		return error('Invalid session credential')
	}
	return data
}

pub fn (mut s SessionStore) erase() ! {
	platform_delete(session_account) or { return error(unavailable) }
}
