module keystore

import crypto.aes
import os
import rand

fn test_windows_credential_bounds() ! {
	for invalid in ['', 'account/0/1', 'x\x00y', 'X', 'x'.repeat(129)] {
		if _ := win_target(invalid) {
			assert false
		}
	}
	assert win_target('session-v1')! == 'org.hashwarlock.hashish.oauth/session-v1'
	assert win_parts(2494) == 0
	assert win_parts(2495) == 1
	assert win_parts(session_limit) == 26
	for root in [[]u8{}, []u8{len: header_size - 1}, []u8{len: header_size}] {
		if _ := win_length(root) {
			assert false
		}
	}
}

// Exercise only a fresh test credential. No access to the user's session.
fn test_windows_vault_round_trips_and_recovers_staged_updates() ! {
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	account := 'test-' + rand.uuid_v4()
	defer { platform_delete(account) or {} }
	target := win_target(account)!
	assert platform_get(account)! == ''
	for input in ['', 'x'.repeat(session_limit + 1)] {
		mut rejected := false
		platform_put(account, input) or { rejected = true }
		assert rejected
	}
	inline_limit := blob_limit - header_size - aes.gcm_tag_size
	for n in [1, inline_limit, inline_limit + 1, blob_limit, session_limit] {
		data := 'x'.repeat(n)
		platform_put(account, data)!
		assert platform_get(account)! == data
	}
	first := win_read(target)!
	data := '🌅'.repeat(session_limit / 4)
	platform_put(account, data)!
	second := win_read(target)!
	assert first[1] != second[1]
	assert first[key_start..nonce_start] != second[key_start..nonce_start]
	assert first[nonce_start..header_size] != second[nonce_start..header_size]
	assert win_read(win_part(target, first[1], 0))!.len == 0
	// A crash after staging a new part must not change the visible session.
	orphan := win_part(target, first[1], 0)
	win_write(orphan, [u8(7)])!
	assert platform_get(account)! == data
	active := win_part(target, second[1], 0)
	mut changed := win_read(active)!
	changed[0] ^= 1
	win_write(active, changed)!
	if _ := platform_get(account) {
		assert false, 'Accepted corrupt credential'
	}
	win_remove(active)!
	if _ := platform_get(account) {
		assert false, 'Accepted incomplete credential'
	}
	platform_put(account, 'restored')!
	assert platform_get(account)! == 'restored'
	platform_delete(account)!
	assert win_read(orphan)!.len == 0
	assert platform_get(account)! == ''
	platform_delete(account)!
}
