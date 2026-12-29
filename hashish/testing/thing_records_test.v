module testing

import json2

struct RecordOperation {
	method    string
	thing     string
	owner     string
	token     string
	intervene bool
	result    string
}

struct RecordReference {
	revision string
	suites   []string
	steps    []RecordOperation
}

fn record_server() !Host {
	return test_server(Options{
		plugins: [
			Plugin{ name: 'pi.things' },
			Plugin{ name: 'demo.kind' },
			Plugin{ name: 'demo.records' },
			Plugin{ name: 'demo.notes' },
		]
	})
}

fn record_operation(s ThingRecordStore, op RecordOperation) !string {
	key := ThingRecord{op.owner, op.thing, op.token}
	match op.method {
		'live', 'archived', 'absent', 'making' {
			s.set_phase(op.thing, RecordPhase.from(op.method)!)!
			return 'ok'
		}
		'reserve' { return s.reserve(key) }
		'owners' { return s.owners(op.thing)!.join(',') }
		'isBound' { return s.is_bound(key)!.str() }
		'remove' { s.remove(key)! }
		'cancelPending' { s.cancel_pending(key)! }
		'pending' {
			list := s.pending(op.owner)!
			if list.len == 1 { return list[0].token }
			assert list.len == 0
		}
		'commit' {
			if op.intervene {
				write := s.stage_commit(key)!
				s.set_phase(op.thing, .absent)!
				return write.publish()
			}
			return s.commit(key)
		}
		else { return error('unknown operation') }
	}
	return 'null'
}

fn test_pi_thing_record_writes_and_recovery() ! {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-thing-records.json').to_string()
	pi := json2.decode[RecordReference](raw, strict: true)!
	assert pi.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pi.suites.len == 4 && pi.steps.len == 40
	mut host := record_server()!
	defer { host.close() or {} }
	mut jobs := host.thing_jobs()!
	mut store := jobs.records()!
	for i, op in pi.steps {
		if i in [2, 9, 19, 28] {
			old := host
			old.crash()!
			host = old.restart()!
			old.close()!
			jobs = host.thing_jobs()!
			store = jobs.records()!
		}
		actual := record_operation(store, op)!
		assert actual == op.result, 'Step ${i + 1} ${op.method}: observed ${actual}, expected ${op.result}'
	}
	println('Matched ${pi.steps.len} Pi record operations across four server interruptions.')
}

fn test_thing_record_visibility_missing_archived_and_stale_make() ! {
	host := record_server()!
	defer { host.close() or {} }
	jobs := host.thing_jobs()!
	s := jobs.records()!
	key := ThingRecord{'demo.records', 'one', 'token'}
	for phase in [RecordPhase.absent, .workspace, .archived] {
		s.set_phase('one', phase)!
		if _ := s.check_thing('one') {
			assert false
		}
		assert s.reserve(key)! == 'changed'
	}
	if _ := s.reserve(ThingRecord{'unknown', 'one', 'token'}) {
		assert false
	}
	s.set_phase('one', .making)!
	s.check_thing('one')!
	assert s.reserve(key)! == 'reserved'
	assert s.of_thing('demo.records', 'one')! == []ThingRecord{}
	first := s.stage_commit(key)!
	s.set_phase('one', .absent)!
	s.set_phase('one', .making)!
	assert first.publish()! == 'changed'
	second := s.stage_commit(key)!
	jobs.reload_store()!
	assert second.publish()! == 'changed'
	if _ := s.check_thing('one') {
		assert false
	}
	assert s.pending(key.owner)! == [key]
	s.set_phase('one', .live)!
	ok := s.stage_commit(key)!
	assert ok.publish()! == 'committed'
	assert ok.publish()! == 'changed'
	assert s.of_thing(key.owner, key.thing)! == [key]
	assert !s.is_bound(ThingRecord{'demo.notes', 'one', 'token'})!
	s.remove(ThingRecord{'demo.notes', 'one', 'token'})!
	assert s.is_bound(key)!
	s.remove(key)!
	s.remove(key)!
	assert s.of_thing(key.owner, key.thing)!.len == 0
}

