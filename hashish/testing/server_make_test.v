module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, str_field }
import json2
import time

const server_root = '01940e2a-0000-7000-8000-000000000001'
const kept_name = 'test.kept'
const url_name = 'test.made-server'
const kept_input = '{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"],"additionalProperties":false}'
const url_input = '{"type":"object","properties":{"host":{"type":"string"}},"required":["host"],"additionalProperties":false}'

struct ServerTrace {
	revision string
	root     string
	cases    []ServerCase
	vectors  []ServerVector
}

struct ServerVector {
	pi   string
	kind string
	key  string
	id   string
}

struct ServerCase {
	file   string
	line   int
	title  string
	steps  []ServerStep
	state  string
	waited bool
}

struct ServerStep {
	op      string
	args    string
	answer  string
	refused bool
}

fn server_trace() !ServerTrace {
	return json2.decode[ServerTrace]($embed_file('testdata/server_make.json').to_string(),
		strict: true
	)!
}

fn new_server_space(root string) !Host {
	return test_server(Options{ plugins: [people_plugin(PeopleConfig{ pi: root, user: 'Ann' })!] })
}

fn server_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

struct ServerEffect {
	event string
	id    string
	value string
}

struct ServerProbe {
	block_make   bool
	block_delete bool
	started      chan string       = chan string{cap: 2}
	release      chan bool         = chan bool{cap: 2}
	effects      chan ServerEffect = chan ServerEffect{cap: 256}
}

fn (p ServerProbe) pause(step string) ! {
	p.started <- step
	select {
		_ := <-p.release {
		}
		15 * time.second {
			return error('plugin gate timed out')
		}
	}
}

fn (p ServerProbe) expect(stage string) ! {
	select {
		got := <-p.started {
			assert got == stage
		}
		15 * time.second {
			return error(stage + ' never reached')
		}
	}
}

fn (p ServerProbe) kept() MakeKind {
	return MakeKind{
		name:         kept_name
		input_schema: kept_input
		making:       fn [p] (prep MakePreparation, _ context.Context) ! {
			n := field(thing_args(prep.input)!, 'n').int().str()
			p.effects <- ServerEffect{'making', prep.thing, n}
			if p.block_make { p.pause('making')! }
		}
		deleted:      fn [p] (id string, _ context.Context) ! {
			if p.block_delete { p.pause('deleting')! }
			p.effects <- ServerEffect{'deleted', id, ''}
		}
	}
}

fn (p ServerProbe) url_kind() MakeKind {
	return MakeKind{
		name:         url_name
		input_schema: url_input
		runs:         URLPreparation{
			own_url: 'https://own.test/'
			prepare: fn [p] (prep MakePreparation, _ context.Context) !string {
				host := str_field(thing_args(prep.input)!, 'host')
				p.effects <- ServerEffect{'prepare', prep.thing, host}
				return json2.encode({
					'url': 'https://' + host + '/'
				})
			}
		}
		making:       fn [p] (prep MakePreparation, _ context.Context) ! {
			p.effects <- ServerEffect{'run', prep.thing, prep.prepared}
			if p.block_make { p.pause('making')! }
		}
	}
}

struct ServerResult {
	response string
	failure  string
}

fn invoke_server(t TestThings, raw string, ctx context.Context) ServerResult {
	answer := t.call('make', raw, ctx) or { return ServerResult{ failure: err.msg() } }
	return ServerResult{ response: answer }
}

fn begin_server(t TestThings, raw string, ctx context.Context) chan ServerResult {
	done := chan ServerResult{cap: 1}
	spawn fn [t, raw, ctx, done] () {
		done <- invoke_server(t, raw, ctx)
	}()
	return done
}

fn server_result(done chan ServerResult) !ServerResult {
	select {
		got := <-done {
			return got
		}
		15 * time.second {
			return error('stalled server claim')
		}
	}
	return error('unreachable')
}

