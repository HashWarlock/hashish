module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, str_field }
import json2
import time

struct PendingTrace {
	revision string
	cases    []PendingCase
}

struct PendingCase {
	file  string
	title string
	line  int
	steps []PendingStep
}

struct PendingStep {
	op    string
	value string
}

fn pending_source() !PendingTrace {
	return json2.decode[PendingTrace]($embed_file('testdata/pending_makes.json').to_string(),
		strict: true
	)!
}

struct PendingProbe {
	wrote     chan bool        = chan bool{cap: 2}
	gone      chan string      = chan string{cap: 2}
	local     chan bool        = chan bool{cap: 1}
	entered   chan PendingCall = chan PendingCall{cap: 16}
	preparing chan string      = chan string{cap: 2}
	deleted   chan string      = chan string{cap: 8}
	gate      chan bool        = chan bool{cap: 2}
	reply     chan bool        = chan bool{cap: 8}
	aborted   chan string      = chan string{cap: 12}
	close     chan bool        = chan bool{cap: 2}
}

@[heap]
struct PendingClock {
mut:
	now i64 = 1735689600000
}

fn pending_host(mut clock PendingClock) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'Ann'
			now:  fn [mut clock] () i64 {
				return clock.now
			}
		})!]
	})
}

fn pending_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn pending_field(name string) string {
	if name == '' { return request_empty_schema }
	return '{"type":"object","properties":{"' + name + '":{"type":"string"}},"required":["' + name + '"],"additionalProperties":false}'
}

fn (p PendingProbe) hook(line int, failure string) PendingHook {
	return PendingHook{
		failure: failure
		run:     fn [p, line] (call PendingCall, ctx context.Context) ! {
			p.entered <- call
			if line == 487 {
				select {
					_ := <-p.reply {
						p.wrote <- true
					}
					12 * time.second {
						return error('blocked late write')
					}
				}
				return
			}
			mut scope := ctx
			stop := scope.done()
			select {
				ok := <-p.reply {
					if !ok { return error('private synthetic exception') }
					if line == 530 {
						p.wrote <- true
						if p.local.len > 0 {
							_ := <-p.local
							p.local <- true
						}
					}
				}
				_ := <-stop {
					p.aborted <- call.thing
					if line in [993, 1010, 1029] {
						select {
							_ := <-p.close {
							}
							12 * time.second {
								return error('close timeout')
							}
						}
					}
					return error('aborted')
				}
				12 * time.second {
					return error('hook timeout')
				}
			}
		}
	}
}

fn (p PendingProbe) bind(t TestThings, line int, replacement bool, ctx context.Context) ! {
	mut items := []MakeKind{}
	mut spaces := []PendingWorkspace{}
	if line == 138 {
		remove := fn [p] (id string, _ context.Context) ! { p.deleted <- id }
		spaces << PendingWorkspace{
			name:  'test.room'
			hook:  p.hook(line, 'room failed')
			setup: WorkspaceSetup{
				prepare: fn [p] (arg MakePreparation, _ context.Context) ![]WorkspacePart {
					p.preparing <- arg.thing
					return [WorkspacePart{ kind: 'test.fixture', name: 'Agent', fixed: true, input: '{"text":"a"}' }]
				}
				deleted: remove
			}
		}
		items << MakeKind{
			name:         'test.fixture'
			input_schema: pending_field('text')
			making:       fn [p] (prep MakePreparation, _ context.Context) ! {
				p.preparing <- prep.thing
				select {
					_ := <-p.gate {
					}
					12 * time.second {
						return error('fixture timeout')
					}
				}
			}
			deleted:      remove
		}
	} else if line == 487 {
		items << MakeKind{
			name:    'test.slow'
			pending: p.hook(line, 'slow')
			deleted: fn [p] (id string, _ context.Context) ! {
				if p.wrote.len > 0 { _ := <-p.wrote }
				p.deleted <- id
			}
		}
	} else if line == 530 {
		items << MakeKind{
			name:           'test.mover'
			pending:        p.hook(line, 'try again')
			workspace_gone: fn [p] (id string, _ context.Context) ! {
				if p.local.len > 0 { _ := <-p.local }
				p.gone <- id
			}
		}
	} else if line == 594 {
		items << MakeKind{
			name:         'test.upgraded'
			input_schema: pending_field(if replacement {
				'folder'
			} else {
				'path'
			})
			pending:      p.hook(line, 'not yet')
		}
	} else if line == 863 {
		if replacement {
			items << MakeKind{ name: 'test.samename', pending: p.hook(line, 'wrong kind') }
		} else {
			spaces << PendingWorkspace{ name: 'test.samename', input_schema: pending_field('address'), hook: p.hook(line, 'waits for the next registration') }
		}
	} else if line >= 663 {
		name := if line >= 785 { 'test.after' } else { 'test.studio' }
		if !replacement {
			failure := if line in [812, 943] {
				'tried again later'
			} else {
				"the studio's work after its make failed"
			}
			spaces << PendingWorkspace{ name: name, hook: p.hook(line, failure) }
		}
	} else if !replacement {
		kind := MakeKind{ name: 'test.seeded', input_schema: pending_field('text').replace('"required":["text"]', '"required":[]'), pending: p.hook(line, 'the seed could not be made') }
		if line in [102, 183, 208, 262] {
			items << MakeKind{
				...kind
				making:  fn [p, line] (prep MakePreparation, _ context.Context) ! {
					p.preparing <- prep.thing
					if line in [102, 183] {
						select {
							_ := <-p.gate {
							}
							12 * time.second {
								return error('preparation timeout')
							}
						}
					}
				}
				deleted: fn [p] (id string, _ context.Context) ! { p.deleted <- id }
			}
		} else {
			items << kind
		}
	}
	t.bind_make_kinds(items, [], ctx)!
	t.bind_pending_workspaces(spaces, ctx)!
}

