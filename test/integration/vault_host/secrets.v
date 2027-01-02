module main

import hashish.internal.keystore
import hashish.internal.roomsecrets
import os

// Split at the exact publication point. Only opaque handles cross
// processes. The operating system, not the runner, retains the keys.
fn rotate_fixture(start bool) !string {
	if os.args.len != (if start { 4 } else { 6 }) { return error('Invalid test run') }
	principal := 'sha256:' + os.args[3]
	product := 'synthetic-rotation'
	root := os.args[1]
	host := roomsecrets.host(root, product, principal, fn (_ string, _ string) i64 { return 1 })!
	if start {
		first := host.initialize()!
		token := host.put('product', []u8{len: 65536, init: u8(index % 251)})!
		candidate := host.prepare(first.primary)!
		host.switch_vault(first.primary, candidate.target)!
		return token + '.' + candidate.target
	}
	at := host.position()!
	if at.kind != 'transferring' || at.primary != os.args[5] { return error('Missing cutover') }
	vault := keystore.system_vault(root, roomsecrets.scope_for(product, principal)!)!
	old := vault.provision(at.source)!
	next := vault.provision(at.primary)!
	defer {
		vault.retire(at.source, old) or { panic('Source cleanup failed') }
		vault.retire(at.primary, next) or { panic('Destination cleanup failed') }
	}
	token := os.args[4]
	host.with_secret('product', token, check_fixture_bytes)!
	host.finish(at.primary)!
	if host.position()!.kind != 'idle' { return error('Rotation incomplete') }
	host.with_secret('product', token, check_fixture_bytes)!
	host.replace('product', token, [u8(7)])!
	host.with_secret('product', token, fn (value []u8) ! {
		if value != [u8(7)] { return error('Wrong replacement') }
	})!
	host.remove('product', token)!
	if host.saved_things()!.len != 0 { return error('Item left behind') }
	return 'ok'
}

fn check_fixture_bytes(value []u8) ! {
	if value.len != 65536 { return error('Wrong length') }
	for i, b in value {
		if b != u8(i % 251) { return error('Wrong test data') }
	}
}