fn await_server(t TestThings, minimum u64, queued int, retiring int) ! {
	ctx := context.background()
	watch := time.new_stopwatch()
	for watch.elapsed() < 15 * time.second {
		a := t.keyed_activity(ctx)!
		if a.waits >= minimum && a.queued == queued && a.retiring + a.preparing == retiring {
			return
		}
		time.sleep(2 * time.millisecond)
	}
	return error('keyed claim did not advance')
}

struct ServerLog {
mut:
	events   []string
	data     map[string]int
	prepared []string
	making   []json2.Any
}

fn (mut log ServerLog) collect(p ServerProbe) ! {
	for p.effects.len > 0 {
		step := <-p.effects
		match step.event {
			'making' {
				assert step.id !in log.data
				log.events << 'making ' + step.value
				log.data[step.id] = step.value.int()
			}
			'deleted' {
				assert step.id in log.data
				log.events << 'deleted'
				log.data.delete(step.id)
			}
			'prepare' { log.prepared << step.value }
			'run' { log.making << thing_json(step.value)! }
			else {
				assert false
			}
		}
	}
}

fn bind_server_ids(raw string, ids map[string]string) string {
	mut s := raw
	for k, v in ids { s = s.replace(k, v) }
	return s
}

fn compare_server_result(s ServerStep, res ServerResult, mut ids map[string]string) ! {
	expected := thing_json(s.answer)!.str()
	if s.refused {
		assert res.response == '' && res.failure != ''
		if expected == 'cancelled' {
			assert res.failure == unavailable
		} else if expected == 'invalid' {
			assert res.failure.all_before('/') == 'invalid'
		} else {
			assert res.failure == expected
		}
		return
	}
	assert res.failure == '', res.failure
	id := thing_json(res.response)!.str()
	if directory_id(expected) {
		assert directory_id(id) && id !in ids.values()
		ids[expected] = id
	} else {
		assert id == expected && derived_thing(id)
	}
}