fn pending_get(input chan string) !string {
	select {
		id := <-input {
			return id
		}
		10 * time.second {
			return error('missing job signal')
		}
	}
	return error('unreachable')
}

fn pending_args(raw string, ids map[string]string) !map[string]json2.Any {
	mut args := thing_args(raw)!
	for key in ['thing', 'workspace', 'from', 'parent'] {
		value := str_field(args, key)
		if value in ids { args[key] = ids[value] }
	}
	return args
}

fn pending_idle(t TestThings, ctx context.Context) ! {
	timer := time.new_stopwatch()
	for timer.elapsed() < 10 * time.second {
		if t.pending_stats(ctx)!.running == 0 && t.pending_make_cleanup(ctx)!.len == 0 { return }
		time.sleep(time.millisecond)
	}
	return error('job still running')
}

fn pending_step(t TestThings, ctx context.Context) !int {
	d := t.service.directory or { return error(unavailable) }
	return d.pending_turn(ctx)!
}

fn (p PendingProbe) deliver(t TestThings, args map[string]json2.Any, ctx context.Context) !PendingCall {
	assert pending_step(t, ctx)! == 0
	select {
		got := <-p.entered {
			assert got.thing == str_field(args, 'thing')
			assert got.workspace == str_field(args, 'workspace')
			assert got.parent == str_field(args, 'parent')
			assert thing_json(got.by)! == field(args, 'by')
			if 'input' in args {
				assert thing_json(got.input)! == field(args, 'input')
			} else {
				assert got.input == ''
			}
			return got
		}
		10 * time.second {
			return error('callback not delivered')
		}
	}
	return error('unreachable')
}

// Cancel after registration and key allocation but before the first
// durable journal. The public call must release its claim on this path.
fn (p PendingProbe) refuse_start(t TestThings, raw string, ctx context.Context) ! {
	mut base := ctx
	mut scope, cancel := context.with_cancel(mut base)
	kind := MakeKind{
		name:         'test.seeded'
		input_schema: pending_field('text')
		runs:         URLPreparation{
			own_url: 'https://a.test/'
			prepare: fn [cancel] (_ MakePreparation, _ context.Context) !string {
				cancel()
				return 'null'
			}
		}
		making:       fn [p] (prep MakePreparation, _ context.Context) ! {
			p.preparing <- prep.thing
		}
		deleted:      fn [p] (id string, _ context.Context) ! { p.deleted <- id }
	}
	t.bind_make_kinds([kind], [], ctx)!
	if _ := t.call('make', raw, scope) {
		assert false
	}
	assert t.keyed_activity(ctx)!.claims == 0 && p.preparing.len == 0 && p.deleted.len == 0
	assert t.pending_make_cleanup(ctx)!.len == 0
}

