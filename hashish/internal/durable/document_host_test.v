module durable

import hashish.internal.chord
import hashish.internal.model { encode, field, parse_json, str_field }
import json2
import os
import rand
import time

const doc_defs = '[{"name":"billing","keyed":true,"version":1,"persist":true,"initial":{"n":0},
	"schema":{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"],"additionalProperties":false}},
	{"name":"status","version":1,"persist":true,"initial":{"s":"draft"},
	"schema":{"type":"object","properties":{"s":{"type":"string"}},"required":["s"],"additionalProperties":false}}]'

fn doc_tmp() !string {
	root := os.join_path(os.temp_dir(), 'vroom-docs-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	return root
}

fn doc_reference() !map[string]json2.Any {
	suite := parse_json($embed_file('@VMODROOT/hashish/internal/durable/testdata/pi-documents.json').to_string())!.as_map()
	assert str_field(suite, 'revision') == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return suite
}

fn doc_pair(a DocumentAttempt) ![]DocumentHandle {
	return [a.open('billing', 'us')!, a.open('status', '')!]
}

fn doc_view(s DocumentSet, pair []DocumentHandle) !string {
	view := s.snapshot(pair)!
	mut n := json2.Any(json2.null)
	if view[0] is map[string]json2.Any { n = field(view[0].as_map(), 'n') }
	return encode([n, field(view[1].as_map(), 's')])
}

fn doc_stage(a DocumentAttempt, pair []DocumentHandle, n int, status string) !DocumentTransaction {
	tx := a.begin()!
	tx.put(pair[0], '{"n":${n}}')!
	tx.put(pair[1], '{"s":"${status}"}')!
	return tx
}

fn test_pinned_documents_schema_cut_successor_and_restart() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := doc_reference()!
	s := open_document_set(root, 'release', doc_defs)!
	defer { s.close() }
	for entry in field(ref, 'definitions').as_array() {
		row := entry.as_map()
		def := s.owner.defs[str_field(row, 'name')]!
		assert def.fingerprint == str_field(row, 'fingerprint')
		assert def.keyed == field(row, 'keyed').bool()
		assert def.persist == field(row, 'persist').bool()
		assert def.version == field(row, 'version').int()
	}
	first := s.attempt()!
	old := doc_pair(first)!
	assert doc_view(s, old)! == encode(field(ref, 'start'))
	assert doc_stage(first, old, 1, 'ready')!.commit()! == 1
	assert doc_view(s, old)! == encode(field(ref, 'ready'))
	abandoned := doc_stage(first, old, 2, 'hidden')!
	assert encode(abandoned.draft(old[0])!) == '{"n":2}'
	assert doc_view(s, old)! == encode(field(ref, 'during'))
	first.seal()
	first.seal()
	assert doc_view(s, old)! == encode(field(ref, 'afterCut'))
	if _ := first.begin() {
		assert false
	}
	if _ := first.open('billing', 'cold') {
		assert false
	}
	next := s.attempt()!
	pair := doc_pair(next)!
	successor := doc_stage(next, pair, 3, 'successor')!
	abandoned.discard()
	if _ := abandoned.commit() {
		assert false
	}
	assert successor.commit()! == 2
	assert doc_view(s, old)! == encode(field(ref, 'successor'))
	assert s.metrics().commits == 2
	assert s.metrics().discarded == 1
	assert s.metrics().documents == 4
	assert chord.watch(root, doc_scope, 'release', 0, 10)!.len == 2
	s.close()
	if _ := old[0].get() {
		assert false
	}
	reopened := open_document_set(root, 'release', doc_defs.replace('"type":"integer"', '"title":"Count","type":"integer"'))!
	defer { reopened.close() }
	assert doc_view(reopened, doc_pair(reopened.attempt()!)!)! == encode(field(ref, 'successor'))
	for incompatible in [doc_defs.replace('integer', 'number'),
		doc_defs.replace('"version":1', '"version":2'),
		doc_defs.replace('"keyed":true', '"keyed":false'),
		doc_defs.replace('"persist":true', '"persist":false')] {
		if _ := open_document_set(root, 'release', incompatible) {
			assert false
		}
	}
}

