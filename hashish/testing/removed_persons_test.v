module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field, strings_any }
import json2
import os
import rand
import time

const first_cleanup = 'test-persons-removed'
const second_cleanup = 'test-persons-removed-other'

struct RemovalCase {
	name    string
	calls   [][]string
	delays  []int
	reports []string
}

struct RemovalReference {
	revision string
	cases    []RemovalCase
	gate     []int
	delays   []int
}

fn signout_trace() !RemovalReference {
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-removed-persons.json')
	trace := json2.decode[RemovalReference](os.read_file(path)!)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 4 && trace.gate.len == 4 && trace.delays.len == 9
	return trace
}

@[heap]
struct RemovalLog {
mut:
	allowed bool = true
	calls   [][]string
}

fn signout_host(log &RemovalLog) !Host {
	return test_server(Options{
		plugins: [
			people_plugin(PeopleConfig{ user: 'ann' })!,
			Plugin{ name: second_cleanup },
			Plugin{ name: first_cleanup, approved: fn [log] () bool { return log.allowed } },
		]
	})
}

fn remove_guests(host Host, t TestThings, total int) ![]string {
	ctx := context.background()
	source := json2.Any({
		'kind':  json2.Any('thing')
		'thing': 'share'
	})
	mut ids := []string{}
	mut headers := []string{}
	for i in 0 .. total {
		person := thing_json(t.call('createPerson', encode({
			'name':   json2.Any('Guest ' + i.str())
			'madeBy': source
		}), ctx)!)!.str()
		t.call('setRole', encode({
			'workspace': json2.Any(t.pi)
			'party':     directory_party(person)
			'role':      'editor'
			'source':    source
			'by':        source
		}), ctx)!
		ids << person
		headers << 'Bearer ' + host.token('person', person)!
	}
	before := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
	t.call('deleteEverythingFrom', encode({
		'source': source
	}), ctx)!
	after := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
	assert after.revision == before.revision + 1
	mut found := 0
	for key, row in after.docs {
		if key.starts_with(removal_prefix) && key !in before.docs {
			found++
			assert field(row.as_map(), 'people').as_array().map(it.str()) == ids
			assert !encode(row).contains('Guest')
		}
	}
	assert found == 1
	for i, id in ids {
		assert 'person/' + id !in after.docs
		assert host.authenticate(headers[i]) == none
	}
	return ids
}

fn test_pi_steps_for_removed_people_match_source_callbacks() ! {
	ctx := context.background()
	for i, expected in signout_trace()!.cases {
		mut log := &RemovalLog{}
		host := signout_host(log)!
		defer { host.close() or {} }
		t := host.things_store(ctx)!
		jobs := t.removed_jobs()!
		ids := remove_guests(host, t, 1)!
		assert jobs.runs(ctx)! == 1
		assert !jobs.step(ctx)!
		later := removed_step('', fn [mut log, ids] (people []string, _ context.Context) ! {
			assert people == ids
			log.calls << [second_cleanup, 'guest-1']
		})!
		if i == 2 {
			jobs.reload(second_cleanup, 0, [removed_step('', fn (_ []string, _ context.Context) ! {
				assert false
			})!])!
		} else if i == 1 {
			jobs.reload(second_cleanup, 0, [later])!
		}
		first := removed_step('', fn [mut log, ids, i, jobs, later] (people []string, c context.Context) ! {
			assert people == ids && jobs.runs(c)! == 1
			assert !jobs.step(c)!
			log.calls << [first_cleanup, 'guest-1']
			if i == 2 { jobs.reload(second_cleanup, 1, [later])! }
			if i == 3 && log.calls.len == 1 { return error('Private upstream message') }
		})!
		jobs.reload(first_cleanup, 0, [first])!
		assert jobs.step(ctx)!
		reports := jobs.reports()!
		assert reports.len == expected.reports.len
		if expected.delays.len != 0 {
			assert jobs.runs(ctx)! == 1
			assert reports[0].kind == 'pi.things.sign-out' && reports[0].attempts == 1
			snap := chord.read(host.runtime.dirs.state, record_scope, directory_object)!
			assert !encode(json2.Any(snap.docs)).contains('Private upstream message')
			jobs.advance(expected.delays[0] - 1)!
			assert !jobs.step(ctx)!
			jobs.advance(1)!
			assert jobs.step(ctx)!
		}
		assert jobs.runs(ctx)! == 0
		assert log.calls == expected.calls
		println('Removed persons | ' + expected.name)
	}
}

fn interrupted_removals() !Host {
	ctx := context.background()
	log := &RemovalLog{}
	mut server := signout_host(log)!
	mut ids := []string{}
	for i in 0 .. 5 {
		host := server
		t := host.things_store(ctx)!
		jobs := t.removed_jobs()!
		if i == 0 { ids = remove_guests(host, t, 2)! }
		assert jobs.runs(ctx)! == 1
		batch := ids.clone()
		crash := removed_step('accounts', fn [batch, host] (people []string, _ context.Context) ! {
			assert people == batch
			host.crash()!
		})!
		jobs.reload(first_cleanup, 0, [crash])!
		if _ := jobs.step(ctx) {
			assert false
		}
		if _ := jobs.runs(ctx) {
			assert false
		}
		server = host.restart()!
		host.close()!
	}
	return server
}