fn replay_server_case(number int, c ServerCase) ! {
	mut ctx := context.background()
	h := new_server_space(server_root)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := ServerProbe{ block_make: number in [7, 14], block_delete: number in [6, 8, 9] }
	t.bind_make_kinds([p.kept(), p.url_kind()], [], ctx)!
	mut ids := map[string]string{}
	mut log := ServerLog{}
	mut waits := u64(0)
	mut i := 0
	for i < c.steps.len {
		s := c.steps[i]
		raw := bind_server_ids(s.args, ids)
		args := thing_args(raw)!
		before := server_snapshot(h)!.revision
		match s.op {
			'derive' {
				id := thing_id_for(str_field(args, 'pi'), str_field(args, 'kind'), str_field(args, 'key'))!
				assert json2.encode(id) == s.answer
				if number == 3 {
					assert id == t.thing_id_for(kept_name, 'models', ctx)!
				}
			}
			'make' {
				if number == 7 {
					first := begin_server(t, raw, ctx)
					p.expect('making')!
					second := begin_server(t, c.steps[i + 1].args, ctx)
					await_server(t, 0, 1, 1)!
					assert first.len + second.len == 0 && p.effects.len == 1
					p.release <- true
					compare_server_result(s, server_result(first)!, mut ids)!
					i++
					compare_server_result(c.steps[i], server_result(second)!, mut ids)!
				} else if number == 14 {
					future := begin_server(t, raw, ctx)
					p.expect('making')!
					i++
					assert c.steps[i].op == 'install'
					t.install_make_urls(c.steps[i].args, ctx)!
					p.release <- true
					compare_server_result(s, server_result(future)!, mut ids)!
					assert server_snapshot(h)!.docs.keys().all(!it.starts_with('thing/'))
				} else {
					res := invoke_server(t, raw, ctx)
					compare_server_result(s, res, mut ids)!
					if s.refused || (number == 4 && i == 1) || (number == 10 && i == 6) {
						assert server_snapshot(h)!.revision == before
					}
				}
			}
			'remove', 'removeWorkspace' {
				if number == 9 { log.events.clear() }
				t.call(s.op, raw, ctx)!
				if p.block_delete {
					p.expect('deleting')!
					i++
					got := c.steps[i]
					assert got.op == 'make'
					mut scope, cancel := context.with_cancel(mut ctx)
					first := begin_server(t, bind_server_ids(got.args, ids), scope)
					waits++
					await_server(t, waits, 0, 1)!
					assert first.len == 0 && p.effects.len == 0
					if number == 8 {
						second := begin_server(t, c.steps[i + 1].args, ctx)
						await_server(t, waits, 1, 1)!
						assert c.steps[i + 2].op == 'cancel'
						cancel()
						compare_server_result(got, server_result(first)!, mut ids)!
						assert p.effects.len == 0 && second.len == 0
						p.release <- true
						compare_server_result(c.steps[i + 1], server_result(second)!, mut ids)!
						i += 2
					} else {
						p.release <- true
						compare_server_result(got, server_result(first)!, mut ids)!
						cancel()
					}
				}
				await_server(t, waits, 0, 0)!
			}
			'install' { t.install_make_urls(raw, ctx)! }
			'judgedRow' {
				item := str_field(args, 'thing')
				assert thing_json(t.judged_row(item, ctx)!)! == thing_json(bind_server_ids(s.answer, ids))!
			}
			'wire' {
				owner := h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, server_root, ctx)!
				if _ := owner.edit('makeThing', raw, ctx) {
					assert false
				} else {
					assert err.msg().all_before('/') == thing_json(s.answer)!.str()
				}
				assert server_snapshot(h)!.revision == before
			}
			'makeWorkspace' {
				new_id := thing_json(t.call(s.op, raw, ctx)!)!.str()
				assert directory_id(new_id)
				ids[thing_json(s.answer)!.str()] = new_id
			}
			'setArchived' {
				value := thing_args(t.call(s.op, raw, ctx)!)!
				assert field(value, 'archived') == field(args, 'archived')
			}
			'move' {
				assert t.call(s.op, raw, ctx)! == s.answer
			}
			else {
				assert false, s.op
			}
		}
		log.collect(p)!
		i++
	}
	state := thing_args(c.state)!
	if c.file.ends_with('/keyed-make.test.ts') {
		assert thing_json(json2.encode(log.events))! == field(state, 'events')
		assert thing_json(json2.encode(log.data))! == field(state, 'data')
	} else {
		assert thing_json(json2.encode(log.prepared))! == field(state, 'prepared')
		assert json2.Any(log.making) == field(state, 'making')
	}
	status := t.keyed_activity(ctx)!
	assert status.claims == 0 && status.queued == 0 && status.retiring == 0 && status.preparing == 0
	assert (status.waits > 0) == c.waited
	assert t.pending_make_cleanup(ctx)!.len == 0
	println('PASS server callback ' + number.str() + ' in ' + c.steps.len.str() + ' steps with ' + c.steps.filter(it.refused).len.str() + ' refusals')
}

fn test_server_identity_vectors() ! {
	tr := server_trace()!
	assert tr.root == server_root && tr.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert tr.cases.len == 21 && tr.vectors.len == 32
	mut seen := map[string]bool{}
	for e in tr.vectors {
		id := thing_id_for(e.pi, e.kind, e.key)!
		assert e.id == id && derived_thing(id) && !directory_id(id) && id !in seen
		seen[id] = true
	}
	println('PASS 32 UUIDv5 vectors including non-ASCII and empty keys')
}

fn test_keyed_server_calls() ! {
	for i, c in server_trace()!.cases[..8] { replay_server_case(i + 1, c)! }
}

fn test_server_archive_sweep() ! {
	tr := server_trace()!
	assert tr.cases[8].steps.len == 200
	replay_server_case(9, tr.cases[8])!
}

fn test_server_archive_and_wire() ! {
	tr := server_trace()!
	for i in 9 .. 11 { replay_server_case(i + 1, tr.cases[i])! }
}

fn test_server_device_policy() ! {
	tr := server_trace()!
	for i in 11 .. 15 { replay_server_case(i + 1, tr.cases[i])! }
}

struct ServerURLGrid {
	prefixes  []string
	urls      []string
	matrix    []string
	decisions []string
}

