module main

import crypto.sha256
import hashish.testing

// Synthetic test records only. These public bytes are not credentials.
// A real adapter calls its system keystore inside provision and load.
struct Fixtures {
mut:
	created map[string]bool
}

fn sample(id string) ![]u8 {
	return match id {
		'billing' { []u8{len: 32, init: 1} }
		'inventory' { []u8{len: 32, init: 2} }
		else { error('Unknown fixture') }
	}
}

fn setup() !testing.VaultUnderTest {
	mut fixtures := &Fixtures{}
	return testing.VaultUnderTest{
		vaults:    ['billing', 'inventory']!
		provision: fn [mut fixtures] (id string) !string {
			bytes := sample(id)!
			fixtures.created[id] = true
			return sha256.sum(bytes).hex()
		}
		load:      fn [mut fixtures] (id string, fingerprint string) ![]u8 {
			if id in fixtures.created {
				bytes := sample(id)!
				if sha256.sum(bytes).hex() == fingerprint { return bytes }
			}
			return testing.Refusal{ kind: .key_missing }
		}
		cleanup:   fn [mut fixtures] () ! { fixtures.created.clear() }
	}
}

fn main() {
	report := testing.vault_backend_cases('Sample vaults', setup)!
	println('Vaults   |  ${report.passed.len} checks passed.')
	println('Billing  |  Inventory cannot load the Billing record.')
}
