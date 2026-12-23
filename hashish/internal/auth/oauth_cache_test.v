module auth

import json2
import os
import rand
import time

// Every operation uses an injected vault, synthetic provider and private
// temporary home. No test needs a desktop login or a platform account.
enum VaultFault {
	ok
	unavailable
	reject_write
	readback_error
	readback_mismatch
	reject_erase
	ignore_erase
}

struct FixtureVault {
	fault VaultFault
mut:
	value  string
	writes int
	erases int
}

fn (v FixtureVault) get() !string {
	if v.fault == .unavailable || (v.fault == .readback_error && v.writes > 0) {
		return error('Fixture vault unavailable')
	}
	if v.fault == .readback_mismatch && v.writes > 0 { return 'wrong record' }
	return v.value
}

fn (mut v FixtureVault) put(data string) ! {
	v.writes++
	if v.fault in [.unavailable, .reject_write] { return error('Fixture write failed') }
	v.value = data
}

fn (mut v FixtureVault) erase() ! {
	v.erases++
	if v.fault in [.unavailable, .reject_erase] { return error('Fixture erase failed') }
	if v.fault != .ignore_erase { v.value = '' }
}

fn fixture_home() !string {
	home := os.join_path(os.temp_dir(), 'hashish-vault-' + rand.uuid_v4())
	os.mkdir(home, mode: 0o700)!
	return home
}

fn fixture_session(token string) OAuthSession {
	return OAuthSession{'https://id.example', 'demo', 'member', time.now().unix() + 3600, token}
}

fn fixture_client() !OAuthClient {
	base := new_oauth_client('https://id.example', 'demo', '')!
	return OAuthClient{
		...base
		request: fn (request OAuthRequest) !OAuthResponse {
			match request.url {
				'https://id.example/.well-known/openid-configuration' {
					assert request.bearer == ''
					return OAuthResponse{200, {
						'issuer': json2.Any('https://id.example')
						'device_authorization_endpoint': 'https://id.example/device'
						'token_endpoint': 'https://id.example/token'
						'userinfo_endpoint': 'https://id.example/profile'
					}}
				}
				'https://id.example/profile' {
					if request.bearer !in ['legacy-fixture', 'vault-fixture'] {
						return OAuthResponse{401, {}}
					}
					return OAuthResponse{200, {'sub': json2.Any('member')}}
				}
				else { return error('Unexpected fixture endpoint') }
			}
		}
	}
}

fn seed_legacy(home string, raw string) !string {
	dir := os.join_path(home, '.hashstack-auth')
	os.mkdir_all(dir, mode: 0o700)!
	path := os.join_path(dir, 'session')
	// Historical Windows versions persisted a DPAPI envelope. Only
	// encrypt a test fixture in memory, with a disposable destination.
	$if windows {
		os.write_file(path, oauth_dpapi(raw, false)!)!
	} $else {
		os.write_file(path, raw)!
		os.chmod(path, 0o600)!
	}
	return path
}

fn test_verified_legacy_session_migrates_once_and_logout_cannot_restore_it() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	client := fixture_client()!
	mut vault := FixtureVault{}
	if _ := client.identity_with(home, mut vault) { assert false }
	assert os.ls(home)!.len == 0
	data := json2.encode(fixture_session('legacy-fixture'))
	path := seed_legacy(home, data)!
	assert legacy_session(home)! == data
	expected := Identity{'https://id.example', 'member'}
	assert client.identity_with(home, mut vault)! == expected
	assert vault.value == data && vault.writes == 1 && !os.exists(path)
	assert client.identity_with(home, mut vault)! == expected
	assert vault.writes == 1
	seed_legacy(home, data)!
	logout_with(home, mut vault)!
	assert vault.value == '' && vault.erases == 1 && !os.exists(path)
	if _ := client.identity_with(home, mut vault) { assert false }
	logout_with(home, mut vault)!
	assert vault.erases == 2 && vault.writes == 1
}

fn test_verified_vault_takes_precedence_and_retires_even_a_stale_legacy_file() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	client := fixture_client()!
	path := seed_legacy(home, 'malformed old data')!
	data := json2.encode(fixture_session('vault-fixture'))
	mut vault := FixtureVault{ value: data }
	assert client.identity_with(home, mut vault)! == Identity{'https://id.example', 'member'}
	assert vault.writes == 0 && vault.value == data
	assert !os.exists(path)
}

fn test_unavailable_or_unverified_vault_never_falls_back_or_retires_a_valid_session() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	client := fixture_client()!
	data := json2.encode(fixture_session('legacy-fixture'))
	for fault in [VaultFault.unavailable, .reject_write, .readback_error, .readback_mismatch] {
		mut vault := FixtureVault{ fault: fault }
		if _ := save_session(home, data, mut vault) { assert false }
		assert os.ls(home)!.len == 0
	}
	path := seed_legacy(home, data)!
	original := os.read_file(path)!
	for fault in [VaultFault.unavailable, .reject_write, .readback_error, .readback_mismatch] {
		mut vault := FixtureVault{ fault: fault }
		if _ := client.identity_with(home, mut vault) {
			assert false, fault.str()
		} else {
			assert !err.msg().contains('legacy-fixture')
		}
		assert vault.writes == if fault == .unavailable { 0 } else { 1 }
		assert os.read_file(path)! == original
	}
}