@[heap]
struct OwnerLog {
mut:
	owners []string
}

// Both pending and committed records contribute once in owner order,
// including a new reservation created while the deletion hook ran.
fn test_retirement_discovers_live_record_owners_after_restart_and_kind_hook() ! {
	host := record_server()!
	defer { host.close() or {} }
	before := host.thing_jobs()!
	store := before.records()!
	key := ThingRecord{'demo.records', 'one', 'alpha'}
	extra := ThingRecord{'demo.records', 'one', 'beta'}
	note := ThingRecord{'demo.notes', 'one', 'gamma'}
	store.set_phase('one', .live)!
	assert store.reserve(key)! == 'reserved'
	assert store.commit(key)! == 'committed'
	assert store.reserve(extra)! == 'reserved'
	before.retire('demo.kind', 'card', 'one')!
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	if _ := store.is_bound(key) {
		assert false
	}
	jobs := next.thing_jobs()!
	s := jobs.records()!
	assert s.owners('one')! == ['demo.records']
	mut log := &OwnerLog{}
	kind := thing_hook('card', fn [s, note, mut log] (task ThingTask) ! {
		log.owners << task.owner
		assert s.reserve(note)! == 'reserved'
		s.set_phase('one', .absent)!
	})!
	jobs.reload('demo.kind', 0, fn [kind] () ![]ThingHook { return [kind] })!
	records := thing_cleanup(fn [s, key, extra, mut log] (task ThingTask) ! {
		assert task.cleanup && task.owner == key.owner
		log.owners << task.owner
		s.cancel_pending(extra)!
		s.remove(key)!
	})
	jobs.reload('demo.records', 0, fn [records] () ![]ThingHook { return [records] })!
	assert jobs.step()!
	assert !jobs.step()!
	assert log.owners == ['demo.kind']
	assert s.owners('one')! == ['demo.notes', 'demo.records']
	notes := thing_cleanup(fn [s, note, mut log] (task ThingTask) ! {
		assert task.cleanup && task.owner == note.owner
		log.owners << task.owner
		s.cancel_pending(note)!
	})
	jobs.reload('demo.notes', 0, fn [notes] () ![]ThingHook { return [notes] })!
	for _ in 0 .. 3 {
		assert jobs.step()!
	}
	assert !jobs.step()!
	assert s.owners('one')!.len == 0 && jobs.runs()! == 0
	assert log.owners == ['demo.kind', 'demo.notes', 'demo.records']
}

fn test_chained_retirement_waits_for_change_to_discovered_owner_only() ! {
	mut host := record_server()!
	defer { host.close() or {} }
	initial := host.thing_jobs()!
	s := initial.records()!
	key := ThingRecord{'demo.records', 'one', 'token'}
	s.set_phase('one', .live)!
	assert s.reserve(key)! == 'reserved'
	s.set_phase('one', .absent)!
	initial.retire('demo.kind', 'card', 'one')!
	for _ in 0 .. 5 {
		old := host
		runner := old.thing_jobs()!
		hook := thing_hook('card', fn [old] (_ ThingTask) ! { old.crash()! })!
		runner.reload('demo.kind', 0, fn [hook] () ![]ThingHook { return [hook] })!
		if _ := runner.step() {
			assert false
		}
		host = old.restart()!
		old.close()!
	}
	jobs := host.thing_jobs()!
	current := jobs.records()!
	assert current.pending(key.owner)! == [key]
	hook := thing_hook('card', fn (_ ThingTask) ! {})!
	jobs.reload('demo.kind', 0, fn [hook] () ![]ThingHook { return [hook] })!
	assert jobs.step()!
	assert !jobs.step()!
	handler := thing_cleanup(fn [current, key] (_ ThingTask) ! { current.cancel_pending(key)! })
	jobs.reload('demo.notes', 0, fn [handler] () ![]ThingHook { return [handler] })!
	assert !jobs.step()!
	jobs.reload('demo.records', 0, fn [handler] () ![]ThingHook { return [handler] })!
	for _ in 0 .. 3 {
		assert jobs.step()!
	}
	assert jobs.runs()! == 0 && current.owners('one')!.len == 0
}