fn test_creation_url_policy_grid() ! {
	trace := json2.decode[ServerURLGrid]($embed_file('testdata/server_urls.json').to_string(),
		strict: true
	)!
	assert trace.prefixes.len == 12 && trace.urls.len == 128 && trace.matrix.len == 12
	mut hit := 0
	for i, raw in trace.prefixes {
		prefix := run_url(raw)!
		assert trace.matrix[i].len == 128
		for j, url in trace.urls {
			match_url := run_url(url)!.matches(prefix)
			assert match_url == (trace.matrix[i][j] == `1`), raw + ' vs ' + url
			hit += int(match_url)
		}
	}
	assert hit == 154 && trace.decisions.len == 80
	for i, expected in trace.decisions {
		limit := i / 16
		server := i & 1 != 0
		mut active := map[string]json2.Any{}
		if i & 2 != 0 { active['deny'] = thing_json('[{"url":"https://a.test/docs"}]')! }
		if i & 4 != 0 {
			active['allow'] = thing_json(if i & 8 != 0 {
				'[{"url":"https://a.test/docs/"}]'
			} else {
				'[{"url":"https://b.test/"}]'
			})!
		}
		mut v := PeopleView{}
		v.docs[run_rules_key] = json2.Any({
			url_name: json2.Any(active)
		})
		if limit > 0 {
			reason := ['', 'policyInvalid', 'policyNoMake', 'policyNotListed', 'policyLocked'][limit]
			v.docs[make_limits_key] = json2.Any({
				url_name: json2.Any({
					'key': json2.Any(reason)
					'by':  'admin'
				})
			})
		}
		mut failure := ''
		v.allow_run(url_name, 'https://a.test/docs/api', server) or { failure = err.msg() }
		assert failure == expected, 'policy row ' + i.str() + ' ' + failure + ' vs ' + expected
	}
	println('PASS 1536 URL pairs, 154 matches and 80 policy decisions across worker and server callers')
}

fn stored_make(key string, n int) ServerMake {
	return ServerMake{ kind: kept_name, name: 'Kept', workspace: server_root, plugin: 'test.maker', key: key, input: '{"n":' + n.str() + '}' }
}

fn kept_raw(key string, n int) string {
	return '{"kind":"test.kept","name":"Kept","workspace":"' + server_root + '","by":{"kind":"plugin","plugin":"test.maker"},"key":"' + key + '","input":{"n":' + n.str() + '}}'
}

fn remove_stable(t TestThings, id string, ctx context.Context) ! {
	t.call('remove', '{"workspace":"' + server_root + '","thing":"' + id + '"}', ctx)!
}

fn test_failed_server_retirement_restarts_at_same_identity() ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	t := h.things_store(ctx)!
	p := ServerProbe{}
	tried := chan string{cap: 2}
	t.bind_make_kinds([MakeKind{
		...p.kept()
		deleted: fn [tried] (id string, _ context.Context) ! {
			tried <- id
			return error('redacted plugin information')
		}
	}], [], ctx)!
	input := stored_make('never-persist-key', 1)
	id := t.make_registered(input, ctx)!
	assert derived_thing(id)
	remove_stable(t, id, ctx)!
	await_server(t, 0, 0, 0)!
	assert tried.len == 1
	seen := <-tried
	assert seen == id && t.pending_make_cleanup(ctx)! == [id]
	snapshot := server_snapshot(h)!
	assert 'thing/' + id !in snapshot.docs && make_pending_prefix + id in snapshot.docs
	assert !encode(snapshot.docs).contains('never-persist-key') && !encode(snapshot.docs).contains('redacted plugin')
	failure := t.make_registered(input, ctx) or { err.msg() }
	assert failure == 'unavailable/cleanupPending' && p.effects.len == 1
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	store := next.things_store(ctx)!
	assert store.pending_make_cleanup(ctx)! == [id]
	if _ := store.retry_make_cleanup(id, ctx) {
		assert false
	}
	store.bind_make_kinds([p.kept()], [], ctx)!
	store.retry_make_cleanup(id, ctx)!
	assert store.pending_make_cleanup(ctx)!.len == 0
	assert store.make_registered(stored_make('never-persist-key', 2), ctx)! == id
	mut log := ServerLog{}
	log.collect(p)!
	assert log.events == ['making 1', 'deleted', 'making 2']
	last := server_snapshot(next)!.revision
	assert store.make_registered(input, ctx)! == id && server_snapshot(next)!.revision == last && p.effects.len == 0
	assert directory_id(store.person('New person', [], 'editor', ctx)!.person)
	println('PASS failed cleanup, blocked unsafe reuse, crash, explicit recovery and UUIDv7 allocation after UUIDv5')
}