fn test_bad_sessions_are_never_imported_or_replaced_by_legacy_credentials() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	client := fixture_client()!
	valid := fixture_session('legacy-fixture')
	for invalid in ['{', '{}', 'x'.repeat(65537), json2.encode(OAuthSession{ ...valid, expires: 1 }),
		json2.encode(OAuthSession{ ...valid, issuer: 'https://another.example' }),
		json2.encode(OAuthSession{ ...valid, client_id: 'other' }),
		json2.encode(OAuthSession{ ...valid, subject: 'other' }),
		json2.encode(fixture_session('revoked-fixture'))] {
		path := seed_legacy(home, invalid)!
		mut empty := FixtureVault{}
		if _ := client.identity_with(home, mut empty) { assert false }
		assert empty.writes == 0 && os.exists(path)
		seed_legacy(home, json2.encode(valid))!
		mut saved := FixtureVault{ value: invalid }
		if _ := client.identity_with(home, mut saved) {
			assert false
		} else {
			assert err.msg() == oauth_sign_in
		}
		assert saved.writes == 0 && saved.value == invalid && os.exists(path)
	}
}

fn test_logout_rejects_failed_or_ignored_deletion_but_still_retires_legacy() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	for fault in [VaultFault.unavailable, .reject_erase, .ignore_erase] {
		path := seed_legacy(home, 'old fixture')!
		mut vault := FixtureVault{ fault: fault, value: 'current fixture' }
		if _ := logout_with(home, mut vault) { assert false, fault.str() }
		assert vault.erases == 1 && vault.value != '' && !os.exists(path)
	}
}

fn unsafe_legacy(home string) ! {
	mut vault := FixtureVault{ value: 'fixture' }
	if _ := legacy_session(home) { assert false }
	if _ := save_session(home, 'replacement', mut vault) { assert false }
	assert vault.writes == 0 && vault.value == 'fixture'
	if _ := logout_with(home, mut vault) {
		assert false
	} else {
		assert err.msg() == oauth_cache_error
	}
	assert vault.value == '' && vault.erases == 1
}

fn test_legacy_metadata_guards_links_permissions_and_target_types() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	unsafe_legacy(os.join_path(home, 'missing'))!
	dir := os.join_path(home, '.hashstack-auth')
	path := seed_legacy(home, 'old fixture')!
	original := os.read_file(path)!
	other := os.join_path(home, 'other')
	os.link(path, other)!
	unsafe_legacy(home)!
	assert os.read_file(path)! == original
	os.rm(other)!
	$if !windows {
		for file in [path, dir, home] {
			os.chmod(file, if file == home { 0o722 } else if file == dir { 0o755 } else { 0o644 })!
			unsafe_legacy(home)!
			os.chmod(file, if file == path { 0o600 } else { 0o700 })!
			assert os.read_file(path)! == original
		}
		os.rename(path, other)!
		os.symlink(other, path)!
		unsafe_legacy(home)!
		assert os.read_file(other)! == original
		os.rm(path)!
		os.rmdir(dir)!
		os.symlink(home, dir)!
		unsafe_legacy(home)!
		os.rm(dir)!
		os.mkdir(dir, mode: 0o700)!
	} $else {
		os.rm(path)!
	}
	os.mkdir(path, mode: 0o700)!
	unsafe_legacy(home)!
	assert os.is_dir(path)
}

fn test_legacy_storage_size_and_encoding_guards() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	path := seed_legacy(home, 'old fixture')!
	for invalid in ['', 'x'.repeat(131073)] {
		os.write_file(path, invalid)!
		if _ := legacy_session(home) { assert false }
	}
	$if windows {
		os.write_file(path, 'plaintext')!
		if _ := legacy_session(home) { assert false }
	}
}

fn test_slow_verification_cannot_undo_logout_or_replace_a_newer_login() ! {
	home := fixture_home()!
	defer { os.rmdir_all(home) or {} }
	old := json2.encode(fixture_session('legacy-fixture'))
	fresh := json2.encode(fixture_session('vault-fixture'))
	seed_legacy(home, old)!
	mut vault := FixtureVault{}
	logout_with(home, mut vault)!
	if _ := finish_verification(home, '', old, mut vault) { assert false }
	assert vault.value == '' && vault.writes == 0
	seed_legacy(home, old)!
	save_session(home, fresh, mut vault)!
	if _ := finish_verification(home, '', old, mut vault) { assert false }
	if _ := finish_verification(home, old, old, mut vault) { assert false }
	assert vault.value == fresh && vault.writes == 1
	// A peer already migrated the exact same credential.
	finish_verification(home, '', fresh, mut vault)!
	assert vault.writes == 1
	logout_with(home, mut vault)!
	path := seed_legacy(home, fresh)!
	if _ := finish_verification(home, '', old, mut vault) { assert false }
	assert vault.value == '' && os.exists(path)
}
