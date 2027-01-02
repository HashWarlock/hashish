module mcpclient

import hashish.internal.model
import json2
import os
import rand
import time

struct RouteCase {
	name string
	initial string
	action string
	desired string
	writer string
	generation i64
	denied bool
	revoked bool
	old bool
	outcome string
	phase int
	selected string
	signed bool
	marked bool
}

struct RouteSamples {
	revision string
	queues []string
	cases []RouteCase
}

@[heap]
struct PolicyProbe {
mut:
	rights SettingsRights = SettingsRights{generation: 1, editor: true, create: true}
	actions []string = ['keeper', 'source', 'recover', 'retire']
	calls int
	block int
	file i64 = 2
	provider SourceState
}

fn policy_choices() []ServerChoice {
	mut choices := []ServerChoice{}
	for url in ['https://a.example/mcp','https://b.example/mcp'] {
		choices << ServerChoice{Peer{id: 'docs', name: 'Docs', url: url}, Transport{kind: 'http', url: url}}
	}
	worker := Peer{id: 'docs', name: 'Docs', worker: 'ext.docs', worker_digest: model.sha('worker')}
	choices << ServerChoice{worker, Transport{kind: 'stdio', command: 'worker', args: ['--local'], folder: '/work'}}
	return choices
}

fn checked_routes(root string, mut probe PolicyProbe) !ServerSettings {
	target := SettingsTarget{model.sha('owner'), 'orders', '72451047-1223-4c22-9894-75245626b713', 'docs'}
	return server_settings(root, target, policy_choices(), SettingsPolicy{
		rights: fn [mut probe] (_ SettingsTarget) SettingsRights { return probe.rights }
		approve: fn [mut probe] (_ SettingsTarget, _ string) bool {
			probe.calls++
			return probe.block == 0 || probe.calls < probe.block
		}
		delegate: fn [mut probe] (_ SettingsTarget, action string) bool { return action in probe.actions }
		provider: fn [mut probe] (_ SettingsTarget) SourceState { return probe.provider }
		file: fn [mut probe] (_ SettingsTarget) i64 { return probe.file }
		work: fn (_ SettingsTarget, _ string) bool { return true }
	})!
}

fn route_true() bool { return true }