fn test_keyed_middle_cancellation_and_independent_progress() ! {
	mut ctx := context.background()
	h := new_server_space(server_root)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := ServerProbe{ block_delete: true }
	t.bind_make_kinds([p.kept()], [], ctx)!
	id := t.make_registered(stored_make('a', 1), ctx)!
	remove_stable(t, id, ctx)!
	p.expect('deleting')!
	first := begin_server(t, kept_raw('a', 2), ctx)
	await_server(t, 1, 0, 1)!
	mut scope, cancel := context.with_cancel(mut ctx)
	middle := begin_server(t, kept_raw('a', 3), scope)
	await_server(t, 1, 1, 1)!
	last := begin_server(t, kept_raw('a', 4), ctx)
	await_server(t, 1, 2, 1)!
	second_key := t.make_registered(stored_make('other', 5), ctx)!
	assert second_key != id
	cancel()
	assert server_result(middle)!.failure == unavailable
	await_server(t, 1, 1, 1)!
	assert first.len == 0 && last.len == 0
	p.release <- true
	assert server_result(first)!.response == json2.encode(id) && server_result(last)!.response == json2.encode(id)
	mut log := ServerLog{}
	log.collect(p)!
	assert log.events == ['making 1', 'making 5', 'deleted', 'making 2']
	assert t.keyed_activity(ctx)!.claims == 0
	println('PASS middle waiter cancellation, FIFO handoff and concurrent independent keys')
}

fn test_server_make_policy_restart_and_input_guards() ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	t := h.things_store(ctx)!
	p := ServerProbe{}
	t.bind_make_kinds([p.url_kind()], [], ctx)!
	allowed := '{"kinds":{"test.made-server":{"allow":[{"url":"https://a.test/docs"}]}}}'
	t.install_make_urls(allowed, ctx)!
	before := server_snapshot(h)!.revision
	for url in ['invalid', 'https://user@a.test/', 'https://a.test/?token=sensitive', 'ftp://a.test/',
		'https://a.test/%2E./', 'https://a.test/%ZZ', 'https://a.test:65536', 'https://127.1/',
		'https://0x7f000001/', 'https://010.1.2.3/'] {
		if _ := t.install_make_urls(allowed.replace('https://a.test/docs', url), ctx) {
			assert false, url
		}
	}
	for raw in ['{"kinds":{"test.made-server":{"allow":true}}}', '{"kinds":{},"kinds":{}}',
		'{"kinds":{"test.made-server":{"other":[]}}}'] {
		if _ := t.install_make_urls(raw, ctx) {
			assert false, raw
		}
	}
	assert server_snapshot(h)!.revision == before
	input := ServerMake{ workspace: server_root, kind: url_name, plugin: 'test.maker', name: 'Allowed', input: '{"host":"unrecorded.test"}', prepared: '{"url":"https://a.test/docs/api"}' }
	id := t.make_registered(input, ctx)!
	fact := t.judged_row(id, ctx)!
	assert fact.contains('https://a.test/docs/api') && !encode(server_snapshot(h)!.docs).contains('unrecorded.test')
	assert p.effects.len == 1
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	store := next.things_store(ctx)!
	store.bind_make_kinds([p.url_kind()], [], ctx)!
	assert store.judged_row(id, ctx)! == fact
	stale := ServerMake{ ...input, prepared: '{"url":"https://a.test/docs2/"}' }
	blocked := store.make_registered(stale, ctx) or { err.msg() }
	assert blocked == 'forbidden/policyNotAllowed' && p.effects.len == 1
	store.install_make_urls('{"kinds":{}}', ctx)!
	assert directory_id(store.make_registered(stale, ctx)!)
	remove_stable(store, id, ctx)!
	assert store.judged_row(id, ctx)! == 'null'
	println('PASS policy and judged URL recovery, 13 rejected updates, clearing restrictions and removing the fact')
}

