module testing

import context
import hashish.internal.contracts
import json2
import os
import time

struct RecoveryTrace {
	revision     string
	vectors      []string
	cases        []RecoveryCase
	retired      []RemovalPoint
	sweeps       []SweepPoint
	windows      []StartWindow
	handoffs     []HandoffPoint
	compositions []HandoffPoint
}

struct RecoveryCase {
	title  string
	events []RecoveryEvent
}

struct RecoveryEvent {
	session string
	reload  bool
	whole   bool
	seq     i64
	run     string
	busy    int
	active  int
	wake    i64
	message i64
	answer  i64
	worker  string
	current []string
	reply   string
	behind  i64
	state   WorkState
}

struct WorkState {
	incarnation string
	seq         i64
	run         string
	busy        int
	active      int
	wake        i64
	message     i64
	answer      i64
	pending     int
}

struct RemovalPoint {
	title    string
	kept     bool
	row      bool
	attempts int
}

struct SweepPoint {
	listed  []string
	failed  bool
	failing []string
	removed []string
	kept    []string
}

struct HandoffPoint {
	title      string
	reports    []RecoveryEvent
	operations []string
}

struct StartWindow {
	title    string
	reports  []RecoveryEvent
	archived []string
	listed   []string
	started  []string
	removed  []string
	peak     int
}