fn pending_get_count(h Host, prefix string) !int {
	return pending_snapshot(h)!.docs.keys().filter(it.starts_with(prefix)).len
}

fn replay_pending(c PendingCase) ! {
	line := c.line
	println('Running pending case ' + line.str())
	ctx := context.background()
	mut clock := &PendingClock{}
	mut h := pending_host(mut clock)!
	defer { h.close() or {} }
	mut t := h.things_store(ctx)!
	p := PendingProbe{}
	p.bind(t, line, false, ctx)!
	mut ids := map[string]string{}
	reports := t.pending_abort_reports(ctx)!
	mut events := []string{}
	mut retired := []string{}
	mut old := chan string{cap: 1}
	mut active := ''
	mut delayed := 0
	mut changed := false
	mut refused := false
	mut deleted := 0
	for n, s in c.steps {
		next := if n + 1 < c.steps.len { c.steps[n + 1].op } else { '' }
		match s.op {
			'workspace', 'make' {
				mut args := pending_args(s.value, ids)!
				alias := str_field(args, 'thing')
				args.delete('thing')
				raw := encode(args)
				if line == 262 {
					p.refuse_start(t, raw, ctx)!
					refused = true
					continue
				}
				if line in [102, 138, 183] {
					prior := t
					method := if s.op == 'make' { 'make' } else { 'makeWorkspace' }
					spawn fn [prior, raw, old, ctx, method] () {
						result := prior.call(method, raw, ctx) or { err.msg() }
						old <- result
					}()
					id := pending_get(p.preparing)!
					assert directory_id(id)
					ids[alias] = id
					assert 'preparing/' + id in pending_snapshot(h)!.docs
					continue
				}
				op := if s.op == 'make' { 'make' } else { 'makeWorkspace' }
				response := t.call(op, raw, ctx) or {
					assert line == 719 && next == 'refused' && err.msg() == 'invalid/leafHoldsNoWorkspaces', err.msg()
					refused = true
					continue
				}
				id := thing_json(response)!.str()
				assert directory_id(id) && id !in ids.values()
				ids[alias] = id
				if line == 530 && s.op == 'workspace' { p.local <- true }
				if line == 208 {
					assert pending_get(p.preparing)! == id
					doc := pending_snapshot(h)!.docs
					assert 'made/' + id in doc && 'thing/' + id in doc && 'preparing/' + id !in doc
				}
				if line == 863 {
					assert !encode(pending_snapshot(h)!.docs).contains('UNIQUE_INPUT_NOT_FOR_MADE')
				}
			}
			'restart' {
				h.crash()!
				if active != '' {
					assert pending_get(p.aborted)! == active
					active = ''
				}
				h = h.restart()!
				t = h.things_store(ctx)!
				p.bind(t, line, false, ctx)!
				delayed = 0
				if line in [102, 138] { t.start_pending_makes(ctx)! }
				if line == 286 && next == 'reload' {
					assert pending_step(t, ctx)! == 0
					assert pending_step(t, ctx)! > 0 && p.entered.len == 0
					stats := t.pending_stats(ctx)!
					assert stats.interrupted == 1 && stats.waits == 1
					assert t.made_pending(ctx)!.len == 1
				}
			}
			'deleted' {
				expected := ids[thing_json(s.value)!.str()]
				seen := pending_get(p.deleted)!
				deleted++
				if line == 487 {
					assert seen == expected
					if deleted == 1 {
						p.reply <- true
					} else {
						assert p.wrote.len == 0
					}
					active = ''
					continue
				}
				if line == 138 {
					retired << seen
					if deleted == 1 { continue }
					assert retired.sorted() == ids.values().sorted()
					assert pending_get_count(h, 'workspace/')! == 0
				} else {
					assert expected == seen
				}
				p.gate <- true
				assert pending_get(old)! == unavailable
				refused = true
				assert t.pending_stats(ctx)!.abandoned == deleted
				assert pending_snapshot(h)!.docs.keys().all(!it.starts_with('thing/'))
			}
			'refused' {
				assert refused
			}
			'deliver' {
				if delayed != 0 {
					clock.now += delayed
					delayed = 0
				}
				got := p.deliver(t, pending_args(s.value, ids)!, ctx)!
				active = got.thing
				if next == 'failure' {
					p.reply <- false
					pending_idle(t, ctx)!
					active = ''
				} else if next == '' {
					p.reply <- true
					pending_idle(t, ctx)!
					active = ''
				}
			}
			'failure' {
				rows := t.made_pending(ctx)!
				assert rows.len == 1
				row := thing_args(rows[0])!
				expected := thing_args(s.value)!
				assert field(row, 'attempts') == field(expected, 'attempts') && field(row, 'error') == field(expected, 'error'), encode(row)
				assert !encode(pending_snapshot(h)!.docs).contains('private synthetic exception')
			}
			'delay' {
				delay := s.value.int()
				assert pending_step(t, ctx)! == delay
				clock.now += delay - 1
				assert pending_step(t, ctx)! == 1 && p.entered.len == 0
				delayed = 1
			}
			'reload' {
				plugin := str_field(thing_args(s.value)!, 'name')
				if plugin == 'pi.things' {
					h.reload_people(ctx)!
					t = h.things_store(ctx)!
					p.bind(t, line, false, ctx)!
					t.start_pending_makes(ctx)!
					continue
				}
				changed = !changed && line != 286
				p.bind(t, line, changed, ctx)!
				if changed {
					clock.now += delayed
					delayed = 0
					assert pending_step(t, ctx)! > 0 && p.entered.len == 0
					assert t.pending_stats(ctx)!.waits == 1 && t.made_pending(ctx)!.len == 1
					if line == 594 {
						assert t.pending_stats(ctx)!.unreadable == 1
					}
				}
			}
			'archive' {
				if _ := t.call('setArchived', encode(pending_args(s.value, ids)!), ctx) {
					assert false
				}
				assert t.made_pending(ctx)!.len == 1
			}
			'remove', 'removeWorkspace' {
				if line == 443 {
					assert t.made_pending(ctx)!.len == 3
				}
				if next == 'deferred' {
					t.cut_workspace(str_field(pending_args(s.value, ids)!, 'workspace'), ctx)!
				} else {
					t.call(s.op, encode(pending_args(s.value, ids)!), ctx)!
				}
				if line == 1029 {
					assert pending_get(p.aborted)! == active
					h.stop()!
					active = ''
					continue
				}
				if active != '' && line !in [487, 530] {
					assert pending_get(p.aborted)! == active
					active = ''
				}
				if line == 443 {
					stats := t.pending_stats(ctx)!
					assert stats.removals == 1 && stats.removed == 3
				}
			}
			'part' {
				part := pending_args(s.value, ids)!
				assert str_field(part, 'kind') == 'test.fixture' && field(part, 'fixed') == json2.Any(true)
				assert str_field(part, 'name') == 'Agent' && str_field(part, 'workspace') == ids['id1']
				assert field(part, 'input') == thing_json('{"text":"a"}')!
				id := pending_get(p.preparing)!
				ids[str_field(part, 'thing')] = id
				assert pending_get_count(h, 'preparing/')! == 2
				assert pending_get_count(h, 'workspace/')! == 0
			}
			'move' {
				t.call('move', encode(pending_args(s.value, ids)!), ctx)!
			}
			'gone' {
				assert pending_get(p.gone)! == ids[thing_json(s.value)!.str()]
				p.reply <- false
				pending_idle(t, ctx)!
				active = ''
			}
			'deferred' {
				snap := pending_snapshot(h)!
				assert 'workspace/' + ids['id2'] in snap.docs && 'removed/' + ids['id2'] in snap.docs
				assert t.made_pending(ctx)!.len == 0
			}
			'report' {
				event := pending_get(reports)!
				assert event.contains(ids['id1']) && event.contains('pi.things.store ended')
				events << event
			}
			else {
				assert false, s.op
			}
		}
	}
	if line in [993, 1010, 1029] { p.close <- true }
	if line == 1029 {
		assert events.len == 2 && events[0].contains('cut') && events[1].contains('sweep')
		println('PASS pending make ' + line.str() + ' in ' + c.steps.len.str() + ' observations')
		return
	}
	if line == 530 {
		assert p.wrote.len == 1 && p.local.len == 0
	}
	if line in [812, 943] {
		assert pending_step(t, ctx)! > 0
		assert 'workspace/' + ids['id2'] in pending_snapshot(h)!.docs
		assert t.sweep_workspace_cuts(ctx)! == 1
		assert 'workspace/' + ids['id2'] !in pending_snapshot(h)!.docs
	}
	pending_idle(t, ctx)!
	if line in [418, 432, 443, 469, 731, 785, 993, 1010] {
		clock.now += 60001
		assert pending_step(t, ctx)! > 0
	}
	assert t.made_pending(ctx)!.len == 0 && t.pending_make_cleanup(ctx)!.len == 0
	assert p.entered.len == 0 && p.deleted.len == 0 && active == ''
	assert deleted == c.steps.filter(it.op == 'deleted').len
	println('PASS pending make ' + line.str() + ' in ' + c.steps.len.str() + ' observations')
}