fn test_keyed_replay_timings() ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := ServerProbe{}
	t.bind_make_kinds([p.kept()], [], ctx)!
	mut create := []i64{}
	mut duplicate := []i64{}
	for i in 0 .. 35 {
		arg := stored_make('measure-' + i.str(), i)
		timer := time.new_stopwatch()
		id := t.make_registered(arg, ctx)!
		duration := timer.elapsed().microseconds()
		before := server_snapshot(h)!.revision
		repeat := time.new_stopwatch()
		got := t.make_registered(arg, ctx)!
		reuse := repeat.elapsed().microseconds()
		assert id == got && p.effects.len == i + 1 && server_snapshot(h)!.revision == before
		if i >= 5 {
			create << duration
			duplicate << reuse
		}
	}
	println('Stable creation (microseconds) ' + json2.encode({
		'create': create
		'retry':  duplicate
	}))
}

fn replay_commit_case(n int, c ServerCase) ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := ServerProbe{ block_make: n in [17, 18] }
	events := chan string{cap: 32}
	retire := fn [events] (_ string, _ context.Context) ! {
		events <- 'deleted'
	}
	kinds := [
		MakeKind{
			name:    'test.seeded'
			making:  fn [p, events] (_ MakePreparation, _ context.Context) ! {
				events <- 'making'
				if p.block_make { p.pause('making')! }
			}
			made:    fn [events] (_ MadeTask, _ context.Context) ! {
				events <- 'made'
			}
			deleted: retire
		},
		MakeKind{ name: 'test.once', single: true, deleted: retire },
		MakeKind{ name: 'test.defaults', single: true },
	]
	t.bind_make_kinds(kinds, [], ctx)!
	mut ids := map[string]string{}
	mut previous := ''
	mut i := 0
	for i < c.steps.len {
		s := c.steps[i]
		raw := bind_server_ids(s.args, ids)
		if s.op == 'make' && n in [17, 18] {
			active := begin_server(t, raw, ctx)
			p.expect('making')!
			other := c.steps[i + 1]
			if other.op == 'reload' {
				t.bind_make_kinds(kinds, [], ctx)!
			} else {
				assert other.op == 'removeWorkspace'
				assert t.call(other.op, bind_server_ids(other.args, ids), ctx)! == other.answer
			}
			p.release <- true
			compare_server_result(s, server_result(active)!, mut ids)!
			i += 2
			continue
		}
		if s.op == 'make' && n in [20, 21] {
			second := c.steps[i + 1]
			assert s.args == second.args && s.refused != second.refused
			a := begin_server(t, raw, ctx)
			b := begin_server(t, raw, ctx)
			first := server_result(a)!
			last := server_result(b)!
			// The pinned assertion is independent of which caller won.
			in_order := (first.failure != '') == s.refused
			compare_server_result(s, if in_order { first } else { last }, mut ids)!
			compare_server_result(second, if in_order { last } else { first }, mut ids)!
			i += 2
			continue
		}
		assert s.op in ['makeWorkspace', 'make']
		response := t.call(s.op, raw, ctx) or {
			compare_server_result(s, ServerResult{ failure: err.msg() }, mut ids)!
			i++
			continue
		}
		compare_server_result(s, ServerResult{ response: response }, mut ids)!
		id := thing_json(response)!.str()
		assert directory_id(id) && id > previous
		previous = id
		i++
	}
	mut actions := []string{}
	for events.len > 0 { actions << <-events }
	state := thing_args(c.state)!
	for stage in ['making', 'made', 'deleted'] {
		assert actions.filter(it == stage).len == field(state, stage).int()
	}
	if n in [17, 18] {
		assert actions == ['making', 'deleted']
	}
	if n == 16 {
		assert actions == ['making', 'made', 'making', 'made', 'making', 'made']
	}
	snap := server_snapshot(h)!
	items := snap.docs.keys().filter(it.starts_with('thing/'))
	assert items.len == field(state, 'items').int()
	mut placed := 0
	for item in items {
		row := snap.docs[item] or { return error('missing item') }
		home := str_field(row.as_map(), 'workspace')
		assert home == server_root || 'workspace/' + home in snap.docs
		if home != '' { placed++ }
	}
	assert placed == field(state, 'places').int()
	assert t.pending_make_cleanup(ctx)!.len == 0
	assert t.keyed_activity(ctx)!.claims == 0
	println('PASS server callback ' + n.str() + ' in ' + c.steps.len.str() + ' steps with ' + c.steps.filter(it.refused).len.str() + ' refusals')
}

