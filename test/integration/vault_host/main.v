module main

// Only generated test vaults in a new temporary directory. The caller
// sees case IDs, an opaque fingerprint and fixed outcomes. No key bytes
// leave the process except through the native platform adapter.
import crypto.sha256
import crypto.subtle
import hashish.internal.keystore
import hashish.testing
import os
import rand

@[heap]
struct TestVault {
	vault keystore.SystemVault
mut:
	keys map[string]string
}

fn (mut t TestVault) provision(id string) !string {
	fp := t.vault.provision(id)!
	t.keys[id] = fp
	return fp
}

fn (t &TestVault) load(id string, fp string) ![]u8 {
	return t.vault.load(id, fp) or {
		if err is keystore.VaultKeyMissing { return testing.Refusal{ kind: .key_missing } }
		return error('Backend unavailable')
	}
}

fn (t &TestVault) cleanup() ! {
	mut failed := false
	for id, fp in t.keys {
		t.vault.retire(id, fp) or { failed = true }
	}
	if failed { return error('Vault cleanup failed') }
}

fn setup() !testing.VaultUnderTest {
	mut host := &TestVault{ vault: keystore.system_vault(os.args[1], sha256.hexhash(rand.uuid_v4()))! }
	return testing.VaultUnderTest{
		vaults:    ['first', 'second']!
		provision: fn [mut host] (id string) !string { return host.provision(id)! }
		load:      fn [host] (id string, fp string) ![]u8 { return host.load(id, fp)! }
		cleanup:   fn [host] () ! { host.cleanup()! }
	}
}

fn missing(vault keystore.SystemVault, fp string, unavailable bool) ! {
	mut key := vault.load('same', fp) or {
		if (err is keystore.VaultKeyMissing) == unavailable { return error('Wrong refusal') }
		return
	}
	subtle.secure_zero(mut key)
	return error('Unexpected success')
}

fn run() !string {
	if os.args.len < 3 || os.getenv('HASHISH_TEST_KEYSTORE') != '1'
		|| os.file_name(os.args[1]) != 'Vault fixture' {
		return error('Test only')
	}
	if os.args[2] == 'invite' { return invite_round_trip()! }
	if os.args[2] == 'things' { return linked_fixture()! }
	if os.args[2] in ['switch', 'resume'] { return rotate_fixture(os.args[2] == 'switch')! }
	if os.args[2] == 'kit' {
		report := testing.vault_backend_cases('System vault', setup)!
		if report.skipped.len != 0 || report.failed.len != 0 { return error('Incomplete kit') }
		return report.passed.join(',')
	}
	if os.args.len !in [4, 5] { return error('Invalid request') }
	vault := keystore.system_vault(os.args[1], os.args[3])!
	if os.args[2] == 'provision' { return vault.provision('same')! }
	fp := os.args[4] or { return error('Fingerprint required') }
	match os.args[2] {
		'load' {
			mut key := vault.load('same', fp)!
			defer { subtle.secure_zero(mut key) }
			if key.len != 32 || sha256.sum(key).hex() != fp { return error('Unexpected key') }
		}
		'absent', 'offline' { missing(vault, fp, os.args[2] == 'offline')! }
		'retire' { vault.retire('same', fp)! }
		'wrong' {
			vault.retire('same', fp) or {
				if err is keystore.VaultKeyMissing { return 'ok' }
				return error('Wrong refusal')
			}
			return error('Unexpected retirement')
		}
		else { return error('Unknown request') }
	}
	return 'ok'
}

fn main() {
	reply := run() or {
		eprintln('Vault fixture failed')
		exit(1)
	}
	println(reply)
}