// Hold a real writer just outside the SQLite transaction, inside its
// final guard, or inject a failure after the fence but before COMMIT.
fn test_document_cut_before_admission_and_seal_after_admission() ! {
	ref := doc_reference()!
	for stage in ['queued', 'admitted', 'rollback'] {
		root := doc_tmp()!
		defer { os.rmdir_all(root) or {} }
		base := open_document_set(root, 'release', doc_defs)!
		original := base.attempt()!
		seed := doc_pair(original)!
		assert doc_stage(original, seed, 1, 'ready')!.commit()! == 1
		assert doc_stage(original, seed, 3, 'successor')!.commit()! == 2
		base.close()
		ready := chan bool{cap: 1}
		resume := chan bool{cap: 1}
		probe := fn [stage, ready, resume] (step string) ! {
			if step != stage && !(stage == 'rollback' && step == 'admitted') { return }
			ready <- true
			select {
				_ := <-resume {
				}
				10 * time.second {
					return error('Document test stalled')
				}
			}
			if stage == 'rollback' { return error('Storage refused commit') }
		}
		s := new_document_set(root, 'release', doc_defs, doc_clock, probe, false)!
		defer { s.close() }
		a := s.attempt()!
		pair := doc_pair(a)!
		tx := doc_stage(a, pair, 4, 'approved')!
		writing := spawn tx.commit()
		select {
			_ := <-ready {
			}
			10 * time.second {
				return error('Writer never entered guard')
			}
		}
		a.seal()
		expected := field(ref, if stage == 'admitted' { 'late' } else { 'early' }).as_map()
		assert doc_view(s, pair)! == encode(field(expected, 'before'))
		observer := open_document_set(root, 'release', doc_defs)!
		assert doc_view(observer, doc_pair(observer.attempt()!)!)! == encode(field(expected, 'before'))
		observer.close()
		if stage == 'queued' {
			// Cancellation is observable before the blocked store resumes.
			if _ := writing.wait() {
				assert false
			} else {
				assert err.msg() == doc_cut
			}
			next := s.attempt()!.begin()!
			tx.discard()
			assert next.commit()! == 2
			resume <- true
		} else {
			resume <- true
			if stage == 'admitted' {
				saved := writing.wait()!
				assert saved == 3
			} else {
				if _ := writing.wait() {
					assert false
				} else {
					assert err.msg() == 'Storage refused commit'
				}
			}
		}
		assert doc_view(s, pair)! == encode(field(expected, 'after'))
		s.close()
		after := open_document_set(root, 'release', doc_defs)!
		assert after.metrics().revision == field(expected, 'revision').int()
		assert doc_view(after, doc_pair(after.attempt()!)!)! == encode(field(expected, 'after'))
		after.close()
	}
}

struct DocTestClock {
mut:
	now i64
}

fn test_document_pins_expire_once_then_reload() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	ref := doc_reference()!
	mut clock := &DocTestClock{}
	now := fn [clock] () i64 { return clock.now }
	s := new_document_set(root, 'release', doc_defs, now, doc_noop, false)!
	defer { s.close() }
	a := s.attempt()!
	pair := doc_pair(a)!
	other := a.open('billing', 'us')!
	assert s.metrics().pins == 3
	assert doc_stage(a, pair, 4, 'approved')!.commit()! == 1
	mut pins := [s.metrics().resident == 2]
	pair[0].release()
	pair[0].release()
	assert s.metrics().pins == 2
	if _ := pair[0].get() {
		assert false
	}
	pins << (s.metrics().resident == 2)
	assert encode(other.get()!) == '{"n":4}'
	other.release()
	pins << (s.metrics().resident == 2)
	clock.now = field(ref, 'retentionMs').i64() - 1
	assert s.sweep()! == 1
	pins << (s.metrics().resident == 2)
	clock.now++
	assert s.sweep()! == -1
	pins << (s.metrics().resident == 2)
	fresh := a.open('billing', 'us')!
	pins << (s.metrics().resident == 2)
	assert encode(pins.map(json2.Any(it))) == encode(field(ref, 'pins'))
	assert doc_view(s, [fresh, pair[1]])! == encode(field(ref, 'restored'))
}

