module keystore

import hashish.internal.contracts
import json2

enum CredentialFault {
	none
	read_failed
	write_failed
	remove_failed
	unchanged
}

struct CredentialFixture {
	fault CredentialFault
mut:
	items map[string]string
}

fn (f CredentialFixture) read(account string) !string {
	if f.fault == .read_failed { return error('sensitive diagnostic') }
	return f.items[account]
}

fn (mut f CredentialFixture) write(account string, data string) ! {
	if f.fault == .write_failed { return error('sensitive diagnostic ' + data) }
	if f.fault != .unchanged { f.items[account] = data }
}

fn (mut f CredentialFixture) remove(account string) ! {
	if f.fault == .remove_failed { return error('sensitive diagnostic') }
	if f.fault != .unchanged { f.items.delete(account) }
}

fn fixture_integration_env(key string) string {
	return match key {
		'GITHUB_TOKEN' { 'primary-fixture' }
		'GH_TOKEN' { 'secondary-fixture' }
		'HASHSTACK_MONGODB_URI' { 'mongodb://127.0.0.1:27123' }
		'HASHSTACK_NEO4J_URI' { 'neo4j+s://example.invalid' }
		'HASHSTACK_NEO4J_USER' { 'operator' }
		'HASHSTACK_NEO4J_PASSWORD' { ' abc "é" ✓ ' }
		else { panic('Unexpected environment lookup') }
	}
}

fn no_integration_env(_ string) string {
	panic('Unexpected environment lookup')
}

fn test_integration_records_are_isolated_and_erase_is_idempotent() ! {
	mut vault := CredentialFixture{}
	vault.items[session_account] = 'untouched'
	for service in ['github', 'mongodb', 'neo4j'] {
		if _ := integration_with(service, vault) {
			assert false
		}
		manage_with(service, 'store', fixture_integration_env, mut vault)!
	}
	assert vault.items.len == 4
	assert integration_with('github', vault)! == {
		'GH_TOKEN': 'primary-fixture'
	}
	assert integration_with('mongodb', vault)! == {
		'HASHSTACK_MONGODB_URI': 'mongodb://127.0.0.1:27123'
	}
	assert integration_with('neo4j', vault)! == {
		'HASHSTACK_NEO4J_URI':      'neo4j+s://example.invalid'
		'HASHSTACK_NEO4J_USER':     'operator'
		'HASHSTACK_NEO4J_PASSWORD': ' abc "é" ✓ '
	}
	for service in ['github', 'mongodb', 'neo4j'] {
		manage_with(service, 'erase', no_integration_env, mut vault)!
		manage_with(service, 'erase', no_integration_env, mut vault)!
		if _ := integration_with(service, vault) {
			assert false
		}
	}
	assert vault.items == {
		session_account: 'untouched'
	}
}

fn test_integration_commands_deny_arbitrary_accounts_before_lookup() ! {
	mut vault := CredentialFixture{}
	for service in ['', 'GitHub', 'session', 'session-v1', 'github-v1', 'github/0', 'github\x00'] {
		if _ := integration_with(service, vault) {
			assert false
		}
		for action in ['store', 'erase'] {
			mut rejected := false
			manage_with(service, action, no_integration_env, mut vault) or {
				assert err.msg() == invalid_service
				rejected = true
			}
			assert rejected
		}
	}
	for action in ['', 'get', 'show', 'STORE', 'erase '] {
		mut rejected := false
		manage_with('github', action, no_integration_env, mut vault) or {
			assert err.msg() == invalid_service
			rejected = true
		}
		assert rejected
	}
	for service in ['github', 'mongodb', 'neo4j'] {
		assert !contracts.credential_account(service, session_account)
	}
	assert !contracts.credential_account('mongodb', 'github-v1')
	assert vault.items.len == 0
}

fn test_integration_import_validates_before_writing() ! {
	mut vault := CredentialFixture{}
	manage_with('github', 'store', fn (key string) string {
		return if key == 'GH_TOKEN' { 'fallback' } else { '' }
	}, mut vault)!
	assert integration_with('github', vault)! == {
		'GH_TOKEN': 'fallback'
	}
	for invalid in [' ', 'two words', 'é', 'x'.repeat(4001)] {
		mut rejected := false
		manage_with('github', 'store', fn [invalid] (key string) string {
			return if key == 'GITHUB_TOKEN' { invalid } else { 'ignored' }
		}, mut vault) or {
			assert err.msg() == invalid_credential
			rejected = true
		}
		assert rejected
	}
	assert integration_with('github', vault)! == {
		'GH_TOKEN': 'fallback'
	}
	assert credential_value('GH_TOKEN', 'X'.repeat(4000))
	manage_with('neo4j', 'store', fixture_integration_env, mut vault)!
	record := vault.items['neo4j-v1']
	for invalid in ['', ' ', '\u00a0\ufeff', 'x\x00y', 'x\ny', 'x\ry', 'x\ty', 'x\u0085', 'x\u2028',
		'x\u2029', [u8(0xff)].bytestr(), 'x'.repeat(65536)] {
		mut rejected := false
		manage_with('neo4j', 'store', fn [invalid] (key string) string {
			return if key == 'HASHSTACK_NEO4J_PASSWORD' {
				invalid
			} else {
				fixture_integration_env(key)
			}
		}, mut vault) or {
			assert err.msg() == invalid_credential
			rejected = true
		}
		assert rejected
		assert vault.items['neo4j-v1'] == record
	}
}

