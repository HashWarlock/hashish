module testing

import json2
import os
import time

@[heap]
struct RetireLog {
mut:
	tasks   []ThingTask
	allowed bool = true
}

fn retirement_server(log &RetireLog) !Host {
	return test_server(Options{
		recording: true
		plugins:   [
			Plugin{ name: 'pi.things' },
			Plugin{ name: 'demo.kind', approved: fn [log] () bool { return log.allowed } },
			Plugin{ name: 'demo.records' },
			Plugin{ name: 'demo.notes' },
		]
	})
}

fn install_retirement(jobs ThingJobs, owner string, rev int, hook ThingHook) !int {
	return jobs.reload(owner, rev, fn [hook] () ![]ThingHook { return [hook] })
}

fn test_retirements_skip_absent_handlers_and_recheck_authority() ! {
	mut log := &RetireLog{}
	host := retirement_server(log)!
	defer { host.close() or {} }
	jobs := host.thing_jobs()!
	assert host.thing_jobs()!.runs()! == 0
	if _ := jobs.retire('unknown', 'card', 'one') {
		assert false
	}
	if _ := jobs.retire('demo.kind', 'card', 'one', owners: ['demo.notes', 'demo.notes']) {
		assert false
	}
	if _ := jobs.retire('demo.kind', 'card', 'one', owners: ['unknown']) {
		assert false
	}
	if _ := jobs.advance(-1) {
		assert false
	}
	if _ := jobs.advance(86400001) {
		assert false
	}
	id := jobs.retire('demo.kind', 'card', 'one', owners: ['demo.notes'])!
	assert id == jobs.retire('demo.kind', 'post', 'one')!
	assert !jobs.step()!
	second := jobs.retire('demo.kind', 'post', 'two')!
	assert jobs.runs()! == 2
	post := thing_hook('post', fn [mut log] (task ThingTask) ! { log.tasks << task })!
	assert install_retirement(jobs, 'demo.kind', 0, post)! == 1
	if _ := install_retirement(jobs, 'demo.kind', 0, post) {
		assert false
	}
	if _ := jobs.reload('demo.kind', 1, fn [post] () ![]ThingHook { return [post, post] }) {
		assert false
	}
	if _ := jobs.reload('demo.kind', 1, fn () ![]ThingHook { return error('sensitive') }) {
		assert false
	} else {
		assert !err.msg().contains('sensitive')
	}
	assert jobs.step()!
	assert jobs.step()!
	assert !jobs.step()!
	assert jobs.runs()! == 1 && log.tasks.map(it.id) == [second]
	card := thing_hook('card', fn [mut log] (task ThingTask) ! {
		log.tasks << task
		if log.tasks.len == 2 { log.allowed = false }
	})!
	assert install_retirement(jobs, 'demo.kind', 1, card)! == 2
	if _ := jobs.step() {
		assert false
	}
	if _ := jobs.step() {
		assert false
	}
	assert log.tasks.len == 2 && jobs.runs()! == 1
	if _ := install_retirement(jobs, 'demo.kind', 2, post) {
		assert false
	}
	log.allowed = true
	assert jobs.step()!
	assert !jobs.step()!
	assert log.tasks.map(it.id) == [second, id, id]
	cleanup := thing_cleanup(fn [mut log] (task ThingTask) ! { log.tasks << task })
	assert install_retirement(jobs, 'demo.notes', 0, cleanup)! == 1
	assert jobs.step()!
	assert log.tasks.last().cleanup && log.tasks.last().owner == 'demo.notes'
	assert jobs.step()!
	assert !jobs.step()!
	assert jobs.runs()! == 0 && jobs.reports()!.len == 0
	assert host.count('pi.things.retire.attempts')! == 3
	host.close()!
	if _ := jobs.step() {
		assert false
	}
	absent := test_server(Options{})!
	defer { absent.close() or {} }
	if _ := absent.thing_jobs() {
		assert false
	}
}

struct RetirementTrace {
	revision string
	crashes  int
	reports  []string
	gates    []bool
	calls    []string
	delays   []int
	attempts []int
	target   string
}

