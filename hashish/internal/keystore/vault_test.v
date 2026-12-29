module keystore

import crypto.sha256
import crypto.subtle
import hashish.internal.contracts
import json2
import os
import rand

struct VaultReplay {
	revision string
	results  []VaultCallback
	records  []VaultRecord
}

struct VaultCallback {
	name   string
	stored int
	writes int
}

struct VaultRecord {
	kind      string
	first     string
	provision string
	writes    int
}

fn vault_replay() !VaultReplay {
	data := json2.decode[VaultReplay]($embed_file('testdata/pi-vault.json').to_string(), strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.records.len == 11
	assert data.results.map(it.stored) == [1, 1, 1, 0, 1, 2, 1]
	assert data.results.all(it.stored == it.writes)
	return data
}

fn synthetic_record(kind string) !string {
	return match kind {
		'missing' { '' }
		'valid' { 'ab'.repeat(32) }
		'zero' { '00'.repeat(32) }
		'short' { 'a'.repeat(63) }
		'long' { '0'.repeat(65) }
		'uppercase' { 'A'.repeat(64) }
		'invalid' { '0'.repeat(63) + 'g' }
		'prefix' { '0x' + 'f'.repeat(62) }
		'newline' { '0'.repeat(63) + '\n' }
		'space' { ' '.repeat(64) }
		'nul' { '0'.repeat(63) + '\x00' }
		else { return error('Unknown test record') }
	}
}

fn test_vault_reader_matches_pinned_record_decisions_without_system_access() ! {
	for row in vault_replay()!.records {
		raw := synthetic_record(row.kind)!
		for provision in [false, true] {
			step, mut key := decode_vault_record(raw.bytes(), provision) or {
				assert row.first == 'vault-failed' && row.provision == 'vault-failed'
				assert row.writes == 0
				continue
			}
			defer { subtle.secure_zero(mut key) }
			assert row.first == 'key-missing' && row.provision == 'registered'
			if provision {
				assert int(step == 2) == row.writes
			} else {
				assert contracts.vault_use(step, key.len, true, false, false) == 1
			}
			if step == 3 {
				assert key.len == 32 && key.hex() == raw
			} else {
				assert step == if provision { 2 } else { 1 }
				assert key.len == 0 && raw == ''
			}
		}
	}
}

fn test_vault_identity_prevents_cross_scope_and_noncanonical_input() ! {
	root := os.real_path(os.temp_dir())
	for scope in ['', '0'.repeat(63), 'a'.repeat(65), 'A'.repeat(64), 'session-v1'] {
		if _ := system_vault(root, scope) { assert false }
	}
	if _ := system_vault('.', 'a'.repeat(64)) { assert false }
	if _ := system_vault(root + '\x00extra', 'b'.repeat(64)) { assert false }
	first := system_vault(root, 'b'.repeat(64))!
	second := system_vault(root, 'c'.repeat(64))!
	for id in ['', '.', '..', 'a/b', 'a\\b', 'a\x00b', 'a'.repeat(129), 'é'] {
		if _ := first.account(id) { assert false }
	}
	name := first.account('session-v1')!
	assert name != session_account && name.starts_with('vault-v1-') && name.len == 73
	assert name != second.account('session-v1')! && name != first.account('session-v2')!
	assert first.account('A_0-'.repeat(32))!.len == name.len
}

fn replay_native_record(vault SystemVault, row VaultRecord) ! {
	name := vault.account(row.kind)!
	assert platform_get(name)! == ''
	defer { platform_delete(name) or {} }
	raw := synthetic_record(row.kind)!
	if raw != '' { platform_put(name, raw)! }
	mut seen := ''
	mut key := vault.load(row.kind, 'f'.repeat(64)) or {
		seen = if err is VaultKeyMissing { 'key-missing' } else { 'vault-failed' }
		[]u8{}
	}
	subtle.secure_zero(mut key)
	assert seen == row.first
	assert platform_get(name)! == raw
	fp := vault.provision(row.kind) or {
		assert err !is VaultKeyMissing && row.provision == 'vault-failed'
		assert platform_get(name)! == raw && row.writes == 0
		return
	}
	assert row.provision == 'registered'
	assert vault.provision(row.kind)! == fp
	if row.writes == 0 { assert platform_get(name)! == raw }
	mut checked := vault.load(row.kind, fp)!
	assert checked.len == 32 && sha256.sum(checked).hex() == fp
	subtle.secure_zero(mut checked)
	vault.retire(row.kind, fp)!
	assert platform_get(name)! == ''
}

// Opt in only on the disposable platform test account.
fn test_pinned_vault_records_with_native_corruption_and_reload() ! {
	if os.getenv('HASHISH_TEST_KEYSTORE') != '1' { return }
	root := os.join_path(os.temp_dir(), 'vault-test-' + rand.uuid_v4())
	os.mkdir(root)!
	defer { os.rmdir(root) or {} }
	vault := system_vault(root, sha256.hexhash(rand.uuid_v4()))!
	for row in vault_replay()!.records { replay_native_record(vault, row)! }
	assert os.ls(root)!.len == 0
	println('Matched 11 native vault record cases')
}