fn test_server_commit_callbacks() ! {
	tr := server_trace()!
	for i in 15 .. 21 { replay_commit_case(i + 1, tr.cases[i])! }
}

fn test_server_crash_with_active_prepare_and_waiter() ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	t := h.things_store(ctx)!
	p := ServerProbe{ block_make: true }
	t.bind_make_kinds([p.kept()], [], ctx)!
	id := t.thing_id_for(kept_name, 'paused', ctx)!
	first := begin_server(t, kept_raw('paused', 1), ctx)
	p.expect('making')!
	second := begin_server(t, kept_raw('paused', 2), ctx)
	await_server(t, 0, 1, 1)!
	assert t.pending_make_cleanup(ctx)!.len == 0
	h.crash()!
	assert server_result(second)!.failure == unavailable
	next := h.restart()!
	defer { next.close() or {} }
	store := next.things_store(ctx)!
	q := ServerProbe{}
	store.bind_make_kinds([q.kept()], [], ctx)!
	assert store.pending_make_cleanup(ctx)! == [id]
	blocked := store.make_registered(stored_make('paused', 3), ctx) or { err.msg() }
	assert blocked == 'unavailable/cleanupPending' && q.effects.len == 0
	store.retry_make_cleanup(id, ctx)!
	assert store.make_registered(stored_make('paused', 4), ctx)! == id
	last := server_snapshot(next)!.revision
	p.release <- true
	assert server_result(first)!.failure == unavailable
	assert p.effects.len == 1 && server_snapshot(next)!.revision == last
	mut log := ServerLog{}
	log.collect(p)!
	log.collect(q)!
	assert log.events == ['making 1', 'deleted', 'making 4']
	assert log.data.len == 1 && log.data[id] == 4
	println('PASS crash during preparation, queued waiter released and old writer fenced after recreation')
}

fn test_keyed_notification_releases_live_readers_and_holds_retirement() ! {
	ctx := context.background()
	h := new_server_space(server_root)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	p := ServerProbe{}
	t.bind_make_kinds([MakeKind{
		...p.kept()
		made: fn [p] (_ MadeTask, _ context.Context) ! { p.pause('made')! }
	}], [], ctx)!
	id := t.thing_id_for(kept_name, 'notify', ctx)!
	active := begin_server(t, kept_raw('notify', 1), ctx)
	p.expect('made')!
	duplicate := begin_server(t, kept_raw('notify', 2), ctx)
	assert server_result(duplicate)!.response == json2.encode(id)
	remove_stable(t, id, ctx)!
	reuse := begin_server(t, kept_raw('notify', 3), ctx)
	await_server(t, 1, 0, 0)!
	assert p.effects.len == 1
	if _ := t.retry_make_cleanup(id, ctx) {
		assert false
	}
	p.release <- true
	assert server_result(active)!.response == json2.encode(id)
	p.expect('made')!
	p.release <- true
	assert server_result(reuse)!.response == json2.encode(id)
	assert t.made_pending(ctx)!.len == 0 && t.pending_make_cleanup(ctx)!.len == 0
	mut log := ServerLog{}
	log.collect(p)!
	assert log.events == ['making 1', 'deleted', 'making 3']
	println('PASS live retry during notification and retirement before key reuse')
}