fn test_pi_signout_restarts_require_a_changed_step_or_process() ! {
	ctx := context.background()
	reference := signout_trace()!
	for fresh in [false, true] {
		host := interrupted_removals()!
		defer { host.close() or {} }
		jobs := host.things_store(ctx)!.removed_jobs()!
		calls := chan int{cap: 3}
		contribution := removed_step('accounts', fn [calls] (people []string, _ context.Context) ! {
			calls <- people.len
		})!
		jobs.reload(first_cleanup, 0, [contribution])!
		assert jobs.step(ctx)!
		assert jobs.reports()!.map(it.kind) == ['job_interrupted']
		assert !jobs.step(ctx)!
		mut counts := [calls.len]
		jobs.reload(first_cleanup, 1, [contribution])!
		jobs.reload_store(ctx)!
		assert !jobs.step(ctx)!
		counts << calls.len
		assert jobs.runs(ctx)! == 1
		if fresh {
			host.reload_people(ctx)!
			if _ := jobs.runs(ctx) {
				assert false
			}
			same_process := host.things_store(ctx)!.removed_jobs()!
			same_process.reload(first_cleanup, 0, [contribution])!
			assert !same_process.step(ctx)!
			assert same_process.runs(ctx)! == 1 && calls.len == 0
			reopened := host.restart()!
			defer { reopened.close() or {} }
			active := reopened.things_store(ctx)!.removed_jobs()!
			active.reload(first_cleanup, 0, [contribution])!
			assert active.step(ctx)!
			assert active.runs(ctx)! == 0
			assert calls.len == 1
			batch_size := <-calls
			assert batch_size == 2
			continue
		}
		new_step := removed_step('accounts', fn [calls, jobs] (people []string, c context.Context) ! {
			calls <- people.len
			if calls.len == 1 { jobs.reload_store(c)! }
		})!
		jobs.reload(first_cleanup, 2, [new_step])!
		if _ := jobs.step(ctx) {
			assert false
		}
		counts << calls.len
		assert jobs.runs(ctx)! == 1
		assert jobs.step(ctx)!
		counts << calls.len
		assert counts == reference.gate
		assert jobs.runs(ctx)! == 0
		first_count := <-calls
		next_count := <-calls
		assert first_count == 2 && next_count == 2
	}
}

fn test_removed_jobs_revocation_denial_and_independent_delivery() ! {
	ctx := context.background()
	mut log := &RemovalLog{}
	host := signout_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.removed_jobs()!
	owner := t.owner(ctx)!
	receipt := 'Bearer ' + host.token('person', owner.person)!
	if _ := t.remove_person(receipt, owner.person, ctx) {
		assert false
	}
	assert jobs.runs(ctx)! == 0
	ids := remove_guests(host, t, 3)!
	failing := removed_step('signins', fn [mut log, ids] (people []string, _ context.Context) ! {
		log.calls << people.clone()
		if people == ids { return error('retry') }
	})!
	for name in ['unknown', first_cleanup + ' bad'] {
		if _ := jobs.reload(name, 0, [failing]) {
			assert false
		}
	}
	if _ := jobs.reload(first_cleanup, 0, [failing, failing]) {
		assert false
	}
	jobs.reload(first_cleanup, 0, [failing])!
	if _ := jobs.reload(first_cleanup, 0, []) {
		assert false
	}
	log.allowed = false
	if _ := jobs.step(ctx) {
		assert false
	}
	assert jobs.runs(ctx)! == 1 && log.calls.len == 0
	log.allowed = true
	for i, ms in signout_trace()!.delays {
		assert jobs.step(ctx)!
		assert jobs.reports()![0].attempts == i + 1
		if i == 0 {
			other := remove_guests(host, t, 1)!
			assert jobs.runs(ctx)! == 2
			assert jobs.step(ctx)!
			assert log.calls.last() == other
		}
		assert jobs.runs(ctx)! == 1
		jobs.advance(ms - 1)!
		assert !jobs.step(ctx)!
		jobs.advance(1)!
	}
	lost := removed_step('', fn [mut log] (_ []string, _ context.Context) ! {
		log.allowed = false
	})!
	jobs.reload(first_cleanup, 1, [lost])!
	if _ := jobs.step(ctx) {
		assert false
	}
	assert jobs.runs(ctx)! == 1
	log.allowed = true
	jobs.reload(first_cleanup, 2, [])!
	assert !jobs.step(ctx)!
	ready := removed_step('', fn [ids] (people []string, _ context.Context) ! {
		assert people == ids
	})!
	jobs.reload(first_cleanup, 3, [ready])!
	assert jobs.step(ctx)!
	assert jobs.runs(ctx)! == 0
	if _ := jobs.advance(-1) {
		assert false
	}
}