fn test_pending_replay() ! {
	trace := pending_source()!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 28
	for c in trace.cases {
		assert c.file == 'test/things/pending-makes.test.ts'
	}
}

fn test_pending_callback_102() ! {
	replay_pending(pending_source()!.cases[0])!
}

fn test_pending_callback_138() ! {
	replay_pending(pending_source()!.cases[1])!
}

fn test_pending_callback_183() ! {
	replay_pending(pending_source()!.cases[2])!
}

fn test_pending_callback_208() ! {
	replay_pending(pending_source()!.cases[3])!
}

fn test_pending_callback_241() ! {
	replay_pending(pending_source()!.cases[4])!
}

fn test_pending_callback_262() ! {
	replay_pending(pending_source()!.cases[5])!
}

fn test_pending_callback_286() ! {
	replay_pending(pending_source()!.cases[6])!
}

fn test_pending_callback_359() ! {
	replay_pending(pending_source()!.cases[7])!
}

fn test_pending_callback_403() ! {
	replay_pending(pending_source()!.cases[8])!
}

fn test_pending_callback_418() ! {
	replay_pending(pending_source()!.cases[9])!
}

fn test_pending_callback_432() ! {
	replay_pending(pending_source()!.cases[10])!
}

fn test_pending_callback_443() ! {
	replay_pending(pending_source()!.cases[11])!
}