fn test_integration_records_reject_invalid_or_unexpected_data() ! {
	mut vault := CredentialFixture{}
	for raw in ['{', '[]', 'null', '{}', '{"token":"secret"}', '{"GH_TOKEN":4}',
		'{"GH_TOKEN":"a","GH_TOKEN":"b"}', '{"GH_TOKEN":"x","EXTRA":"secret"}', '{"GH_TOKEN":"a b"}',
		'{"GH_TOKEN":null}', '{"GH_TOKEN":"x"}junk', json2.encode({
			'GH_TOKEN': 'x'.repeat(4001)
		}), 'x'.repeat(65537)] {
		vault.items['github-v1'] = raw
		mut rejected := false
		integration_with('github', vault) or {
			assert err.msg() == invalid_credential
			rejected = true
		}
		assert rejected
	}
	manage_with('neo4j', 'store', fixture_integration_env, mut vault)!
	vault.items['mongodb-v1'] = vault.items['neo4j-v1']
	if _ := integration_with('mongodb', vault) {
		assert false
	}
	vault.items['neo4j-v1'] = '{"HASHSTACK_NEO4J_USER":"operator"}'
	if _ := integration_with('neo4j', vault) {
		assert false
	}
}

fn test_integration_store_and_erase_require_confirmation_and_hide_diagnostics() ! {
	for action in ['store', 'erase'] {
		failure := if action == 'store' {
			CredentialFault.write_failed
		} else {
			CredentialFault.remove_failed
		}
		for fault in [CredentialFault.unchanged, .read_failed, failure] {
			mut vault := CredentialFixture{ fault: fault }
			vault.items['github-v1'] = '{"GH_TOKEN":"previous"}'
			mut rejected := false
			manage_with('github', action, fixture_integration_env, mut vault) or {
				assert err.msg() == if fault == .unchanged {
					confirmation_failed
				} else {
					unavailable
				}
				rejected = true
			}
			assert rejected
		}
	}
	vault := CredentialFixture{ fault: .read_failed }
	integration_with('github', vault) or {
		assert err.msg() == unavailable
		return
	}
	assert false
}

fn test_integration_limit_counts_the_encoded_record_in_bytes() ! {
	spec := credential_spec('mongodb')!
	header := '{"HASHSTACK_MONGODB_URI":""}'
	uri := 'x'.repeat(65536 - header.len)
	raw := spec.encode({
		'HASHSTACK_MONGODB_URI': uri
	})!
	assert raw.len == 65536
	assert spec.decode(raw)!['HASHSTACK_MONGODB_URI'] == uri
	for extra in ['x', '✓', '"'] {
		if _ := spec.encode({
			'HASHSTACK_MONGODB_URI': uri + extra
		}) {
			assert false
		}
	}
}

fn test_workspace_backup_key_is_dedicated_and_loaded_only_from_the_vault() ! {
	mut vault := CredentialFixture{}
	key := 'ca'.repeat(32)
	lookup := fn [key] (name string) string {
		assert name == 'HASHISH_VROOM_BACKUP_KEY'
		return key
	}
	manage_with('vroom-backup', 'store', lookup, mut vault)!
	assert vault.items.keys() == ['vroom-backup-v1']
	assert integration_with('vroom-backup', vault)!['HASHISH_VROOM_BACKUP_KEY']! == key
	for bad in ['', 'a'.repeat(63), 'A'.repeat(64), 'g'.repeat(64), '0'.repeat(65)] {
		if _ := credential_spec('vroom-backup')!.encode({'HASHISH_VROOM_BACKUP_KEY': bad}) {
			assert false
		}
	}
	manage_with('vroom-backup', 'erase', lookup, mut vault)!
	if _ := integration_with('vroom-backup', vault) { assert false }
}

fn test_radius_import_is_separate_and_rejects_unsafe_fields() ! {
	mut vault := CredentialFixture{}
	values := {
		'HASHISH_RADIUS_GATEWAY':   'https://backup.invalid:8443'
		'HASHISH_RADIUS_SERVER_ID': 'test-server_2'
		'HASHISH_RADIUS_TOKEN':     'fixture.token'
	}
	lookup := fn [values] (name string) string { return values[name] }
	manage_with('vroom-radius', 'store', lookup, mut vault)!
	assert vault.items.keys() == ['vroom-radius-v1']
	assert integration_with('vroom-radius', vault)! == values
	for field, bad in {
		'HASHISH_RADIUS_GATEWAY':   ['http://backup.invalid','https://backup.invalid/','https://a@b']
		'HASHISH_RADIUS_SERVER_ID': ['../other', 'a?b', '']
		'HASHISH_RADIUS_TOKEN':     ['x\r\ny', 'token extra', 'a'.repeat(4097)]
	} {
		for value in bad {
			mut invalid := values.clone()
			invalid[field] = value
			if _ := credential_spec('vroom-radius')!.encode(invalid) { assert false }
		}
	}
	manage_with('vroom-radius', 'erase', lookup, mut vault)!
	if _ := integration_with('vroom-radius', vault) { assert false }
}
