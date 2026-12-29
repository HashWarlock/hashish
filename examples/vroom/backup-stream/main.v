module main

import hashish.testing

fn grant(session string) string {
	return if session == 'billing' { 'grant-1' } else { '' }
}

fn main() {
	host := testing.test_server(testing.Options{})!
	defer { host.close() or { panic(err) } }
	store := host.test_backups(grant)!
	site := host.loopback(testing.ListenerOptions{ objects: [store.object()], large_segments: true })!
	read := fn () !testing.BackupPiece {
		return testing.BackupPiece{ bytes: 'Review approved'.bytes(), end: true }
	}
	other := site.client('worker', 'inventory')!
	if _ := other.put_backup('billing', 0, 1, false, read) { panic('Unexpected access') }
	println('Inventory |  Access denied.')
	worker := site.client('worker', 'billing')!
	receipt := worker.put_backup('billing', 0, 1, false, read)!
	if receipt.kind != 'created' { panic('Expected a new slot') }
	println('Billing   |  Review saved.')
	host.crash()!
	next := host.restart()!
	defer { next.close() or { panic(err) } }
	recovered := store.reopen(next, grant)!
	println('Recovery  |  ' + recovered.read('billing', '', 0)!.bytestr())
	link := next.loopback(testing.ListenerOptions{ objects: [recovered.object()], large_segments: true })!
	retry := link.client('worker', 'billing')!
	taken := retry.put_backup('billing', 0, 1, false, fn () !testing.BackupPiece {
		return error('Unexpected body request')
	})!
	if taken.kind != 'exists' || taken.to != 1 { panic('Expected the original slot') }
	println('Retry     |  Already saved. No bytes sent.')
}
