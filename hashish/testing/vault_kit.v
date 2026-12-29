module testing

import crypto.sha256
import crypto.subtle
import hashish.internal.contracts

// Use two distinct, empty test vaults. load must return a caller-owned
// buffer. The kit overwrites every returned buffer, even on mismatch.
pub struct VaultUnderTest {
pub:
	vaults    [2]string
	provision fn (string) !string       @[required]
	load      fn (string, string) ![]u8 @[required]
	cleanup   Cleanup = no_cleanup
}

pub fn vault_backend_cases(name string, setup fn () !VaultUnderTest) !CaseReport {
	return run_cases[VaultUnderTest](name, ['fingerprint', 'provision', 'reload', 'unprovisioned',
		'mismatch', 'isolation'], setup, vault_case)
}

fn clear_key(mut key []u8) {
	subtle.secure_zero(mut key)
}

fn (v VaultUnderTest) matches(id string, fingerprint string) !bool {
	mut key := v.load(id, fingerprint)!
	defer { clear_key(mut key) }
	return contracts.kit_key(key.len, key.len == 32 && sha256.sum(key).hex() == fingerprint)
}

fn (v VaultUnderTest) missing(id string, fingerprint string) bool {
	mut key := v.load(id, fingerprint) or {
		return contracts.kit_absent(true, err is Refusal, err is Refusal && err.kind == .key_missing)
	}
	clear_key(mut key)
	return contracts.kit_absent(false, false, false)
}

fn vault_case(v VaultUnderTest, id string) !Verdict {
	first, second := v.vaults[0], v.vaults[1]
	if first == '' || second == '' || first == second { return .failed }
	if id == 'unprovisioned' {
		absent := '0'.repeat(64)
		return verdict(v.missing(second, absent) && v.missing(second, absent))
	}
	fp := v.provision(first)!
	match id {
		'fingerprint' {
			return verdict(fp.len == 64 && fp.bytes().all(it.is_digit() || (it >= `a` && it <= `f`)))
		}
		'provision' { return verdict(v.provision(first)! == fp) }
		'reload' { return verdict(v.matches(first, fp)! && v.matches(first, fp)!) }
		'mismatch' { return verdict(v.missing(first, 'f'.repeat(64))) }
		'isolation' { return verdict(v.provision(second)! != fp && v.missing(second, fp)) }
		else { return .failed }
	}
}