fn test_document_invalid_group_retires_and_stale_writers() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	for bad in [doc_defs.replace('integer', 'invalid'), doc_defs.replace('"n":0', '"n":false'),
		doc_defs.replace('billing', 'Billing'), doc_defs.replace('"n":0', '"n":0,"n":2'),
		doc_defs.replace('"version":1', '"version":0'),
		doc_defs.replace('"type":"integer"', '"type":"integer","pattern":"x"')] {
		if _ := open_document_set(root, 'review', bad) {
			assert false
		}
	}
	s := open_document_set(root, 'review', doc_defs)!
	defer { s.close() }
	a := s.attempt()!
	pair := doc_pair(a)!
	for invalid in ['{"n":"1"}', '{}', '{"n":1,"other":2}', '{"n":1,"\\u006e":2}', '{"n":1.5}'] {
		tx := a.begin()!
		tx.put(pair[1], '{"s":"should roll back"}')!
		tx.put(pair[0], invalid) or {
			if _ := tx.commit() {
				assert false
			}
			assert doc_view(s, pair)! == '[null,"draft"]'
			assert chord.read(root, doc_scope, 'review')!.revision == 0
			continue
		}
		assert false
	}
	stale := open_document_set(root, 'review', doc_defs)!
	defer { stale.close() }
	foreign := stale.attempt()!
	outside := doc_pair(foreign)!
	if _ := s.snapshot(outside) {
		assert false
	}
	tx := a.begin()!
	mut refused := false
	tx.put(outside[0], '{"n":1}') or { refused = true }
	assert refused
	assert doc_stage(a, pair, 2, 'ready')!.commit()! == 1
	if _ := doc_stage(foreign, outside, 7, 'bad')!.commit() {
		assert false
	}
	assert doc_view(stale, outside)! == '[null,"draft"]'
	assert doc_view(s, pair)! == '[2,"ready"]'
	assert doc_stage(a, pair, 2, 'ready')!.commit()! == 1
	retire := a.begin()!
	retire.retire(pair[0])!
	retire.retire(pair[1])!
	assert retire.commit()! == 2
	assert doc_view(s, pair)! == '[null,"draft"]'
	reopened := open_document_set(root, 'review', doc_defs)!
	defer { reopened.close() }
	assert doc_view(reopened, doc_pair(reopened.attempt()!)!)! == '[null,"draft"]'
	s.seal()
	if _ := a.begin() {
		assert false
	}
	assert doc_view(s, pair)! == '[null,"draft"]'
}

fn doc_begin_result(a DocumentAttempt) string {
	tx := a.begin() or { return err.msg() }
	tx.discard()
	return 'accepted'
}

fn test_document_waiter_rechecked_after_seal() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	s := open_document_set(root, 'review', doc_defs)!
	defer { s.close() }
	a := s.attempt()!
	b := s.attempt()!
	tx := a.begin()!
	queued := spawn doc_begin_result(b)
	mut o := s.owner
	deadline := time.now().add(10 * time.second)
	for {
		o.gate.lock()
		waiting := o.next == o.turn + 2
		o.gate.unlock()
		if waiting { break }
		if time.now() > deadline { return error('Waiter never queued') }
		time.sleep(time.millisecond)
	}
	b.seal()
	assert tx.commit()! == 0
	outcome := queued.wait()
	assert outcome == doc_released
	assert a.begin()!.commit()! == 0
}

fn doc_open_result(a DocumentAttempt) string {
	h := a.open('billing', 'us') or { return err.msg() }
	h.release()
	return 'accepted'
}

fn test_document_seal_refuses_inflight_cold_load() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	base := open_document_set(root, 'review', doc_defs)!
	a := base.attempt()!
	assert doc_stage(a, doc_pair(a)!, 1, 'ready')!.commit()! == 1
	base.close()
	ready := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	hook := fn [ready, resume] (step string) ! {
		if step != 'load' { return }
		ready <- true
		select {
			_ := <-resume {
			}
			10 * time.second {
				return error('Load not released')
			}
		}
	}
	s := new_document_set(root, 'review', doc_defs, doc_clock, hook, false)!
	defer { s.close() }
	cold := s.attempt()!
	opening := spawn doc_open_result(cold)
	select {
		_ := <-ready {
		}
		10 * time.second {
			return error('Load did not start')
		}
	}
	cold.seal()
	resume <- true
	result := opening.wait()
	assert result == doc_released
	assert s.metrics().resident == 0 && s.metrics().pins == 0
}