fn test_pending_callback_469() ! {
	replay_pending(pending_source()!.cases[12])!
}

fn test_pending_callback_487() ! {
	replay_pending(pending_source()!.cases[13])!
}

fn test_pending_callback_530() ! {
	replay_pending(pending_source()!.cases[14])!
}

fn test_pending_callback_594() ! {
	replay_pending(pending_source()!.cases[15])!
}

fn test_pending_callback_663() ! {
	replay_pending(pending_source()!.cases[16])!
}

fn test_pending_callback_678() ! {
	replay_pending(pending_source()!.cases[17])!
}

fn test_pending_callback_697() ! {
	replay_pending(pending_source()!.cases[18])!
}

fn test_pending_callback_719() ! {
	replay_pending(pending_source()!.cases[19])!
}

fn test_pending_callback_731() ! {
	replay_pending(pending_source()!.cases[20])!
}

fn test_pending_callback_785() ! {
	replay_pending(pending_source()!.cases[21])!
}

fn test_pending_callback_812() ! {
	replay_pending(pending_source()!.cases[22])!
}

fn test_pending_callback_863() ! {
	replay_pending(pending_source()!.cases[23])!
}

fn test_pending_callback_943() ! {
	replay_pending(pending_source()!.cases[24])!
}

fn test_pending_callback_993() ! {
	replay_pending(pending_source()!.cases[25])!
}

fn test_pending_callback_1010() ! {
	replay_pending(pending_source()!.cases[26])!
}

fn test_pending_callback_1029() ! {
	replay_pending(pending_source()!.cases[27])!
}

