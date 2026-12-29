module roombackup

import hashish.internal.contracts
import json2
import sync
import time

struct Outcome {
	label  string
	result string
}

struct Record {
	name    string
	after   i64
	to      i64
	device  string
	archive bool
mut:
	sizes []int
	data  []int
}

struct PiTransfers {
	revision string
	cases    []string
	rows     []Outcome
	out      []Record
	metadata []CopyDetails
	aborted  int
}

@[heap]
struct Journal {
mut:
	mu       &sync.Mutex  = sync.new_mutex()
	grant    StreamAccess = StreamAccess{true, true, true, 'one', 'fixture', '1'}
	out      []Record
	metadata []CopyDetails
	aborted  int
}

fn (mut j Journal) change(enabled bool, exists bool, name string) {
	j.mu.lock()
	defer { j.mu.unlock() }
	j.grant = StreamAccess{ ...j.grant, enabled: enabled, exists: exists, target: name }
}

fn (mut j Journal) target() StreamTarget {
	return StreamTarget{
		access:   fn [mut j] (_ string) !StreamAccess {
			j.mu.lock()
			defer { j.mu.unlock() }
			if j.grant.target == 'down' { return error('unreachable') }
			if j.grant.target == 'invalid' { return error('invalid_target') }
			return j.grant
		}
		describe: fn [mut j] (info CopyDetails, _ StreamAccess, guard PublishGuard) ! {
			if !guard() { return error('paused') }
			j.metadata << info
		}
		open:     fn [mut j] (r BatchRequest) !BatchOpen {
			mut head := i64(0)
			for item in j.out {
				if item.name != r.name { continue }
				if r.slot.after == item.after {
					return BatchOpen{ result: BatchResult{ kind: 'exists', to: item.to, device: item.device } }
				}
				head = item.to
			}
			if head != r.slot.after {
				return BatchOpen{ result: BatchResult{ kind: 'not_head', head: head } }
			}
			mut item := &Record{ name: r.name, after: r.slot.after, to: r.slot.to, device: r.access.device, archive: r.slot.archive }
			return BatchOpen{
				writer: BatchWriter{
					push:    fn [mut item] (bytes []u8) ! {
						item.sizes << bytes.len
						if bytes.len < 15 { item.data << bytes.map(int(it)) }
					}
					publish: fn [mut j, item] (guard PublishGuard) !BatchResult {
						if !guard() { return error('paused') }
						j.out << *item
						return BatchResult{ kind: 'created' }
					}
					cancel:  fn [mut j] () ! { j.aborted++ }
				}
			}
		}
	}
}

fn begun(all Uploads, slot BatchSlot) string {
	start := all.begin('s1', slot) or { return err.msg() }
	if result := start.result { return result.kind }
	return 'upload'
}

fn finished(all Uploads, id string) string {
	result := all.finish('s1', id) or { return err.msg() }
	return result.kind
}

fn pushed(all Uploads, session string, id string, bytes []u8) string {
	all.append(session, id, bytes) or { return err.msg() }
	return 'ok'
}

fn pieces() BatchSource {
	mut left := 2 * chunk_bytes + 5
	return fn [mut left] () !BodyPiece {
		count := if left < chunk_bytes / 3 { left } else { chunk_bytes / 3 }
		left -= count
		return BodyPiece{[]u8{len: count, init: 37}, left == 0}
	}
}

fn never_read() !BodyPiece {
	return error('unexpected read')
}