fn test_pinned_route_comparisons() ! {
	data := $embed_file('@VMODROOT/hashish/internal/mcpclient/testdata/pi-mcp-policy.json').to_string()
	f := json2.decode[RouteSamples](data)!
	assert f.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert f.cases.len == 20 && f.queues.len == 6
	root := os.join_path(os.temp_dir(), 'route-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	choices := policy_choices()
	keys := {'a': choices[0].key()!, 'b': choices[1].key()!, 'c': choices[2].key()!, '': ''}
	for i, ex in f.cases {
		path := os.join_path(root, i.str())
		os.mkdir(path, mode: 0o700)!
		mut probe := &PolicyProbe{}
		s := checked_routes(path, mut probe)!
		if ex.writer == 'source' {
			probe.rights = SettingsRights{...probe.rights, source: 'accounts'}
			probe.provider = SourceState{'accounts', 'test.plugin', keys['a'], 1, true, false}
			s.provision_source('test.plugin', 'files', keys['a'])!
			probe.provider = SourceState{...probe.provider, route: keys['b'], version: ex.generation}
		} else if ex.initial == 'pending' {
			s.prepare('files', keys['a'])!
		} else if ex.initial != 'gone' {
			s.provision('files', keys['a'])!
		}
		first := s.store.inspect()!
		if ex.initial.starts_with('marked') {
			changing := s.store.step(first, .mark, '', '', false, route_true)!
			if ex.initial == 'marked-after' { s.store.step(changing, .commit, '', keys['b'], false, route_true)! }
		}
		before := s.store.inspect()!
		probe.calls = 0
		probe.block = if ex.denied { 1 } else if ex.revoked { 2 } else { 0 }
		probe.rights = SettingsRights{...probe.rights, kept: ex.writer == 'keeper',
			source: if ex.writer == 'source' { 'accounts' } else { '' }}
		mut result := 'refused'
		mut signed := false
		match ex.action {
			'recover' {
				assert s.recover()!
				result = 'settled'
			}
			'signin' {
				// Exercise the real guard without accessing a personal keyring.
				if snap := s.snapshot() {
					req := SettingsRequest{...s.request(snap), route: keys[ex.desired]}
					signed = s.signable(snap, req)
					if signed { result = 'signed' }
					else if before.route != req.route { result = 'stale' }
				}
			}
			else {
				life := if ex.old { rand.uuid_v4() } else { before.life }
				result = s.change(RouteChange{life, before.revision, keys[ex.desired], ex.writer, ex.generation},
					chan int{}) or { 'refused' }
			}
		}
		after := s.store.inspect()!
		if ex.action != 'signin' { signed = first.phase == 3 && first.epoch == after.epoch }
		assert result == ex.outcome, ex.name
		assert after.phase == ex.phase && after.route == keys[ex.selected], ex.name
		assert signed == ex.signed, ex.name
		assert (before.revision != after.revision) == ex.marked, ex.name
		if ex.phase == 3 { assert after.fact == after.route }
	}
	println('PASS 20 pinned store comparisons across route changes, recovery and sign-in guards')
}

fn test_route_permissions_and_recreation() ! {
	root := os.join_path(os.temp_dir(), 'life-' + rand.uuid_v4())
	os.mkdir(root, mode: 0o700)!
	defer { os.rmdir_all(root) or {} }
	mut guard := &PolicyProbe{}
	s := checked_routes(root, mut guard)!
	choices := policy_choices()
	life := s.prepare('files', choices[0].key()!)!
	assert !s.recover()!
	if _ := s.selection() { assert false }
	mut activated := true
	s.activate(rand.uuid_v4()) or { activated = false }
	assert !activated
	s.activate(life)!
	before := s.selection()!
	edit := RouteChange{before.life, before.revision, choices[1].key()!, 'caller', 2}
	guard.actions = []
	if _ := s.recover() { assert false }
	mut removed := true
	s.retire(life) or { removed = false }
	assert !removed
	for who in ['source','keeper','unknown'] {
		if _ := s.change(RouteChange{...edit, writer: who}, chan int{}) { assert false }
	}
	guard.rights = SettingsRights{...guard.rights, inherited: true}
	if _ := s.selection() { assert false }
	if _ := s.change(edit, chan int{}) { assert false }
	guard.rights = SettingsRights{...guard.rights, inherited: false, kept: true}
	if _ := s.change(edit, chan int{}) { assert false }
	if _ := s.change(RouteChange{...edit, writer: 'keeper'}, chan int{}) { assert false }
	guard.rights = SettingsRights{...guard.rights, kept: false}
	assert s.selection()! == before
	signal := chan int{}
	signal.close()
	if _ := s.change(edit, signal) { assert false }
	assert s.selection()! == before
	guard.actions = ['retire']
	s.retire(life)!
	s.provision('new', choices[0].key()!)!
	assert s.change(edit, chan int{})! == 'gone'
	assert s.selection()!.life != before.life
	assert !s.signable(s.snapshot()!, before)
	println('PASS pending creation, writer delegation, inherited access, cancellation and retired life')
}

fn route_wait_count(lines RouteLines, wanted int) bool {
	mut state := lines.state
	for _ in 0 .. 1000 {
		state.gate.lock()
		queue := state.lines['a'] or { state.gate.unlock(); return false }
		size := queue.turns.len
		state.gate.unlock()
		if size == wanted { return true }
		time.sleep(time.millisecond)
	}
	return false
}

fn route_waiter(lines RouteLines, n int, signal chan int, out chan int) {
	lines.enter('a', signal) or { out <- -n; return }
	defer { lines.leave('a') }
	out <- n
}

fn route_result(out chan int) int {
	select {
		result := <-out { return result }
		3 * time.second { return 0 }
	}
	return 0
}

fn test_route_lines() ! {
	lines := RouteLines{}
	lines.enter('a', chan int{})!
	cancel := chan int{}
	out := chan int{cap: 3}
	spawn route_waiter(lines, 1, chan int{}, out)
	assert route_wait_count(lines, 1)
	spawn route_waiter(lines, 2, cancel, out)
	assert route_wait_count(lines, 2)
	spawn route_waiter(lines, 3, chan int{}, out)
	assert route_wait_count(lines, 3)
	lines.enter('b', chan int{})!
	lines.leave('b')
	cancel.close()
	assert route_result(out) == -2
	assert route_wait_count(lines, 2)
	lines.leave('a')
	assert route_result(out) == 1
	assert route_result(out) == 3
	lines.enter('a', chan int{})!
	lines.leave('a')
	assert lines.state.lines.len == 0
	println('PASS FIFO order, independent keys and cancellation while blocked')
}

@[heap]
struct RoundProbe {
mut:
	tries []string
	errors []string
	wakes int
	pauses int
	ok bool
}

fn run_recovery_round(queue RouteRecovery, done chan bool) {
	queue.round() or { done <- false; return }
	done <- true
}

fn test_route_pending_rounds() ! {
	mut log := &RoundProbe{}
	paused := chan int{cap: 1}
	resume := chan int{cap: 1}
	done := chan bool{cap: 1}
	queue := RouteRecovery{
		wake: fn [mut log] () { log.wakes++ }
		pause: fn [mut log, paused, resume] () {
			log.pauses++
			paused <- 1
			_ := <-resume
		}
		report: fn [mut log] (key string) { log.errors << key }
		recover: fn [mut log] (key string) !bool {
			log.tries << key
			if key == 'throws' && !log.ok { return error('read') }
			return log.ok
		}
	}
	queue.round()!
	assert log.tries.len == 0 && log.pauses == 0
	queue.pend('x')
	queue.pend('throws')
	spawn run_recovery_round(queue, done)
	assert route_result(paused) == 1
	queue.pend('y')
	queue.pend('x')
	log.ok = true
	resume <- 1
	finished := <-done
	assert finished
	assert log.errors == ['throws'] && log.pauses == 1
	log.tries.clear()
	queue.round()!
	assert log.tries.sorted() == ['throws','x','y']
	queue.round()!
	assert log.tries.len == 3 && log.pauses == 1 && log.wakes == 6
	queue.close()
	queue.pend('z')
	queue.round()!
	assert log.tries.len == 3
	println('PASS recovery pause, deduplication, retry after failure, empty round and shutdown')
}