fn test_pending_background_worker_and_timings() ! {
	ctx := context.background()
	h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann' })!] })!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	notifications := chan string{cap: 64}
	t.bind_make_kinds([MakeKind{
		name:    'demo.dashboard'
		pending: PendingHook{
			run: fn [notifications] (c PendingCall, _ context.Context) ! {
				notifications <- c.thing
			}
		}
	}], [], ctx)!
	t.start_pending_makes(ctx)!
	t.start_pending_makes(ctx)!
	mut ready := []i64{}
	mut acknowledged := []i64{}
	for i in 0 .. 35 {
		arg := ServerMake{ kind: 'demo.dashboard', name: 'Delivery', workspace: 'pi', plugin: 'demo' }
		timer := time.new_stopwatch()
		id := t.make_registered(arg, ctx)!
		assert pending_get(notifications)! == id
		delivered := timer.elapsed().microseconds()
		pending_idle(t, ctx)!
		elapsed := timer.elapsed().microseconds()
		assert t.made_pending(ctx)!.len == 0
		if i >= 5 {
			ready << delivered
			acknowledged << elapsed
		}
	}
	stats := t.pending_stats(ctx)!
	assert stats.tries == 35 && stats.running == 0 && stats.failures == 0 && notifications.len == 0
	println('PASS automatic worker 35 independent deliveries with no duplicate or missing acknowledgement')
	println('Pending creation (microseconds) ' + json2.encode({
		'deliver': ready
		'settle':  acknowledged
	}))
}

fn test_pending_capped_delay_and_restored_guard() ! {
	ctx := context.background()
	mut clock := &PendingClock{}
	h := pending_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := PendingProbe{}
	p.bind(t, 359, false, ctx)!
	raw := '{"workspace":"pi","kind":"test.seeded","name":"New","input":{"text":"ok"},"by":{"kind":"plugin","plugin":"test.maker"}}'
	id := thing_json(t.call('make', raw, ctx)!)!.str()
	if _ := t.deliver_made(id, fn (_ MadeTask, _ context.Context) ! {}, ctx) {
		assert false
	}
	for n, delay in [1000, 2000, 4000, 8000, 16000, 32000, 60000, 60000, 60000] {
		assert pending_step(t, ctx)! == 0
		select {
			call := <-p.entered {
				assert call.thing == id && call.attempts == n
			}
			10 * time.second {
				return error('missing retry')
			}
		}
		assert pending_step(t, ctx)! > 0
		p.reply <- false
		pending_idle(t, ctx)!
		assert pending_step(t, ctx)! == delay
		clock.now += delay
	}
	token := t.begin_request_restore(ctx)!
	assert pending_step(t, ctx)! > 0
	t.end_request_restore(token, ctx)!
	assert pending_step(t, ctx)! == 0
	p.reply <- true
	pending_idle(t, ctx)!
	assert t.pending_stats(ctx)!.failures == 9 && t.made_pending(ctx)!.len == 0
	println('PASS nine retries, 60 second cap, duplicate suppression, manual delivery refusal and restore guard')
}

fn test_pending_workspace_parts_commit_and_refusal() ! {
	ctx := context.background()
	mut clock := &PendingClock{}
	h := pending_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := PendingProbe{}
	p.bind(t, 138, false, ctx)!
	p.gate <- true
	raw := '{"name":"Room","kind":"test.room","workspace":"pi","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}'
	created := thing_json(t.call('makeWorkspace', raw, ctx)!)!.str()
	assert pending_get(p.preparing)! == created
	child := pending_get(p.preparing)!
	snap := pending_snapshot(h)!
	assert 'workspace/' + created in snap.docs && 'thing/' + child in snap.docs
	assert snap.docs.keys().all(!it.starts_with('preparing/'))
	assert t.made_pending(ctx)!.len == 1
	if _ := t.call('move', '{"workspace":"pi","thing":"' + child + '","from":"' + created + '"}', ctx) {
		assert false
	}
	if _ := t.call('remove', '{"workspace":"' + created + '","thing":"' + child + '"}', ctx) {
		assert false
	}
	assert pending_snapshot(h)!.revision == snap.revision
	// Removing the part registration refuses a new composite. The
	// workspace preparation is undone, and the first pair survives.
	t.bind_make_kinds([], [], ctx)!
	if _ := t.call('makeWorkspace', raw, ctx) {
		assert false
	}
	refused := pending_get(p.preparing)!
	assert pending_get(p.deleted)! == refused
	assert t.pending_make_cleanup(ctx)!.len == 0
	assert pending_get_count(h, 'workspace/')! == 1 && pending_get_count(h, 'thing/')! == 1
	println('PASS composite commit, fixed placement and rollback on missing part registration')
}