fn test_pinned_worker_and_server_stream_outcomes() ! {
	pi := json2.decode[PiTransfers]($embed_file('testdata/pi-backup-stream.json').to_string(),
		strict: true
	)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.cases.len == 5
	mut j := &Journal{}
	all := upload_service(j.target(), 60000)!
	defer { all.close() or {} }
	mut rows := []Outcome{}
	first := BatchSlot{ to: 3 }
	slot := all.begin('s1', first)!
	all.append('s1', slot.upload, [u8(1), 2])!
	all.append('s1', slot.upload, [u8(3)])!
	rows << Outcome{'create', finished(all, slot.upload)}
	rows << Outcome{'exists', begun(all, first)}
	rows << Outcome{'gap', begun(all, BatchSlot{ after: 7, to: 9 })}
	second := BatchSlot{ after: 3, to: 5 }
	prior := all.begin('s1', second)!
	rows << Outcome{'other', pushed(all, 's2', prior.upload, [u8(5)])}
	all.append('s1', prior.upload, [u8(6)])!
	replacement := all.begin('s1', BatchSlot{ ...second, archive: true })!
	rows << Outcome{'retired', finished(all, prior.upload)}
	all.abort('s1', prior.upload)!
	all.append('s1', replacement.upload, [u8(9)])!
	rows << Outcome{'archive', finished(all, replacement.upload)}
	copied := all.begin('s1', BatchSlot{ ...first, copy: '7f3a2c1e' })!
	all.append('s1', copied.upload, [u8(8)])!
	rows << Outcome{'copy', finished(all, copied.upload)}
	all.describe('s1', '7f3a2c1e', '2026-12-01T16:40:00.000Z')!
	next := BatchSlot{ after: 5, to: 9 }
	stopped := all.begin('s1', next)!
	all.append('s1', stopped.upload, [u8(10)])!
	all.abort('s1', stopped.upload)!
	all.drain('s1')!
	rows << Outcome{'aborted', finished(all, stopped.upload)}
	locked := all.begin('s1', next)!
	all.append('s1', locked.upload, [u8(11)])!
	j.change(false, true, 'one')
	all.sweep()!
	rows << Outcome{'locked', begun(all, next)}
	all.drain('s1')!
	j.change(true, true, 'one')
	switched := all.begin('s1', next)!
	all.append('s1', switched.upload, [u8(12)])!
	j.change(true, true, 'two')
	all.sweep()!
	all.drain('s1')!
	rows << Outcome{'switched', finished(all, switched.upload)}
	for choice in ['', 'down', 'invalid'] {
		j.change(true, true, choice)
		rows << Outcome{if choice == '' { 'none' } else { choice }, begun(all, next)}
	}
	j.change(true, false, 'one')
	rows << Outcome{'deleted', begun(all, next)}
	j.change(true, true, 'one')
	a := all.begin('s1', next)!
	b := all.begin('s1', next)!
	rows << Outcome{'concurrent', pushed(all, 's1', a.upload, [u8(1)])}
	all.append('s1', b.upload, [u8(13)])!
	rows << Outcome{'committed', finished(all, b.upload)}
	rows << Outcome{'after_finish', begun(all, next)}
	remote := all.remote('s2')
	answer := remote.put('s2', 0, 6, false, pieces())!
	rows << Outcome{'chunked', answer.kind}
	mut rejected := ''
	remote.put('s1', 0, 6, false, never_read) or { rejected = err.msg() }
	rows << Outcome{'foreign', rejected}
	all.drain('s2')!
	all.close()!
	assert rows == pi.rows
	assert j.out == pi.out
	assert j.metadata == pi.metadata
	assert j.aborted == pi.aborted
	assert all.state.lanes.len == 0
	println('Backup | ${rows.len} outcomes, ${j.out.len} published, ${j.aborted} aborted, ${j.metadata.len} copy, Pi match')
}