fn test_direct_removal_cancellation_and_withdrawal_between_callbacks() ! {
	mut ctx := context.background()
	log := &RemovalLog{}
	host := signout_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.removed_jobs()!
	header := 'Bearer ' + host.token('person', t.owner(ctx)!.person)!
	person := t.person('Guest', [], '', ctx)!.person
	guest := 'Bearer ' + host.token('person', person)!
	aborted, cancel := context.with_cancel(mut ctx)
	cancel()
	if _ := t.remove_person(header, person, aborted) {
		assert false
	}
	assert jobs.runs(ctx)! == 0 && host.authenticate(guest) != none
	t.remove_person(header, person, ctx)!
	assert host.authenticate(guest) == none && jobs.runs(ctx)! == 1
	live, stop := context.with_cancel(mut ctx)
	interrupt := removed_step('', fn [stop] (_ []string, _ context.Context) ! { stop() })!
	late := removed_step('', fn (_ []string, _ context.Context) ! {
		assert false
	})!
	jobs.reload(first_cleanup, 0, [interrupt])!
	jobs.reload(second_cleanup, 0, [late])!
	if _ := jobs.step(live) {
		assert false
	}
	assert jobs.runs(ctx)! == 1 && jobs.reports()!.len == 0
	replace := removed_step('links', fn [jobs, person] (people []string, _ context.Context) ! {
		assert people == [person]
		jobs.reload(second_cleanup, 1, [])!
	})!
	jobs.reload(first_cleanup, 1, [replace])!
	assert jobs.step(ctx)!
	assert jobs.runs(ctx)! == 0
}

fn test_removed_jobs_reject_active_identity_and_invalid_counters_before_dispatch() ! {
	ctx := context.background()
	log := &RemovalLog{}
	host := signout_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.removed_jobs()!
	owner := t.owner(ctx)!
	removed := remove_guests(host, t, 1)!
	never := removed_step('', fn (_ []string, _ context.Context) ! {
		assert false
	})!
	jobs.reload(first_cleanup, 0, [never])!
	root := host.runtime.dirs.state
	snapshot := chord.read(root, record_scope, directory_object)!
	key := snapshot.docs.keys().filter(it.starts_with(removal_prefix))[0]
	for i in 0 .. 5 {
		mut row := field(snapshot.docs, key).as_map().clone()
		match i {
			0 { row['people'] = strings_any([owner.person]) }
			1 { row['people'] = strings_any([removed[0], removed[0]]) }
			2 { row['crashes'] = 6 }
			3 { row['attempts'] = -1 }
			else { row['paused'] = 'invalid' }
		}
		put := {
			key: json2.Any(row)
		}
		revision := chord.read(root, record_scope, directory_object)!.revision
		chord.commit(root, record_scope, directory_object, revision, rand.uuid_v4(),
			digest(json2.Any(put)), put, [])!
		if _ := jobs.step(ctx) {
			assert false
		}
	}
	next := host.restart()!
	defer { next.close() or {} }
	if _ := next.things_store(ctx) {
		assert false
	}
}

fn test_people_reload_while_signout_runs_preserves_committed_batch() ! {
	ctx := context.background()
	log := &RemovalLog{}
	host := signout_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	ids := remove_guests(host, t, 1)!
	reload := removed_step('', fn [host, ids] (people []string, c context.Context) ! {
		assert people == ids
		host.reload_people(c)!
	})!
	for _ in 0 .. 6 {
		current := host.things_store(ctx)!
		jobs := current.removed_jobs()!
		jobs.reload(first_cleanup, 0, [reload])!
		if _ := jobs.step(ctx) {
			assert false
		}
		if _ := current.removed_jobs() {
			assert false
		}
	}
	active := host.things_store(ctx)!.removed_jobs()!
	assert active.runs(ctx)! == 1
	complete := removed_step('', fn [ids] (people []string, _ context.Context) ! {
		assert people == ids
	})!
	active.reload(first_cleanup, 0, [complete])!
	assert active.step(ctx)!
	assert active.runs(ctx)! == 0
}

fn test_removed_jobs_timings() ! {
	if os.getenv('HASHISH_SIGNOUT_BENCH') != '1' { return }
	ctx := context.background()
	log := &RemovalLog{}
	host := signout_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.removed_jobs()!
	hook := removed_step('', fn (people []string, _ context.Context) ! {
		assert people.len == 1
	})!
	jobs.reload(first_cleanup, 0, [hook])!
	jobs.reload(second_cleanup, 0, [hook])!
	mut ns := []i64{}
	for i in 0 .. 53 {
		remove_guests(host, t, 1)!
		mut clock := time.new_stopwatch()
		assert jobs.step(ctx)!
		if i >= 3 { ns << clock.elapsed().nanoseconds() }
		assert jobs.runs(ctx)! == 0
	}
	ns.sort()
	println(json2.encode({
		'samples': i64(ns.len)
		'p50Ns':   ns[24]
		'p95Ns':   ns[47]
		'maxNs':   ns.last()
	}))
}
