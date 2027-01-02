module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field }
import json2
import os
import rand
import time

struct SweepCase {
	name    string
	created [][]string
	cleared [][]string
	gone    []string
	hooks   [][]string
	delays  []int
	errors  int
	swept   int
	reruns  int
	refused bool
}

struct SweepTrace {
	revision   string
	cases      []SweepCase
	retry      SweepCase
	sweep_gate []int
	gone_gate  []int
}

fn sweep_trace() !SweepTrace {
	path := os.join_path(os.dir(@FILE), 'testdata', 'pi-workspace-removal.json')
	data := json2.decode[SweepTrace](os.read_file(path)!, strict: true)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && data.cases.len == 6
	return data
}

@[heap]
struct SweepLog {
mut:
	now     i64  = 1700000000000
	allowed bool = true
	names   map[string]string
	cleared [][]string
	gone    []string
	hooks   [][]string
}

fn sweep_host(log &SweepLog) !Host {
	return test_server(Options{
		recording: true
		plugins:   [
			people_plugin(PeopleConfig{
				user:           'Ann'
				workspace_jobs: true
				now:            fn [log] () i64 {
					return log.now
				}
			})!,
			Plugin{ name: 'test-later', approved: fn [log] () bool { return log.allowed } },
		]
	})
}

fn sweep_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn sweep_space(t TestThings, parent string, name string, kind string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"' + kind + '","workspace":"' + parent + '","name":"' + name + '","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', context.background())!)!.str()
}

fn sweep_remove(t TestThings, id string) ! {
	t.call('removeWorkspace', '{"workspace":"' + id + '"}', context.background())!
}

fn sweep_drain(j WorkspaceJobs) ! {
	ctx := context.background()
	for _ in 0 .. 100 {
		if !j.step(ctx)! { return }
	}
	return error('workspace jobs did not settle')
}