fn test_worker_aborts_on_read_failure_and_respects_immediate_answer() ! {
	mut journal := &Journal{}
	all := upload_service(journal.target(), 60000)!
	defer { all.close() or {} }
	r := all.remote('s1')
	for bad in ['s1.', 's1.1234567', 's1.ABCDEFFF', 's1.12345678/', 's1.s1.ABCDEFFF', 's11', 's2',
		''] {
		if _ := r.put(bad, 0, 1, false, never_read) {
			assert false
		}
	}
	assert journal.aborted == 0
	mut read := false
	r.put('s1', 0, 1, false, fn [mut read] () !BodyPiece {
		if read { return error('source stopped') }
		read = true
		return BodyPiece{ bytes: []u8{len: chunk_bytes} }
	}) or { assert err.msg() == 'source stopped' }
	assert journal.aborted == 1
	assert journal.out.len == 0
	opened := all.begin('s1', BatchSlot{ to: 1 })!
	assert pushed(all, 's1', opened.upload, []u8{len: chunk_bytes + 1}) == 'invalid'
	all.abort('s1', opened.upload)!
	answer := r.put('s1.0af30bcd', 0, 1, true, fn () !BodyPiece {
		return BodyPiece{[]u8{len: chunk_bytes + 1, init: 1}, true}
	})!
	assert answer.kind == 'created'
	assert journal.out[0].sizes == [chunk_bytes, 1]
	assert journal.out[0].archive
	assert r.put('s1.0af30bcd', 0, 1, true, never_read)!.kind == 'exists'
	assert r.put('s1', 4, 7, true, never_read)!.kind == 'not_head'
	assert !contracts.upload_expired(3, 4, 2)
	assert contracts.upload_expired(3, 5, 2)
	assert contracts.upload_expired(3, 2, 2)
}

fn stable(_ string) !StreamAccess {
	return StreamAccess{true, true, true, 'target', 'device', 'rev'}
}

fn test_idle_transfer_expires_without_a_worker_call() ! {
	released := chan bool{cap: 1}
	all := upload_service(StreamTarget{
		access: stable
		open:   fn [released] (_ BatchRequest) !BatchOpen {
			return BatchOpen{
				writer: BatchWriter{
					push:    fn (_ []u8) ! {}
					publish: fn (_ PublishGuard) !BatchResult { return error('unexpected publish') }
					cancel:  fn [released] () ! { released <- true }
				}
			}
		}
	}, 30)!
	defer { all.close() or {} }
	opened := all.begin('s1', BatchSlot{ to: 1 })!
	select {
		_ := <-released {
		}
		3 * time.second {
			assert false
		}
	}
	assert finished(all, opened.upload) == 'invalid'
	all.close()!
	assert begun(all, BatchSlot{ to: 1 }) == 'invalid'
}

fn test_finish_and_later_begin_are_ordered_per_session() ! {
	entered := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	completed := chan bool{cap: 1}
	all := upload_service(StreamTarget{
		access: stable
		open:   fn [entered, resume, completed] (r BatchRequest) !BatchOpen {
			if r.session == 's2' { return BatchOpen{ result: BatchResult{ kind: 'not_head' } } }
			if completed.len > 0 {
				return BatchOpen{ result: BatchResult{ kind: 'exists', to: 1, device: 'device' } }
			}
			return BatchOpen{
				writer: BatchWriter{
					push:    fn (_ []u8) ! {}
					publish: fn [entered, resume, completed] (guard PublishGuard) !BatchResult {
						entered <- true
						_ := <-resume
						if !guard() { return error('lost grant') }
						completed <- true
						return BatchResult{ kind: 'created' }
					}
					cancel:  fn () ! { return error('premature cancel') }
				}
			}
		}
	}, 60000)!
	defer { all.close() or {} }
	slot := BatchSlot{ to: 1 }
	a := all.begin('s1', slot)!
	x := spawn finished(all, a.upload)
	_ := <-entered
	y := spawn begun(all, slot)
	// Wait until the second begin has actually taken its place in the lane.
	mut queued := false
	mut s := all.state
	for _ in 0 .. 2000 {
		s.gate.lock()
		if lane := s.lanes['s1'] { queued = lane.users == 2 }
		s.gate.unlock()
		if queued { break }
		time.sleep(time.millisecond)
	}
	other := all.begin('s2', slot)!
	resume <- true
	created := x.wait()
	existing := y.wait()
	assert created == 'created'
	assert existing == 'exists'
	assert queued
	result := other.result or { return error('missing immediate answer') }
	assert result.kind == 'not_head'
	all.close()!
}
