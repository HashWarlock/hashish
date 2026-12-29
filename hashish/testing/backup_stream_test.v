module testing

import hashish.internal.model
import hashish.internal.roombackup
import json2
import os
import time

struct BatchEvents {
	sizes   chan int                    = chan int{cap: 160}
	writes  chan string                 = chan string{cap: 64}
	drops   chan string                 = chan string{cap: 16}
	meta    chan roombackup.CopyDetails = chan roombackup.CopyDetails{cap: 4}
	revoked chan bool                   = chan bool{cap: 1}
}

fn (e BatchEvents) uploads() !roombackup.Uploads {
	return roombackup.upload_service(roombackup.StreamTarget{
		access:   fn [e] (session string) !roombackup.StreamAccess {
			if session !in ['billing', 'returns'] || e.revoked.len > 0 { return error('denied') }
			return roombackup.StreamAccess{true, true, true, 'private', 'server', 'grant'}
		}
		open:     fn [e] (r roombackup.BatchRequest) !roombackup.BatchOpen {
			if r.slot.after == 3 {
				return roombackup.BatchOpen{ result: roombackup.BatchResult{ kind: 'exists', to: 5, device: r.access.device } }
			}
			return roombackup.BatchOpen{
				writer: roombackup.BatchWriter{
					push:    fn [e] (data []u8) ! {
						if data.len == 0 || data[0] != 37 || data.last() != 37 {
							return error('bad bytes')
						}
						e.sizes <- data.len
					}
					cancel:  fn [r, e] () ! { e.drops <- r.name }
					publish: fn [r, e] (guard roombackup.PublishGuard) !roombackup.BatchResult {
						if !guard() { return error('denied') }
						e.writes <- r.name
						return roombackup.BatchResult{ kind: 'created' }
					}
				}
			}
		}
		describe: fn [e] (info roombackup.CopyDetails, _ roombackup.StreamAccess, guard roombackup.PublishGuard) ! {
			if !guard() { return error('denied') }
			e.meta <- info
		}
	}, 60000)!
}

fn (e BatchEvents) received(name string) ! {
	if e.sizes.len != 3 || e.writes.len != 1 { return error('missing chunks or publication') }
	mut sizes := []int{}
	for _ in 0 .. 3 { sizes << <-e.sizes }
	value := <-e.writes
	assert sizes == [1048576, 1048576, 5]
	assert value == name
}

fn (e BatchEvents) dropped() ! {
	if e.drops.len != 1 { return error('missing cancellation') }
	name := <-e.drops
	assert name == 'billing'
}

fn must_skip() !BackupPiece {
	return error('unexpected read')
}

fn test_worker_batches_cross_the_authenticated_transport() ! {
	e := BatchEvents{}
	all := e.uploads()!
	defer { all.close() or {} }
	host := test_server(Options{})!
	defer { host.close() or {} }
	site := host.loopback(ListenerOptions{ large_segments: true, objects: [backup_object(all)] })!
	person := site.client('person', 'billing')!
	if _ := person.hold(backup_name, 1, backup_fingerprint(), json2.null) {
		assert false
	}
	outside := site.client('worker', 'catalog')!
	if _ := outside.hold(backup_name, 1, backup_fingerprint(), json2.null) {
		assert false
	}
	c := site.client('worker', 'billing')!
	if _ := c.hold(backup_name, 1, backup_fingerprint(), {
		'session': json2.Any('returns')
	}) {
		assert false
	}
	if _ := c.put_backup('returns', 0, 3, false, must_skip) {
		assert false
	}
	input := []u8{len: 2097157, init: 37}
	whole := fn [input] () !BackupPiece { return BackupPiece{ bytes: input, end: true } }
	copy_answer := c.put_backup('billing.0af30bcd', 0, 3, true, whole)!
	assert copy_answer.kind == 'created'
	assert e.sizes.len == 3
	e.received('billing.0af30bcd')!
	c.describe_backup('0af30bcd', '2026-12-01T16:40:00.000Z')!
	info := <-e.meta
	assert info.name == 'billing.0af30bcd' && info.from == 'server' && info.copy_of == 'billing'
	taken := c.put_backup('billing', 3, 5, false, must_skip)!
	assert taken.kind == 'exists' && taken.to == 5 && taken.device == 'server'
	if _ := c.put_backup('billing', 0, 3, false, must_skip) {
		assert false
	}
	e.dropped()!
	handle := c.hold(backup_name, 1, backup_fingerprint(), json2.null)!
	assert handle.permissions == [1, 2, 3, 4, 5]
	assert model.encode(handle.members[0]!) == 'true'
	assert handle.members[1]!.str() == 'server' && handle.members[2]!.str() == 'private'
	for bad in ['{"after":0,"to":3,"session":"returns"}', '{"after":0,"to":3,"device":"foreign"}',
		'{"after":"0","to":3}', '{"to":3}', '{"after":0,"to":0}', '{"after":1.5,"to":3}',
		'{"after":0,"to":2,"copy":"bad"}', '{"after":0,"to":2,"archive":"yes"}'] {
		if _ := handle.call(1, model.parse_json(bad)!) {
			assert false
		}
	}
	slot := json2.Any({
		'after': json2.Any(0)
		'to':    json2.Any(3)
	})
	open := handle.call(1, slot)!
	id := model.str_field(open.as_map(), 'upload')
	assert id != ''
	for name in ['billing', 'returns'] {
		other := site.client('worker', name)!
		stranger := other.hold(backup_name, 1, backup_fingerprint(), json2.null)!
		body := payload_record({
			'upload': Payload(id)
			'bytes':  Payload([u8(37)])
		})
		if _ := stranger.call_payload(3, body, backup_bytes) {
			assert false
		}
		if _ := stranger.call(4, {
			'upload': json2.Any(id)
		}) {
			assert false
		}
		if _ := stranger.call(5, {
			'upload': json2.Any(id)
		}) {
			assert false
		}
		stranger.release()!
		other.close()
	}
	if _ := handle.call(3, {
		'upload': json2.Any(id)
		'bytes':  json2.Any('plain')
	}) {
		assert false
	}
	if _ := handle.call_payload(3, payload_record({
		'upload': Payload(id)
		'bytes':  Payload('x')
	}), backup_bytes) {
		assert false
	}
	assert e.sizes.len == 0 && e.writes.len == 0 && e.drops.len == 0
	handle.release()!
	e.dropped()!
	if os.getenv('HASHISH_BACKUP_BENCH') == '1' {
		mut samples := []i64{}
		bench := site.client('worker', 'billing')!
		for i in 0 .. 33 {
			timer := time.new_stopwatch()
			answer := bench.put_backup('billing', 0, 3, false, whole)!
			elapsed := timer.elapsed().nanoseconds()
			assert answer.kind == 'created'
			e.received('billing')!
			if i >= 3 { samples << elapsed }
		}
		println(json2.encode({
			'worker_upload_ns': samples
		}))
		bench.close()
	}
	revoked := c.hold(backup_name, 1, backup_fingerprint(), json2.null)!
	active := revoked.call(1, slot)!
	e.revoked <- true
	if _ := revoked.call(4, {
		'upload': model.field(active.as_map(), 'upload')
	}) {
		assert false
	}
	e.dropped()!
	assert e.writes.len == 0
	println('Signed backup | 2097157 bytes over 3 calls, identity and handle checks, retry, release and revocation passed')
}