fn sweep_compare(index int, expected SweepCase) ! {
	ctx := context.background()
	mut log := &SweepLog{}
	host := sweep_host(log)!
	defer { host.close() or {} }
	mut t := host.things_store(ctx)!
	mut jobs := t.workspace_jobs()!
	if expected.refused {
		before := sweep_snapshot(host)!
		if _ := sweep_remove(t, 'pi') {
			assert false
		}
		assert before.revision == sweep_snapshot(host)!.revision && !jobs.step(ctx)!
		return
	}
	mut ids := {
		'pi': 'pi'
	}
	for row in expected.created {
		id := sweep_space(t, ids[row[1]], row[0], row[2])!
		ids[row[0]] = id
		log.names[id] = row[0]
	}
	tell := MakeKind{
		name:           'test.leaf'
		workspace_gone: fn [mut log, index] (id string, _ context.Context) ! {
			name := log.names[id]
			log.gone << name
			if index == 1 && name == 's1' && log.gone.filter(it == 's1').len == 1 {
				return error('private message')
			}
		}
	}
	later := MakeKind{
		name:            'test.later'
		workspace_owner: 'test-later'
		workspace_gone:  fn [mut log] (id string, _ context.Context) ! {
			log.hooks << ['test-later', log.names[id]]
		}
	}
	recorder := fn [mut log] (id string, kind string) ! {
		log.cleared << [log.names[id], kind]
	}
	t.bind_make_kind(tell, ctx)!
	if index == 2 {
		t.bind_make_kind(later, ctx)!
		sweep_remove(t, ids['early'])!
		assert jobs.step_before_clear(ctx, recorder)!
		sweep_drain(jobs)!
		t.bind_make_kinds([tell], [], ctx)!
	}
	if index == 3 {
		old := MakeKind{
			name:           'test.second'
			workspace_gone: fn (_ string, _ context.Context) ! {
				assert false
			}
		}
		newer := MakeKind{
			name:           'test.second'
			workspace_gone: fn [mut log] (id string, _ context.Context) ! {
				log.hooks << ['test-second', log.names[id]]
			}
		}
		store := t
		first := MakeKind{
			name:           'test.first'
			workspace_gone: fn [mut log, store, newer] (id string, c context.Context) ! {
				log.hooks << ['test-first', log.names[id]]
				store.bind_make_kind(newer, c)!
			}
		}
		t.bind_make_kinds([first, old, tell], [], ctx)!
	}
	team := ids['team']
	if index == 0 {
		inner := ids['inner']
		person := t.person('Ada', [team], 'editor', ctx)!
		header := 'Bearer ' + host.token('person', person.person)!
		board := thing_json(t.call('make', '{"kind":"test.board","workspace":"' + inner + '","name":"Plan","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
		reader := host.hold_workspace(header, inner, ctx)!
		item := reader.hold_board(board, ctx)!
		assert reader.present(ctx) && item.present(ctx)
		owner := host.hold_workspace('Bearer ' + host.token('person', t.owner(ctx)!.person)!, 'pi', ctx)!
		remove := owner.stage_removal(team, ctx)!
		before := sweep_snapshot(host)!
		remove.commit(ctx)!
		after := sweep_snapshot(host)!
		assert after.revision == before.revision + 1 && sweep_prefix + team in after.docs
		assert 'workspace/' + team !in after.docs && 'workspace/' + inner in after.docs
		assert 'removed/' + inner in after.docs && 'thing/' + board !in after.docs
		assert !reader.present(ctx) && !item.present(ctx)
		assert t.sweep_workspace_cuts(ctx)! == 0
	} else {
		sweep_remove(t, team)!
	}
	if index == 1 {
		host.reload_people(ctx)!
		if _ := jobs.step(ctx) {
			assert false
		}
		t = host.things_store(ctx)!
		t.bind_make_kind(tell, ctx)!
		jobs = t.workspace_jobs()!
	}
	for jobs.runs(ctx)!.remove > 0 {
		before := sweep_snapshot(host)!
		assert jobs.step_before_clear(ctx, recorder)!
		after := sweep_snapshot(host)!
		at := ids[log.cleared.last()[0]]
		assert 'workspace/' + at !in after.docs && gone_prefix + at in after.docs && retire_space_prefix + at in after.docs
		assert after.revision == before.revision + 1 + int(log.cleared.len == 1 || index == 2)
	}
	assert log.cleared == expected.cleared
	sweep_drain(jobs)!
	reports := jobs.reports()!
	assert reports.len == expected.errors
	if expected.errors > 0 {
		assert reports[0].kind == 'pi.things.gone' && jobs.runs(ctx)!.gone == 1
		assert !encode(json2.Any(sweep_snapshot(host)!.docs)).contains('private message')
		log.now += expected.delays[0] - 1
		assert !jobs.step(ctx)!
		log.now++
		assert jobs.step(ctx)!
	}
	if index == 2 { t.bind_make_kind(later, ctx)! }
	assert !jobs.step(ctx)! && jobs.runs(ctx)! == WorkspaceRuns{}
	// Different workspace keys are independent. Compare multiplicities
	// across keys and exact order inside each individual hook sequence.
	assert log.gone.sorted() == expected.gone.sorted()
	assert log.hooks == expected.hooks
	assert !sweep_snapshot(host)!.docs.keys().any(it.starts_with('workspace/') || workspace_job(it))
}

fn test_pi_workspace_removal_callbacks() ! {
	for i, expected in sweep_trace()!.cases {
		sweep_compare(i, expected)!
		println('Workspace removal | ' + expected.name)
	}
}

fn test_workspace_removal_partial_sweep_archive_retry_and_quiet_pass() ! {
	ctx := context.background()
	expected := sweep_trace()!.retry
	mut log := &SweepLog{}
	host := sweep_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	team := sweep_space(t, 'pi', 'Team', 'test.area')!
	inner := sweep_space(t, team, 'Inner', 'test.area')!
	leaf := sweep_space(t, inner, 'Leaf', 'test.leaf')!
	log.names = {
		team:  'team'
		inner: 'inner'
		leaf:  'leaf'
	}
	t.call('setArchived', '{"workspace":"' + leaf + '","parent":"' + inner + '","archived":true}', ctx)!
	t.cut_workspace(team, ctx)!
	recorder := fn [mut log, team, inner] (id string, kind string) ! {
		log.cleared << [log.names[id], if id == team { kind } else { '' }]
		if id == inner && log.cleared.len == 2 { return error('fail before leaf clear') }
	}
	assert jobs.step_before_clear(ctx, recorder)!
	assert jobs.step_before_clear(ctx, recorder)!
	assert 'workspace/' + leaf !in sweep_snapshot(host)!.docs && 'workspace/' + inner in sweep_snapshot(host)!.docs
	assert host.count('pi.things.archived-swept')! == 0
	sweep_drain(jobs)!
	assert jobs.runs(ctx)! == WorkspaceRuns{ remove: 1 }
	log.now += expected.delays[0] - 1
	assert !jobs.step(ctx)!
	log.now++
	assert jobs.step_before_clear(ctx, recorder)!
	assert jobs.step_before_clear(ctx, recorder)!
	assert log.cleared == expected.cleared && host.count('pi.things.archived-swept')! == expected.swept
	calls := host.thing_calls()!
	first := MakeKind{
		name:           'test.a'
		workspace_gone: fn [mut log, team, calls] (id string, _ context.Context) ! {
			if id != team { return }
			log.hooks << ['a', 'team']
			if log.hooks.len == 1 { return error('failed first') }
			if log.hooks.len == 3 {
				calls.run('other', id, fn () !string { return 'updated' })!
			}
		}
	}
	second := PendingWorkspace{
		name:           'test.b'
		workspace_gone: fn [mut log, team] (id string, _ context.Context) ! {
			if id == team { log.hooks << ['b', 'team'] }
		}
	}
	t.bind_make_kind(first, ctx)!
	t.bind_pending_workspace(second, ctx)!
	sweep_drain(jobs)!
	assert jobs.reports()!.map(it.kind) == ['pi.things.remove', 'pi.things.gone']
	assert jobs.runs(ctx)! == WorkspaceRuns{ gone: 1 }
	log.now += expected.delays[1] - 1
	assert !jobs.step(ctx)!
	log.now++
	assert jobs.step(ctx)!
	assert log.hooks == expected.hooks
	assert host.count('pi.things.cleanup-reruns')! == expected.reruns && calls.size()! == 0
	assert jobs.runs(ctx)! == WorkspaceRuns{}
}

fn interrupted_sweep(notify bool, log &SweepLog) !(Host, string) {
	ctx := context.background()
	mut server := sweep_host(log)!
	mut id := ''
	for i in 0 .. 5 {
		host := server
		t := host.things_store(ctx)!
		jobs := t.workspace_jobs()!
		if i == 0 {
			id = sweep_space(t, 'pi', 'Team', 'test.area')!
			sweep_remove(t, id)!
			if notify {
				assert jobs.step(ctx)!
			}
		}
		if notify {
			t.bind_make_kind(MakeKind{
				name:           'test.fail'
				workspace_gone: fn [host] (_ string, _ context.Context) ! {
					host.crash()!
				}
			}, ctx)!
			if _ := jobs.step(ctx) {
				assert false
			}
		} else {
			if _ := jobs.step_before_clear(ctx, fn [host] (_ string, _ string) ! {
				host.crash()!
			}) {
				assert false
			}
		}
		if _ := jobs.runs(ctx) {
			assert false
		}
		server = host.restart()!
		host.close()!
	}
	return server, id
}

fn test_workspace_interrupted_sweep_needs_another_process() ! {
	ctx := context.background()
	expected := sweep_trace()!
	log := &SweepLog{}
	host, id := interrupted_sweep(false, log)!
	defer { host.close() or {} }
	jobs := host.things_store(ctx)!.workspace_jobs()!
	assert jobs.step(ctx)!
	assert jobs.reports()!.map(it.kind) == ['job_interrupted']
	host.reload_people(ctx)!
	fresh := host.things_store(ctx)!
	fresh.bind_make_kind(MakeKind{ name: 'test.later' }, ctx)!
	blocked := fresh.workspace_jobs()!
	assert !blocked.step(ctx)! && blocked.runs(ctx)! == WorkspaceRuns{ remove: 1 }
	mut counts := [blocked.runs(ctx)!.gone]
	next := host.restart()!
	defer { next.close() or {} }
	active := next.things_store(ctx)!.workspace_jobs()!
	assert active.step(ctx)!
	counts << active.runs(ctx)!.gone
	assert counts == expected.sweep_gate && gone_prefix + id in sweep_snapshot(next)!.docs
	sweep_drain(active)!
	assert active.runs(ctx)! == WorkspaceRuns{}
}

fn test_workspace_interrupted_notification_waits_for_a_new_contribution() ! {
	ctx := context.background()
	expected := sweep_trace()!
	log := &SweepLog{}
	host, id := interrupted_sweep(true, log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	calls := chan string{cap: 3}
	steady := MakeKind{
		name:           'test.first'
		workspace_gone: fn [calls, host] (workspace string, c context.Context) ! {
			calls <- workspace
			if calls.len == 1 { host.reload_people(c)! }
		}
	}
	other := MakeKind{
		name:           'test.second'
		workspace_gone: fn (_ string, _ context.Context) ! {
			assert false
		}
	}
	t.bind_make_kinds([steady, other], [], ctx)!
	assert jobs.step(ctx)!
	assert jobs.reports()!.map(it.kind) == ['job_interrupted']
	sweep_drain(jobs)!
	assert jobs.runs(ctx)! == WorkspaceRuns{ gone: 1 }
	mut counts := [calls.len]
	host.reload_people(ctx)!
	bound := host.things_store(ctx)!
	bound.bind_make_kinds([steady, other], [], ctx)!
	resume := bound.workspace_jobs()!
	assert !resume.step(ctx)!
	counts << calls.len
	bound.bind_make_kinds([steady], [], ctx)!
	if _ := resume.step(ctx) {
		assert false
	}
	counts << calls.len
	again := host.things_store(ctx)!
	again.bind_make_kind(steady, ctx)!
	last := again.workspace_jobs()!
	assert last.runs(ctx)! == WorkspaceRuns{ gone: 1 }
	assert last.step(ctx)!
	counts << calls.len
	assert counts == expected.gone_gate
	received := [<-calls, <-calls]
	assert received == [id, id]
	assert last.runs(ctx)! == WorkspaceRuns{} && host.thing_calls()!.size()! == 0
}

fn test_workspace_retire_waits_for_its_maker_and_retries_after_restart() ! {
	ctx := context.background()
	mut log := &SweepLog{}
	host := sweep_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	kind := PendingWorkspace{
		name:  'test.room'
		setup: WorkspaceSetup{
			prepare: fn (_ MakePreparation, _ context.Context) ![]WorkspacePart {
				return []WorkspacePart{}
			}
			deleted: fn [mut log] (id string, _ context.Context) ! {
				log.gone << id
				if log.gone.len == 1 { return error('retry retirement') }
			}
		}
	}
	t.bind_pending_workspace(kind, ctx)!
	room := sweep_space(t, 'pi', 'Studio', 'test.room')!
	sweep_remove(t, room)!
	t.bind_pending_workspaces([], ctx)!
	j := t.workspace_jobs()!
	sweep_drain(j)!
	assert j.runs(ctx)! == WorkspaceRuns{ retire: 1 } && log.gone.len == 0
	t.bind_pending_workspace(kind, ctx)!
	assert j.step(ctx)!
	assert j.reports()!.map(it.kind) == ['pi.things.retire']
	assert !j.step(ctx)!
	next := host.restart()!
	defer { next.close() or {} }
	u := next.things_store(ctx)!
	u.bind_pending_workspace(kind, ctx)!
	fresh := u.workspace_jobs()!
	assert fresh.step(ctx)!
	assert log.gone == [room, room] && fresh.runs(ctx)! == WorkspaceRuns{}
}

fn test_workspace_authority_loss_and_host_cancellation_never_acknowledge() ! {
	ctx := context.background()
	mut log := &SweepLog{}
	host := sweep_host(log)!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	room := sweep_space(t, 'pi', 'Team', 'test.area')!
	sweep_remove(t, room)!
	assert jobs.step(ctx)!
	mut parent := context.background()
	child, cancel := context.with_cancel(mut parent)
	t.bind_make_kind(MakeKind{
		name:            'test.later'
		workspace_owner: 'test-later'
		workspace_gone:  fn [mut log, cancel] (id string, _ context.Context) ! {
			log.gone << id
			if log.gone.len == 1 { log.allowed = false }
			if log.gone.len == 2 { cancel() }
		}
	}, ctx)!
	if _ := jobs.step(ctx) {
		assert false
	}
	assert jobs.runs(ctx)!.gone == 1 && log.gone.len == 1
	if _ := jobs.step(ctx) {
		assert false
	}
	assert log.gone.len == 1
	log.allowed = true
	if _ := jobs.step(child) {
		assert false
	}
	assert jobs.runs(ctx)!.gone == 1 && log.gone.len == 2
	sweep_drain(jobs)!
	assert log.gone == [room, room, room] && jobs.runs(ctx)! == WorkspaceRuns{}
	assert jobs.reports()!.len == 0
}

fn test_workspace_background_worker_progresses_beside_a_blocked_hook() ! {
	ctx := context.background()
	host := sweep_host(&SweepLog{})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	one := sweep_space(t, 'pi', 'First', 'test.area')!
	two := sweep_space(t, 'pi', 'Second', 'test.area')!
	entered := chan string{cap: 4}
	release := chan bool{cap: 1}
	t.bind_make_kind(MakeKind{
		name:           'test.later'
		workspace_gone: fn [one, entered, release] (id string, _ context.Context) ! {
			entered <- id
			if id == one {
				select {
					_ := <-release {
					}
					15 * time.second {
						return error('timed out')
					}
				}
			}
		}
	}, ctx)!
	jobs.start(ctx)!
	jobs.start(ctx)!
	for id in [one, two] {
		sweep_remove(t, id)!
		select {
			value := <-entered {
				assert value == id
			}
			10 * time.second {
				assert false, 'missing background callback'
			}
		}
	}
	mut deadline := time.new_stopwatch()
	for jobs.runs(ctx)! != WorkspaceRuns{ gone: 1 } {
		if deadline.elapsed() > 10 * time.second { return error('independent job blocked') }
		time.sleep(5 * time.millisecond)
	}
	assert !jobs.step(ctx)!
	release <- true
	for jobs.runs(ctx)! != WorkspaceRuns{} {
		if deadline.elapsed() > 12 * time.second { return error('worker did not finish') }
		time.sleep(5 * time.millisecond)
	}
	assert entered.len == 0 && host.thing_calls()!.size()! == 0
}

fn sweep_next(signal chan string) !string {
	select {
		id := <-signal {
			return id
		}
		10 * time.second {
			return error('missing removal signal')
		}
	}
	return error('removal channel closed')
}

// Pi test/things/jobs.test.ts:938,968. Hold the call across both hook
// runs. The moved board remains live in Pi, in the same real directory.
fn test_workspace_automatic_cleanup_repeats_both_hooks_after_a_held_call() ! {
	ctx := context.background()
	host := test_server(Options{
		recording: true
		plugins:   [people_plugin(PeopleConfig{ user: 'Ann' })!]
	})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	gone := chan string{cap: 4}
	deleted := chan string{cap: 4}
	t.bind_pending_workspace(PendingWorkspace{
		name:           'test.room'
		workspace_gone: fn [gone] (id string, _ context.Context) ! { gone <- id }
		setup:          WorkspaceSetup{
			prepare: fn (_ MakePreparation, _ context.Context) ![]WorkspacePart {
				return []WorkspacePart{}
			}
			deleted: fn [deleted] (id string, _ context.Context) ! { deleted <- id }
		}
	}, ctx)!
	room := sweep_space(t, 'pi', 'Room', 'test.room')!
	board := thing_json(t.call('make', '{"kind":"test.board","workspace":"' + room + '","name":"Board","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	calls := host.thing_calls()!
	events := chan string{cap: 2}
	open := chan string{cap: 1}
	spawn fn [calls, board, room, events, open] () {
		value := calls.run(board, room, fn [events, open] () !string {
			events <- 'held'
			return sweep_next(open)!
		}) or { 'failed' }
		events <- value
	}()
	assert sweep_next(events)! == 'held'
	t.call('move', '{"from":"' + room + '","workspace":"pi","thing":"' + board + '"}', ctx)!
	sweep_remove(t, room)!
	assert sweep_next(gone)! == room && sweep_next(deleted)! == room
	jobs := t.workspace_jobs()!
	assert jobs.runs(ctx)! == WorkspaceRuns{ gone: 1, retire: 1 }
	open <- 'finished'
	assert sweep_next(events)! == 'finished'
	assert sweep_next(gone)! == room && sweep_next(deleted)! == room
	timer := time.new_stopwatch()
	for jobs.runs(ctx)! != WorkspaceRuns{} {
		if timer.elapsed() > 10 * time.second { return error('workspace hooks still running') }
		time.sleep(5 * time.millisecond)
	}
	assert host.count('pi.things.cleanup-reruns')! == 2 && calls.size()! == 0
	assert gone.len == 0 && deleted.len == 0
	item := field(sweep_snapshot(host)!.docs, 'thing/' + board)
	assert field(item.as_map(), 'workspace') == json2.Any('pi')
}

fn test_workspace_static_tombstone_and_archived_child_survive_process_handoff() ! {
	ctx := context.background()
	host := test_server(Options{
		recording: true
		plugins:   [people_plugin(PeopleConfig{
			user:           'Ann'
			workspace_jobs: true
			workspaces:     ['team', 'inner', 'outside']
			parents:        {
				'inner': 'team'
			}
		})!]
	})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	leaf := sweep_space(t, 'inner', 'Leaf', 'test.leaf')!
	t.call('setArchived', '{"workspace":"inner","parent":"team","archived":true}', ctx)!
	sweep_remove(t, 'team')!
	assert t.workspace_jobs()!.step(ctx)!
	before := sweep_snapshot(host)!
	assert 'workspace/' + leaf !in before.docs && gone_prefix + leaf in before.docs
	host.crash()!
	next := host.restart()!
	defer { next.close() or {} }
	fresh := next.things_store(ctx)!
	assert fresh.sweep_workspace_cuts(ctx)! == 0
	jobs := fresh.workspace_jobs()!
	sweep_drain(jobs)!
	assert next.count('pi.things.archived-swept')! == 1
	done := sweep_snapshot(next)!
	assert 'removed/team' in done.docs && 'removed/inner' in done.docs
	assert jobs.runs(ctx)! == WorkspaceRuns{} && 'removed/outside' !in done.docs
	if _ := sweep_space(fresh, 'inner', 'Should fail', 'test.leaf') {
		assert false
	}
	sweep_space(fresh, 'outside', 'Allowed', 'test.leaf')!
}

fn test_workspace_invalid_job_never_visits_a_live_workspace_or_cycle() ! {
	ctx := context.background()
	host := sweep_host(&SweepLog{})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	team := sweep_space(t, 'pi', 'Team', 'test.area')!
	inner := sweep_space(t, team, 'Inner', 'test.area')!
	other := sweep_space(t, 'pi', 'Other', 'test.area')!
	sweep_remove(t, team)!
	key := sweep_prefix + team
	state := sweep_snapshot(host)!
	for i in 0 .. 6 {
		mut row := field(state.docs, key).as_map().clone()
		mut nodes := field(row, 'nodes').as_map().clone()
		mut child := field(nodes, inner).as_map().clone()
		match i {
			0 { child['parent'] = inner }
			1 { nodes[other] = json2.Any(child) }
			2 { nodes['pi'] = json2.Any(child) }
			3 { row['crashes'] = 5 }
			4 { row['archived'] = 'false' }
			else { child['kind'] = 'test.unknown' }
		}
		nodes[inner] = json2.Any(child)
		row['nodes'] = json2.Any(nodes)
		put := {
			key: json2.Any(row)
		}
		chord.commit(host.runtime.dirs.state, record_scope, directory_object, sweep_snapshot(host)!.revision,
			rand.uuid_v4(), digest(json2.Any(put)), put, [])!
		if _ := jobs.step_before_clear(ctx, fn (_ string, _ string) ! {
			assert false
		}) {
			assert false
		}
		after := sweep_snapshot(host)!
		assert 'workspace/' + other in after.docs && 'workspace/' + inner in after.docs
	}
}

fn test_workspace_removal_timings() ! {
	if os.getenv('HASHISH_SWEEP_BENCH') != '1' { return }
	ctx := context.background()
	host := sweep_host(&SweepLog{})!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	jobs := t.workspace_jobs()!
	hook := fn (_ string, _ context.Context) ! {}
	t.bind_make_kinds([MakeKind{ name: 'test.first', workspace_gone: hook },
		MakeKind{ name: 'test.second', workspace_gone: hook }], [], ctx)!
	mut cut := []i64{}
	mut drain := []i64{}
	for i in 0 .. 33 {
		team := sweep_space(t, 'pi', 'Team', 'test.area')!
		inner := sweep_space(t, team, 'Inner', 'test.area')!
		sweep_space(t, inner, 'Leaf', 'test.leaf')!
		mut timer := time.new_stopwatch()
		sweep_remove(t, team)!
		elapsed := timer.elapsed().nanoseconds()
		timer.restart()
		sweep_drain(jobs)!
		finished := timer.elapsed().nanoseconds()
		assert jobs.runs(ctx)! == WorkspaceRuns{}
		if i >= 3 {
			cut << elapsed
			drain << finished
		}
	}
	for phase, samples in {
		'cut':   cut
		'drain': drain
	} {
		ns := samples.sorted()
		println(phase + ' ' + json2.encode({
			'samples': i64(ns.len)
			'p50Ns':   ns[14]
			'p95Ns':   ns[28]
			'maxNs':   ns.last()
		}))
	}
}