fn recovery_trace() !RecoveryTrace {
	trace := json2.decode[RecoveryTrace]($embed_file('@VMODROOT/hashish/testing/testdata/pi-session-recovery.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.vectors.len == 152 && trace.cases.len == 8 && trace.retired.len == 5
	assert trace.sweeps.len == 3 && trace.windows.len == 5 && trace.handoffs.len == 3
	assert trace.compositions.len == 4
	return trace
}

fn (e RecoveryEvent) packet() SessionReport {
	return SessionReport{
		whole:           e.whole
		seq:             e.seq
		run:             e.run
		busy:            if e.busy == -1 { ?int(none) } else { ?int(e.busy) }
		active:          if e.active == -1 { ?bool(none) } else { ?bool(e.active == 1) }
		wake_at:         if e.wake == -1 { ?i64(none) } else { ?i64(e.wake) }
		last_message_at: e.message
		answered_at:     e.answer
	}
}

fn observed_point(w SessionWork) WorkState {
	return WorkState{w.incarnation, w.seq, w.run, w.busy, int(w.active), w.wake_at, w.last_message_at, w.answered_at, int(w.pending())}
}

struct RecoveryRig {
	current chan string = chan string{cap: 4}
	events  chan string = chan string{cap: 128}
	starts  chan string = chan string{cap: 32}
	gate    chan bool   = chan bool{cap: 32}
	deny    chan string = chan string{cap: 1}
	stops   chan string = chan string{cap: 64}
	hooks   chan string = chan string{cap: 64}
	block   bool
}

fn recovery_host() !Host {
	return test_server(Options{
		plugins: [
			people_plugin(PeopleConfig{ session_agents: true, session_cleanups: ['test.cleanup'] })!,
			Plugin{ name: 'pi.runner' },
			Plugin{ name: 'pi.sessions' },
			Plugin{ name: 'test.cleanup' },
			Plugin{ name: 'test.wrap' },
		]
	})!
}

fn recovery_session(t TestThings, name string) !string {
	raw := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.session","name":' + json2.encode(name) +
		',"input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', context.background())!
	return thing_json(raw)!.str()
}

fn recovery_remove(t TestThings, id string) ! {
	t.call('removeWorkspace', '{"workspace":"' + id + '"}', context.background())!
}

fn (r RecoveryRig) denied(what string) bool {
	select {
		value := <-r.deny {
			r.deny <- value
			return value == what
		}
		else {
			return false
		}
	}
	return false
}

fn (r RecoveryRig) files(h Host) !WorkerFiles {
	return h.worker_files(WorkerStops{
		stop:  fn [r] (session string) ! {
			r.stops <- session
			if r.denied(session) { return error('private stop detail') }
		}
		drain: fn [r] (_ string) ! {
			if r.denied('drain') { return error('private drain detail') }
		}
	})!
}

fn (r RecoveryRig) callbacks() SessionHooks {
	return SessionHooks{
		current: fn [r] (_ string) string {
			select {
				next := <-r.current {
					return next
				}
				else {
					return 'w1'
				}
			}
			return ''
		}
		notice:  fn [r] (kind string, id string) { r.events <- kind + '/' + id }
		start:   fn [r] (session string, ctx context.Context) ! {
			r.starts <- session
			if r.block {
				mut current := ctx
				cancelled := current.done()
				select {
					_ := <-r.gate {
					}
					_ := <-cancelled {
						return error(unavailable)
					}
					20 * time.second {
						return error('start timed out')
					}
				}
			}
			if r.denied('start') { return error('private worker detail') }
		}
		cleanup: [SessionCleanup{
			owner: 'test.cleanup'
			run:   fn [r] (session string, _ context.Context) ! {
				r.hooks <- session
				if r.denied('cleanup') { return error('private cleanup detail') }
			}
		}]
	}
}

fn recovery_read(ch chan string) !string {
	select {
		item := <-ch {
			return item
		}
		20 * time.second {
			return error('No session event before timeout')
		}
	}
	return ''
}

fn (r RecoveryRig) expect(expected string) ! {
	value := recovery_read(r.events)!
	assert value == expected
}

fn (r RecoveryRig) serve(h Host, t TestThings) !WorkerFiles {
	files := r.files(h)!
	t.serve_sessions(files, r.callbacks())!
	return files
}

fn recovery_folder(files WorkerFiles, session string) ! {
	root := os.join_path(files.root, session)
	os.mkdir(root, mode: 0o700)!
	os.write_file(os.join_path(root, 'work.txt'), session)!
}

fn recovery_version(t TestThings) !int {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.load(false)!.before.revision
}

fn work_reporter(h Host, t TestThings, session string, worker string) !SessionPublisher {
	return t.session_publisher('Bearer ' + h.token('worker', session)!, worker)!
}

fn test_pinned_restart_and_report_sequences() ! {
	trace := recovery_trace()!
	for vector in trace.vectors {
		n := vector.split(' ').map(it.i64())
		assert n.len == 6 && n[5] >= 0
		assert contracts.session_report_fence(n[1] == 1, n[0] == 1, n[2] == 1, n[3], n[4]) == n[5]
	}
	ctx := context.background()
	mut count := 0
	for trial in trace.cases {
		mut h := recovery_host()!
		defer { h.close() or {} }
		mut t := h.things_store(ctx)!
		id := recovery_session(t, 'Report')!
		r := RecoveryRig{}
		r.serve(h, t)!
		r.expect('ready/')!
		for step in trial.events {
			if step.reload {
				h = h.restart()!
				t = h.things_store(ctx)!
				r.serve(h, t)!
				r.expect('ready/')!
				continue
			}
			for incarnation in step.current { r.current <- incarnation }
			before := recovery_version(t)!
			reply := work_reporter(h, t, id, step.worker)!.report(step.packet(), ctx)!
			assert reply.kind == step.reply && reply.seq == step.behind, trial.title
			assert r.current.len == 0
			assert recovery_version(t)! == before + int(step.reply == 'applied')
			saved := t.session_record(id, ctx)!
			assert !saved.retiring && observed_point(saved.work) == step.state, trial.title
			count++
		}
		assert r.starts.len == 0 && r.stops.len == 0 && r.events.len == 0
	}
	assert count == 34
	println('Pi recovery matched 152 fence decisions and 34 reports including a replacement during commit.')
}

fn test_start_pass_recovers_work_without_starting_on_report() ! {
	ctx := context.background()
	trace := recovery_trace()!
	for window in trace.windows {
		h := recovery_host()!
		t := h.things_store(ctx)!
		first := RecoveryRig{}
		files := first.serve(h, t)!
		first.expect('ready/')!
		mut names := map[string]string{}
		mut ids := map[string]string{}
		for event in window.reports {
			id := recovery_session(t, event.session)!
			names[id] = event.session
			ids[event.session] = id
			writer := work_reporter(h, t, id, 'w1')!
			assert writer.report(event.packet(), ctx)!.kind == 'applied'
			recovery_folder(files, id)!
		}
		for name in window.archived {
			t.call('setArchived', '{"parent":"pi","workspace":"' + ids[name] + '","archived":true}', ctx)!
		}
		assert first.starts.len == 0 && first.events.len == 0
		for name in window.listed { recovery_folder(files, name)! }
		if window.peak == 4 { h.crash()! }
		next := h.restart()!
		defer { next.close() or {} }
		store := next.things_store(ctx)!
		r := RecoveryRig{ block: window.peak == 4 }
		storage := r.serve(next, store)!
		for name in window.removed { r.expect('swept/' + name)! }
		mut actual := []string{}
		if r.block {
			for _ in 0 .. window.peak {
				actual << names[recovery_read(r.starts)!] or { return error('unknown start') }
			}
			assert r.starts.len == 0
			for _ in window.started { r.gate <- true }
		}
		for _ in actual.len .. window.started.len {
			actual << names[recovery_read(r.starts)!] or { return error('unknown start') }
		}
		mut notices := []string{}
		for _ in window.started {
			message := recovery_read(r.events)!
			assert message.starts_with('started/')
			notices << names[message.all_after('/')] or { return error('unknown worker') }
		}
		r.expect('ready/')!
		assert actual.sorted() == window.started && notices.sorted() == window.started, window.title
		assert r.starts.len == 0 && r.events.len == 0
		assert storage.stored(ctx)! == ids.values().sorted()
		next.close()!
	}
	println('Five Pi start passes matched. Idle and archived work stayed on disk. Seven pending sessions ran with four starts held.')
}

fn test_pinned_sweep_isolates_failures_and_preserves_live_storage() ! {
	ctx := context.background()
	trace := recovery_trace()!
	h := recovery_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	id := recovery_session(t, 'Live')!
	for i, row in trace.sweeps {
		r := RecoveryRig{}
		files := r.files(h)!
		if i == 0 {
			for name in row.listed {
				recovery_folder(files, if name == 'live' { id } else { name })!
			}
		}
		if row.failed {
			other := recovery_host()!
			defer { other.close() or {} }
			store := other.things_store(ctx)!
			base := r.files(other)!
			recovery_folder(base, 'gone')!
			broken := WorkerFiles{
				...base
				before_list: fn () ! {
					return error('private listing error')
				}
			}
			store.serve_sessions(broken, r.callbacks())!
			r.expect('list_failed/')!
			r.expect('ready/')!
			assert base.stored(ctx)! == row.kept && r.stops.len == 0
			continue
		}
		for name in row.failing { r.deny <- name }
		t.serve_sessions(files, r.callbacks())!
		mut removed := []string{}
		mut failed := []string{}
		for _ in 0 .. row.removed.len + row.failing.len {
			message := recovery_read(r.events)!
			if message.starts_with('swept/') {
				removed << message.all_after('/')
			} else {
				assert message.starts_with('sweep_failed/')
				failed << message.all_after('/')
			}
		}
		r.expect('ready/')!
		assert failed == row.failing && removed == row.removed
		actual := files.stored(ctx)!.map(if it == id { 'live' } else { it }).sorted()
		assert actual == row.kept
		assert os.read_file(os.join_path(files.root, id, 'work.txt'))! == id
	}
	println('Pi sweep matched failed listing, partial removal and retry.')
}

fn retirement_point(t TestThings, r RecoveryRig, id string, expected RemovalPoint, attempts int) ! {
	ctx := context.background()
	record := t.session_record(id, ctx)!
	assert record.retiring == expected.row && (record.agent != '') == expected.row, expected.title
	assert r.stops.len + attempts == expected.attempts
}

fn test_pinned_session_removal_and_retries_after_crash() ! {
	ctx := context.background()
	trace := recovery_trace()!
	for i in [0, 1, 3] {
		h := recovery_host()!
		defer { h.close() or {} }
		t := h.things_store(ctx)!
		r := RecoveryRig{}
		files := r.serve(h, t)!
		r.expect('ready/')!
		id := recovery_session(t, 'Robot')!
		writer := work_reporter(h, t, id, 'w1')!
		assert writer.report(SessionReport{ whole: true, seq: 1, busy: 2 }, ctx)!.kind == 'applied'
		agent := t.session_record(id, ctx)!.agent
		if i == 1 { r.deny <- id }
		if i == 3 {
			recovery_folder(files, id)!
			r.deny <- 'cleanup'
		}
		recovery_remove(t, id)!
		if i == 0 {
			r.expect('retired/' + id)!
			retirement_point(t, r, id, trace.retired[i], 0)!
			assert r.hooks.len == 1 && files.stored(ctx)!.len == 0
			assert writer.report(SessionReport{ seq: 2 }, ctx)!.kind == 'gone'
			continue
		}
		r.expect('cleanup_failed/' + id)!
		r.expect('retry/')!
		retirement_point(t, r, id, trace.retired[i], 0)!
		assert (id in files.stored(ctx)!) == trace.retired[i].kept
		assert r.hooks.len == int(i == 3)
		row := t.session_record(id, ctx)!
		assert row.agent == agent && row.work.busy == 2
		assert writer.report(SessionReport{ seq: 2 }, ctx)!.kind == 'gone'
		assert t.server_session_access(id, 'worker:' + id)!.agent_thing == ''
		h.crash()!
		next := h.restart()!
		defer { next.close() or {} }
		store := next.things_store(ctx)!
		fresh := RecoveryRig{}
		base := fresh.serve(next, store)!
		fresh.expect('ready/')!
		fresh.expect('retired/' + id)!
		assert fresh.starts.len == 0 && fresh.hooks.len == 1
		assert recovery_read(fresh.hooks)! == id
		retirement_point(store, fresh, id, trace.retired[i + 1], 1)!
		assert base.stored(ctx)!.len == 0
		if _ := writer.report(SessionReport{ seq: 3 }, ctx) {
			assert false
		}
	}
	println('Five Pi retirement states matched. The worker stop and the cleanup failure each recovered on a fresh host.')
}

fn test_runner_admission_and_report_integrity() ! {
	ctx := context.background()
	h := recovery_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	id := recovery_session(t, 'One')!
	second := recovery_session(t, 'Two')!
	r := RecoveryRig{}
	foreign := recovery_host()!
	defer { foreign.close() or {} }
	files := r.files(h)!
	hooks := r.callbacks()
	if _ := t.serve_sessions(r.files(foreign)!, hooks) {
		assert false
	}
	if _ := t.serve_sessions(files, SessionHooks{ ...hooks, cleanup: [] }) {
		assert false
	}
	if _ := work_reporter(h, t, id, 'w1') {
		assert false
	}
	t.serve_sessions(files, hooks)!
	r.expect('ready/')!
	for token in ['Bearer wrong', 'Bearer ' + h.token('person', id)!,
		'Bearer ' + foreign.token('worker', id)!, 'Bearer ' + h.token('worker', 'unknown')!] {
		if _ := t.session_publisher(token, 'w1') {
			assert false
		}
	}
	writer := work_reporter(h, t, id, 'w1')!
	base := recovery_version(t)!
	for packet in [SessionReport{ whole: true, seq: 0 },
		SessionReport{ whole: true, seq: 1, busy: -2 },
		SessionReport{ whole: true, seq: 1, wake_at: -1 },
		SessionReport{ whole: true, seq: 1, run: 'invented' },
		SessionReport{ whole: true, seq: 1, answered_at: 9007199254740992 }] {
		if _ := writer.report(packet, ctx) {
			assert false
		}
	}
	assert recovery_version(t)! == base
	assert writer.report(SessionReport{ whole: true, seq: 1, last_message_at: 20, answered_at: 10, active: true }, ctx)!.kind == 'applied'
	assert writer.report(SessionReport{ seq: 2, last_message_at: 5, answered_at: 3 }, ctx)!.kind == 'applied'
	work := t.session_record(id, ctx)!.work
	assert work.active && work.last_message_at == 20 && work.answered_at == 10
	assert t.session_record(second, ctx)!.work.seq == 0
	assert r.starts.len == 0
	t.unserve_sessions()!
	if _ := writer.report(SessionReport{ seq: 3 }, ctx) {
		assert false
	}
	if _ := t.session_publisher('Bearer ' + h.token('worker', id)!, 'w1') {
		assert false
	}
	r.serve(h, t)!
	r.expect('started/' + id)!
	r.expect('ready/')!
	if _ := writer.report(SessionReport{ seq: 3 }, ctx) {
		assert false
	}
	assert t.session_record(id, ctx)!.work == work
	println('Rejected foreign storage, missing cleanup, unsigned and replaced workers, and invalid work reports.')
}

fn test_new_runner_progresses_during_an_abandoned_listing() ! {
	ctx := context.background()
	h := recovery_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	id := recovery_session(t, 'Live')!
	r := RecoveryRig{}
	base := r.serve(h, t)!
	r.expect('ready/')!
	writer := work_reporter(h, t, id, 'w1')!
	assert writer.report(SessionReport{ whole: true, seq: 1, wake_at: 42 }, ctx)!.kind == 'applied'
	recovery_folder(base, id)!
	recovery_folder(base, 'gone')!
	inside := chan string{cap: 1}
	release := chan bool{cap: 1}
	defer { release <- true }
	blocked := WorkerFiles{
		...base
		before_list: fn [inside, release] () ! {
			inside <- 'entered'
			select {
				_ := <-release {
				}
				30 * time.second {
					return error('listing blocked')
				}
			}
		}
	}
	t.serve_sessions(blocked, r.callbacks())!
	assert recovery_read(inside)! == 'entered'
	fresh := RecoveryRig{}
	fresh.serve(h, t)!
	fresh.expect('swept/gone')!
	fresh.expect('started/' + id)!
	fresh.expect('ready/')!
	assert base.stored(ctx)! == [id]
	assert r.starts.len == 0 && r.stops.len == 0
	println('A replacement runner swept and resumed before the previous listing returned.')
}

fn test_failed_cleanup_retries_in_place_and_keeps_other_work_moving() ! {
	ctx := context.background()
	h := recovery_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	a := recovery_session(t, 'Failed')!
	b := recovery_session(t, 'Working')!
	r := RecoveryRig{}
	files := r.files(h)!
	for id in [a, b] { recovery_folder(files, id)! }
	recovery_remove(t, a)!
	recovery_remove(t, b)!
	r.deny <- a
	t.serve_sessions(files, r.callbacks())!
	r.expect('ready/')!
	r.expect('cleanup_failed/' + a)!
	r.expect('retired/' + b)!
	r.expect('retry/')!
	assert t.session_record(a, ctx)!.retiring
	assert t.session_record(b, ctx)!.agent == ''
	assert files.stored(ctx)! == [a]
	assert recovery_read(r.hooks)! == b
	_ := <-r.deny
	r.expect('retired/' + a)!
	assert recovery_read(r.hooks)! == a
	assert files.stored(ctx)!.len == 0 && r.starts.len == 0
	assert t.session_record(a, ctx)!.agent == ''
	println('A failed stop kept its directory. Another session retired before the scheduled retry.')
}

fn test_recovered_session_write_timings() ! {
	ctx := context.background()
	h := recovery_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	id := recovery_session(t, 'Measure')!
	r := RecoveryRig{}
	r.serve(h, t)!
	r.expect('ready/')!
	assert work_reporter(h, t, id, 'w1')!.report(SessionReport{ whole: true, seq: 1, active: true }, ctx)!.kind == 'applied'
	next := h.restart()!
	defer { next.close() or {} }
	store := next.things_store(ctx)!
	r.serve(next, store)!
	r.expect('started/' + id)!
	r.expect('ready/')!
	writer := work_reporter(next, store, id, 'w1')!
	mut saved := []i64{cap: 100}
	mut behind := []i64{cap: 100}
	for i in 2 .. 102 {
		packet := SessionReport{ seq: i, last_message_at: i }
		started := time.new_stopwatch()
		assert writer.report(packet, ctx)!.kind == 'applied'
		saved << started.elapsed().microseconds()
		repeat := time.new_stopwatch()
		assert writer.report(packet, ctx)!.kind == 'behind'
		behind << repeat.elapsed().microseconds()
	}
	assert store.session_record(id, ctx)!.work.seq == 101
	println(json2.encode({
		'commit_us':    saved
		'duplicate_us': behind
	}))
}

fn test_pinned_lookup_failure_replacement_and_absence() ! {
	for index, point in recovery_trace()!.handoffs {
		h := recovery_host()!
		defer { h.close() or {} }
		ctx := context.background()
		t := h.things_store(ctx)!
		id := recovery_session(t, 'Working')!
		r := RecoveryRig{}
		base := r.serve(h, t)!
		r.expect('ready/')!
		assert work_reporter(h, t, id, 'w1')!.report(point.reports[0].packet(), ctx)!.kind == 'applied'
		events := chan string{cap: 16}
		release := chan bool{cap: 1}
		defer { release <- true }
		next := WorkerFiles{
			...base
			before_list: fn [events] () ! {
				events <- 'sweep'
			}
		}
		hooks := SessionHooks{
			...r.callbacks()
			start: fn [events, id] (session string, _ context.Context) ! {
				if session != id { return error('wrong session') }
				events <- 'start'
			}
		}
		match index {
			0 {
				attempt := chan bool{cap: 1}
				attempt <- true
				flaky := SessionHooks{
					...hooks
					resolve: fn [attempt] (_ context.Context) !bool {
						select {
							_ := <-attempt {
								return error('runner unavailable')
							}
							else {
							}
						}
						return true
					}
					notice:  fn [r, events] (key string, target string) {
						if key == 'retry' { events <- 'retry' }
						r.events <- key + '/' + target
					}
				}
				t.serve_sessions(next, flaky)!
				r.expect('retry/')!
			}
			1 {
				waiting := chan string{cap: 1}
				old := WorkerFiles{
					...base
					before_list: fn [events, waiting, release] () ! {
						events <- 'sweep'
						waiting <- 'held'
						select {
							_ := <-release {
							}
							30 * time.second {
								return error('listing blocked')
							}
						}
					}
				}
				t.serve_sessions(old, hooks)!
				assert recovery_read(waiting)! == 'held'
				t.serve_sessions(next, hooks)!
			}
			2 {
				missing := SessionHooks{
					...hooks
					resolve: fn (_ context.Context) !bool { return false }
					notice:  fn [r, events] (key string, target string) {
						if key == 'absent' { events <- 'absent' }
						r.events <- key + '/' + target
					}
				}
				t.serve_sessions(next, missing)!
				r.expect('absent/')!
				assert work_reporter(h, t, id, 'w1')!.report(point.reports[1].packet(), ctx)!.kind == 'applied'
				assert events.len == 1
				t.serve_sessions(next, hooks)!
			}
			else {
				assert false
			}
		}
		r.expect('started/' + id)!
		r.expect('ready/')!
		mut seen := []string{}
		for events.len > 0 { seen << recovery_read(events)! }
		assert seen == point.operations
		assert t.session_record(id, ctx)!.work.seq == point.reports.last().seq
	}
	println('Three Pi runner handoffs matched. A failed lookup retried. A replacement and a newly available runner swept before starting.')
}

fn test_pinned_worker_root_and_composed_stores() ! {
	ctx := context.background()
	for index, point in recovery_trace()!.compositions[..3] {
		h := recovery_host()!
		defer { h.close() or {} }
		t := h.things_store(ctx)!
		r := RecoveryRig{}
		base := r.serve(h, t)!
		r.expect('ready/')!
		wrap := h.wrapped_worker_files('test.wrap', base.stops)!
		assert base.root != wrap.root
		wrapped := SessionHooks{ ...r.callbacks(), wraps: [wrap] }
		mut actual := []string{}
		if index == 1 {
			assert point.reports.len == 0
			t.serve_sessions(base, wrapped)!
			r.expect('ready/')!
			id := recovery_session(t, 'Elsewhere')!
			recovery_folder(wrap, id)!
			recovery_remove(t, id)!
			r.expect('retired/' + id)!
			assert wrap.stored(ctx)!.len == 0
			actual << 'remove:elsewhere'
			recovery_folder(base, 'local-orphan')!
			recovery_folder(wrap, 'elsewhere-orphan')!
			mut list := base.stored(ctx)!
			list << wrap.stored(ctx)!
			actual << 'list:' + list.join(',')
			t.serve_sessions(base, wrapped)!
			for _ in list {
				event := recovery_read(r.events)!
				assert event.starts_with('swept/')
				actual << 'remove:' + event.all_after('/')
			}
			r.expect('ready/')!
			assert wrap.stored(ctx)!.len == 0 && base.stored(ctx)!.len == 0
		} else {
			assert point.reports.len == 1
			id := recovery_session(t, 'Working')!
			event := point.reports[0]
			assert work_reporter(h, t, id, 'w1')!.report(event.packet(), ctx)!.kind == 'applied'
			assert r.starts.len == 0
			for turn in 0 .. (if index == 2 { 2 } else { 1 }) {
				mut list := base.stored(ctx)!
				if turn == 1 {
					recovery_folder(wrap, 'wrap-orphan')!
					list << wrap.stored(ctx)!
				}
				actual << 'list:' + list.join(',')
				// Same base and stop hooks. Only the wrapper changes.
				t.serve_sessions(base, if turn == 0 { r.callbacks() } else { wrapped })!
				if turn == 1 {
					r.expect('swept/wrap-orphan')!
					assert wrap.stored(ctx)!.len == 0
					actual << 'remove:wrap-orphan'
				}
				r.expect('started/' + id)!
				assert recovery_read(r.starts)! == id
				actual << 'start:' + event.session
				r.expect('ready/')!
			}
		}
		assert actual == point.operations, point.title
	}
	println('Matched the shared worker report, two private stores and replacement of the wrapper alone.')
}

fn test_pinned_retried_start_during_replacement_listing() ! {
	point := recovery_trace()!.compositions[3]
	h := recovery_host()!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	id := recovery_session(t, 'Working')!
	r := RecoveryRig{}
	base := r.serve(h, t)!
	r.expect('ready/')!
	assert work_reporter(h, t, id, 'w1')!.report(point.reports[0].packet(), ctx)!.kind == 'applied'
	recovery_folder(base, id)!
	events := chan string{cap: 16}
	refuse := chan bool{cap: 2}
	release := chan bool{cap: 2}
	defer {
		refuse <- true
		release <- true
	}
	old := WorkerFiles{ ...base, before_list: fn [events] () ! { events <- 'old:sweep' } }
	before := SessionHooks{
		...r.callbacks()
		start: fn [events, refuse, id] (session string, _ context.Context) ! {
			if id != session { return error(unavailable) }
			events <- 'old:route'
			_ := <-refuse
			return error('withdrawn')
		}
	}
	t.serve_sessions(old, before)!
	mut actual := [recovery_read(events)!, recovery_read(events)!]
	next := WorkerFiles{
		...base
		before_list: fn [events, release] () ! {
			events <- 'next:sweep'
			_ := <-release
		}
	}
	after := SessionHooks{
		...r.callbacks()
		start: fn [events, id] (session string, _ context.Context) ! {
			if id != session { return error(unavailable) }
			events <- 'next:route'
			return error('recorded')
		}
	}
	t.serve_sessions(next, after)!
	actual << recovery_read(events)!
	refuse <- true
	// The retry must get through while the next listing is still paused.
	actual << recovery_read(events)!
	r.expect('start_failed/' + id)!
	release <- true
	actual << recovery_read(events)!
	r.expect('start_failed/' + id)!
	r.expect('ready/')!
	assert actual == point.operations
	assert events.len == 0 && r.stops.len == 0 && base.stored(ctx)! == [id]
	println('Retried a refused start on the replacement before its listing returned. No removal or stop ran.')
}

fn test_wrapper_approval_host_identity_and_failed_listing() ! {
	ctx := context.background()
	h := recovery_host()!
	defer { h.close() or {} }
	other := recovery_host()!
	defer { other.close() or {} }
	r := RecoveryRig{}
	base := r.files(h)!
	wrap := h.wrapped_worker_files('test.wrap', base.stops)!
	foreign := other.wrapped_worker_files('test.wrap', base.stops)!
	if _ := h.wrapped_worker_files('unknown', base.stops) {
		assert false
	}
	t := h.things_store(ctx)!
	for stores in [[base], [wrap, wrap], [foreign]] {
		if _ := t.serve_sessions(base, SessionHooks{ ...r.callbacks(), wraps: stores }) {
			assert false
		}
	}
	if _ := t.serve_sessions(wrap, r.callbacks()) {
		assert false
	}
	recovery_folder(base, 'orphan')!
	broken := WorkerFiles{ ...wrap, before_list: fn () ! { return error('private listing failure') } }
	t.serve_sessions(base, SessionHooks{ ...r.callbacks(), wraps: [broken] })!
	r.expect('list_failed/')!
	r.expect('ready/')!
	assert r.stops.len == 0 && base.stored(ctx)! == ['orphan']
	println('Refused an unknown, repeated or foreign worker store. Failed listings left local data intact.')
}