fn test_document_memory_and_storage_are_adopted_together() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	mixed := doc_defs.replace('"keyed":true,"version":1,"persist":true', '"keyed":true,"version":1,"persist":false')
	s := open_document_set(root, 'mixed', mixed)!
	defer { s.close() }
	a := s.attempt()!
	pair := doc_pair(a)!
	tx := a.begin()!
	tx.put(pair[0], '{"n":1}')!
	assert tx.commit()! == 0
	assert chord.read(root, doc_scope, 'mixed')!.revision == 0
	assert doc_stage(a, pair, 2, 'live')!.commit()! == 1
	pair[0].release()
	again := a.open('billing', 'us')!
	assert doc_view(s, [again, pair[1]])! == '[2,"live"]'
	s.close()
	reloaded := open_document_set(root, 'mixed', mixed)!
	defer { reloaded.close() }
	assert doc_view(reloaded, doc_pair(reloaded.attempt()!)!)! == '[null,"live"]'
}

fn test_document_cancel_and_recover_timing() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	measuring := os.getenv('HASHISH_MEMORY_BENCH') == '1'
	mut samples := []i64{cap: 100}
	for round in 0 .. (if measuring { 110 } else { 1 }) {
		id := 'object-${round}'
		s := open_document_set(root, id, doc_defs)!
		a := s.attempt()!
		pair := doc_pair(a)!
		timer := time.new_stopwatch()
		revision := doc_stage(a, pair, 1, 'hold')!.commit()!
		cancelled := doc_stage(a, pair, 0, 'ship')!
		a.seal()
		if _ := cancelled.commit() {
			assert false
		}
		cached := doc_view(s, pair)!
		next := s.attempt()!
		accepted := doc_stage(next, doc_pair(next)!, 0, 'ship')!.commit()!
		s.close()
		reader := open_document_set(root, id, doc_defs)!
		restored := doc_view(reader, doc_pair(reader.attempt()!)!)!
		reader.close()
		elapsed := timer.elapsed().nanoseconds()
		assert revision == 1 && accepted == 2
		assert cached == '[1,"hold"]' && restored == '[0,"ship"]'
		if round >= 10 { samples << elapsed }
	}
	if !measuring { return }
	mut sorted := samples.clone()
	sorted.sort()
	println(json2.encode({
		'commits':   json2.Any(2)
		'discarded': 1
		'documents': 2
		'warmup':    10
		'samples':   samples.len
		'p50Ns':     sorted[49]
		'p95Ns':     sorted[94]
		'p99Ns':     sorted[98]
		'ns':        json2.Any(samples.map(json2.Any(it)))
	}))
}

// Keep SQLite's real writer lock in another scope. The cancelled request
// must return without waiting for that writer's commit.
fn doc_block_writer(root string, ready chan bool, release chan bool) !int {
	guard := fn [ready, release] () ! {
		ready <- true
		select {
			_ := <-release {
			}
			10 * time.second {
				return error('Writer was not released')
			}
		}
	}
	saved := chord.commit_checked(root, 'separate', 'hold', 0, 'block', doc_address('key', ''),
		{
			'v': json2.Any(1)
		}, [], guard)!
	return saved.revision
}

fn test_document_sqlite_queue_cancel() ! {
	root := doc_tmp()!
	defer { os.rmdir_all(root) or {} }
	signalled := chan bool{cap: 1}
	hook := fn [signalled] (stage string) ! {
		if stage == 'queued' { signalled <- true }
	}
	s := new_document_set(root, 'review', doc_defs, doc_clock, hook, false)!
	defer { s.close() }
	a := s.attempt()!
	pair := doc_pair(a)!
	ready := chan bool{cap: 1}
	resume := chan bool{cap: 1}
	holder := spawn doc_block_writer(root, ready, resume)
	select {
		_ := <-ready {
		}
		10 * time.second {
			return error('Writer did not take lock')
		}
	}
	tx := doc_stage(a, pair, 1, 'stale')!
	writing := spawn tx.commit()
	select {
		_ := <-signalled {
		}
		10 * time.second {
			return error('Writer was not queued')
		}
	}
	a.seal()
	if _ := writing.wait() {
		assert false
	} else {
		assert err.msg() == doc_cut
	}
	newer := s.attempt()!
	next := doc_stage(newer, doc_pair(newer)!, 2, 'new')!
	resume <- true
	rev := holder.wait()!
	assert rev == 1
	assert next.commit()! == 1
	s.close()
	assert chord.watch(root, doc_scope, 'review', 0, 10)!.len == 1
	reopened := open_document_set(root, 'review', doc_defs)!
	defer { reopened.close() }
	assert doc_view(reopened, doc_pair(reopened.attempt()!)!)! == '[2,"new"]'
}
