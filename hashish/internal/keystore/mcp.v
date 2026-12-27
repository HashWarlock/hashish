module keystore

import crypto.rand

// One opaque product / user / peer binding per account. A new generation
// on every put prevents a replace-and-restore from reviving a session.
fn mcp_account(scope string) !string {
	if scope.len != 64 || !scope.bytes().all(it.is_digit() || (it >= 97 && it <= 102)) {
		return error(unavailable)
	}
	return 'mcp-http-v1-' + scope
}

fn bearer_token(token string) bool {
	if token.len < 1 || token.len > 2048 { return false }
	mut padding := false
	for i, b in token {
		if b == 61 {
			if i == 0 { return false }
			padding = true
		} else if padding || (!b.is_alnum() && b !in [45, 46, 95, 126, 43, 47]) {
			return false
		}
	}
	return true
}

pub fn store_mcp(scope string, token string) ! {
	account := mcp_account(scope)!
	if !bearer_token(token) { return error(unavailable) }
	generation := rand.bytes(16) or { return error(unavailable) }
	value := scope + '\n' + generation.hex() + '\n' + token
	platform_put(account, value) or { return error(unavailable) }
	saved := platform_get(account) or { return error(unavailable) }
	if saved != value { return error(unavailable) }
}

pub fn load_mcp(scope string) !(string, string) {
	account := mcp_account(scope)!
	value := platform_get(account) or { return error(unavailable) }
	if value.len < 99 || value.len > 2146 || !value.starts_with(scope + '\n') || value[97] != 10
		|| !value[65..97].bytes().all(it.is_hex_digit()) || !bearer_token(value[98..]) {
		return error(unavailable)
	}
	return value[98..], value[65..97]
}

pub fn erase_mcp(scope string) ! {
	account := mcp_account(scope)!
	platform_delete(account) or { return error(unavailable) }
	rest := platform_get(account) or { return error(unavailable) }
	if rest != '' { return error(unavailable) }
}