fn retirement_reference() !RetirementTrace {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-thing-recovery.json').to_string()
	trace := json2.decode[RetirementTrace](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	return trace
}

fn interrupted_five_times(source RetirementTrace) !Host {
	log := &RetireLog{}
	mut server := retirement_server(log)!
	mut id := ''
	for i in 0 .. source.crashes {
		host := server
		jobs := host.thing_jobs()!
		token := 'Bearer ' + host.token('person', 'owner')!
		assert host.authenticate(token) != none
		if i == 0 {
			id = jobs.retire('demo.kind', 'card', source.target, owners: [
				'demo.records',
				'demo.notes',
			])!
		}
		assert jobs.retire('demo.kind', 'other', source.target)! == id
		hook := thing_hook('card', fn [host, id] (task ThingTask) ! {
			assert task.id == id && task.kind == 'card'
			host.crash()!
		})!
		install_retirement(jobs, 'demo.kind', 0, hook)!
		if _ := jobs.step() {
			assert false
		}
		if _ := jobs.runs() {
			assert false
		}
		if _ := host.authenticate(token) {
			assert false
		}
		server = host.restart()!
		host.close()!
	}
	return server
}

fn test_pi_retirement_chain_contribution_identity_and_persisted_gate() ! {
	source := retirement_reference()!
	host := interrupted_five_times(source)!
	defer { host.close() or {} }
	jobs := host.thing_jobs()!
	mut log := &RetireLog{}
	card := thing_hook('card', fn [mut log] (task ThingTask) ! { log.tasks << task })!
	cleanup := thing_cleanup(fn [mut log] (task ThingTask) ! { log.tasks << task })
	notes := thing_cleanup(fn [mut log, jobs, host] (task ThingTask) ! {
		log.tasks << task
		assert task.cleanup
		if task.attempts < 9 { return error('sensitive hook failure') }
		if log.tasks.len == 30 { jobs.reload_store()! }
		if log.tasks.len == 33 { host.crash()! }
	})
	install_retirement(jobs, 'demo.kind', 0, card)!
	install_retirement(jobs, 'demo.records', 0, cleanup)!
	install_retirement(jobs, 'demo.notes', 0, notes)!
	assert jobs.step()! // Transfer the key and wait for changed code.
	assert jobs.runs()! == 1 && log.tasks.len == 0
	reports := jobs.reports()!
	assert reports.map(it.kind) == source.reports
	assert jobs.reports()!.len == 0
	fresh := jobs.retire('demo.kind', 'card', source.target)!
	assert fresh != reports[0].id
	mut gates := [jobs.step()!]
	install_retirement(jobs, 'demo.kind', 1, card)!
	gates << jobs.step()!
	unrelated := thing_hook('other', fn (_ ThingTask) ! {
		assert false
	})!
	jobs.reload('demo.kind', 2, fn [card, unrelated] () ![]ThingHook { return [card, unrelated] })!
	gates << jobs.step()!
	install_retirement(jobs, 'pi.things', 0, cleanup)!
	gates << jobs.step()!
	assert log.tasks.len == 0
	changed := thing_cleanup(fn [mut log] (task ThingTask) ! { log.tasks << task })
	install_retirement(jobs, 'demo.records', 1, changed)!
	gates << jobs.step()!
	assert gates == source.gates
	for i, delay in source.delays {
		if i > 0 {
			assert jobs.step()!
		}
		assert jobs.step()!
		assert jobs.step()!
		assert !jobs.step()!
		assert jobs.reports()! == [ThingJobReport{'hook_failed', fresh, i + 1}]
		jobs.advance(delay - 1)!
		assert !jobs.step()!
		jobs.advance(1)!
	}
	// Lose the callback once on store reload and once on host loss. The
	// previous checkpoint permits each rerun with unchanged code.
	for _ in 0 .. 2 {
		assert jobs.step()!
		assert jobs.step()!
		if _ := jobs.step() {
			assert false
		}
	}
	next := host.restart()!
	defer { next.close() or {} }
	resumed := next.thing_jobs()!
	assert resumed.runs()! == 1
	install_retirement(resumed, 'demo.kind', 0, card)!
	install_retirement(resumed, 'demo.records', 0, changed)!
	install_retirement(resumed, 'demo.notes', 0, notes)!
	for _ in 0 .. 4 {
		assert resumed.step()!
	}
	assert !resumed.step()!
	assert resumed.runs()! == 0
	assert log.tasks.map(it.owner) == source.calls
	assert log.tasks.filter(it.owner == 'demo.notes').map(it.attempts) == source.attempts
	assert log.tasks.all(it.thing == source.target && it.id == fresh && it.kind == 'card')
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' {
		println('Matched ${source.crashes} crashes, ${source.calls.len} hook calls, ${source.delays.len} retry delays and ${gates.len} gate observations.')
	}
}

fn test_retirement_release_by_kind_and_fresh_process() ! {
	source := retirement_reference()!
	for change_kind in [true, false] {
		server := interrupted_five_times(source)!
		mut log := &RetireLog{}
		hook := thing_hook('card', fn [mut log] (task ThingTask) ! { log.tasks << task })!
		stalled := server.thing_jobs()!
		install_retirement(stalled, 'demo.kind', 0, hook)!
		assert stalled.step()!
		assert !stalled.step()!
		assert log.tasks.len == 0
		mut host := server
		if change_kind {
			new_hook := thing_hook('card', fn [mut log] (task ThingTask) ! { log.tasks << task })!
			install_retirement(stalled, 'demo.kind', 1, new_hook)!
		} else {
			server.crash()!
			host = server.restart()!
			server.close()!
			install_retirement(host.thing_jobs()!, 'demo.kind', 0, hook)!
		}
		active := host.thing_jobs()!
		assert active.step()!
		assert log.tasks.len == 1
		assert !active.step()! // Waiting for the owner's cleanup.
		host.close()!
		assert !os.exists(host.instance.tree.dirs.root)
	}
}

fn test_retirement_cost() ! {
	if os.getenv('HASHISH_TEST_THINGS_BENCH') != '1' { return }
	log := &RetireLog{}
	host := retirement_server(log)!
	defer { host.close() or {} }
	jobs := host.thing_jobs()!
	install_retirement(jobs, 'demo.kind', 0, thing_hook('card', fn (_ ThingTask) ! {})!)!
	mut samples := []i64{}
	for i in 0 .. 30 {
		clock := time.new_stopwatch()
		jobs.retire('demo.kind', 'card', 'card-${i}')!
		assert jobs.step()!
		assert jobs.step()!
		samples << clock.elapsed().nanoseconds()
		assert jobs.runs()! == 0
	}
	println(json2.encode({
		'retirement_ns': samples
	}))
}
