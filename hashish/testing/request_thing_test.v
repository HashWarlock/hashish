module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, render, sorted_keys, str_field }
import json2
import time

const make_basic = 'test.request-thing.basic'
const make_advanced = 'test.request-thing.advanced'
const make_resource = 'test.request-thing.resource'
const make_secret_schema = '{"type":"object","properties":{"secret":{"type":"string"}},"required":["secret"],"additionalProperties":false}'

struct MakeTrace {
	revision string
	start    i64
	cases    []MakeCase
}

struct MakeCase {
	line   int
	title  string
	minted []string
	steps  []MakeStep
}

struct MakeStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct MakingClock {
mut:
	now       i64 = 1735689600000
	commit_at i64
	faults    int
	restore   i64
}

fn making_host(mut clock MakingClock) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn [mut clock] () i64 {
				at := clock.now
				if at < 0 {
					clock.now = clock.restore
					clock.faults++
				}
				if clock.commit_at != 0 {
					clock.now = clock.commit_at
					clock.commit_at = 0
				}
				return at
			}
		})!]
	})!
}

fn making_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

struct MakeSignal {
	prep    MakePreparation
	release chan bool
}

struct MakeEvent {
	thing   string
	outcome string
}

struct MakeAttempt {
	payload string
	release chan bool
	result  chan string
}

struct MakingWorld {
	ready   chan MakeSignal = chan MakeSignal{cap: 4}
	effects chan MakeEvent  = chan MakeEvent{cap: 8}
mut:
	clock   &MakingClock
	h       Host
	t       TestThings
	ids     map[string]string
	headers map[string]string
	active  map[string]MakeAttempt
}

fn (w &MakingWorld) install(replace bool, ctx context.Context) ! {
	if replace {
		w.t.bind_make_kinds([MakeKind{
			name:            'test.request-thing.alternate'
			implements_name: make_basic
			at_least:        'participant'
			input_schema:    make_secret_schema
			fingerprint:     'empty'
		}], [MakeInterface{
			name:     make_basic
			versions: {
				1: 'empty'
			}
		}], ctx)!
		return
	}
	ready := w.ready
	effects := w.effects
	mut kinds := []MakeKind{}
	for kind in [make_basic, make_advanced] {
		kinds << MakeKind{
			name:            kind
			implements_name: make_resource
			fingerprint:     'empty'
			at_least:        if kind == make_basic { 'participant' } else { 'editor' }
			input_schema:    make_secret_schema
			making:          fn [ready] (p MakePreparation, _ context.Context) ! {
				release := chan bool{cap: 1}
				ready <- MakeSignal{p, release}
				select {
					proceed := <-release {
						if !proceed { return error('cancelled') }
					}
					10 * time.second {
						return error('no release')
					}
				}
				if str_field(thing_args(p.input)!, 'secret') == 'fail in making' {
					return error('makingFailed')
				}
			}
			deleted:         fn [effects] (id string, _ context.Context) ! {
				effects <- MakeEvent{id, 'retired'}
			}
			made:            fn [effects] (task MadeTask, _ context.Context) ! {
				effects <- MakeEvent{task.thing, 'made'}
			}
		}
	}
	w.t.bind_make_kinds(kinds, [MakeInterface{
		name:     make_resource
		versions: {
			1: 'empty'
		}
	}], ctx)!
}

fn (mut w MakingWorld) token(kind string, id string) !string {
	key := kind + '/' + id
	if key !in w.headers { w.headers[key] = 'Bearer ' + w.h.token(kind, id)! }
	return w.headers[key]
}

fn (w &MakingWorld) bind(raw string) string {
	mut value := raw
	for k, id in w.ids { value = value.replace(k, id) }
	return value
}

fn making_reply(held HeldRequest, payload string, done chan string) {
	answer := held.call('answer', payload, context.background()) or { err.msg() }
	done <- answer
}

fn (mut w MakingWorld) prepare(held HeldRequest, payload string) !string {
	done := chan string{cap: 1}
	spawn making_reply(held, payload, done)
	select {
		request := <-w.ready {
			p := request.prep
			assert p.request == held.id && p.person == held.actor.id && p.person !in w.active
			sent := field(thing_args(payload)!, 'answer').as_map()
			assert p.kind == str_field(sent, 'kind') && p.name == str_field(sent, 'name')
			assert p.input == encode(field(sent, 'input'))
			w.active[p.person] = MakeAttempt{payload, request.release, done}
			return encode(json2.Any(p.thing))
		}
		failure := <-done {
			return error('No preparation ' + failure)
		}
		8 * time.second {
			return error('preparation timed out')
		}
	}
	return error('missing preparation')
}

fn (mut w MakingWorld) finish(person string, payload string) !string {
	pending := w.active[person] or { return error('missing preparation') }
	assert pending.payload == payload
	w.active.delete(person)
	prior := w.clock.now
	// Invalidate the commit clock after staging the item and reply.
	// This forces commit_checked to reject the entire transaction.
	fault := str_field(field(thing_args(payload)!, 'answer').as_map(), 'name') == 'Fail after staging'
	if fault {
		w.clock.restore = prior
		w.clock.commit_at = -1
	}
	pending.release <- true
	result := <-pending.result
	if fault {
		assert result == unavailable && w.clock.faults == 1 && w.clock.now == prior
		w.clock.now = prior
		return error('writeFailed')
	}
	if !result.starts_with('{') { return error(result) }
	return result
}

fn (w &MakingWorld) observe(method string, id string, table string) !string {
	state := making_state(w.h)!
	if method in ['placeOf', 'thing'] {
		item := field(state.docs, 'thing/' + id).as_map()
		if method == 'thing' {
			return encode({
				'madeBy': field(item, 'by')
				'name':   field(item, 'name')
			})
		}
		return encode({
			'thing':     field(item, 'thing')
			'kind':      field(item, 'kind')
			'workspace': field(item, 'workspace')
		})
	}
	mut rows := []json2.Any{}
	for key in sorted_keys(state.docs.keys()) {
		row := field(state.docs, key).as_map()
		if method == 'rolesAt' {
			if key.starts_with('role/' + id + '/') {
				rows << json2.Any({
					'party': field(row, 'party')
					'role':  field(row, 'role')
				})
			}
		} else if table == 'things' && key.starts_with('thing/') {
			rows << json2.Any({
				'thing': field(row, 'thing')
				'kind':  field(row, 'kind')
			})
		} else if table == 'requests' && key.starts_with('request/') {
			rows << json2.Any({
				'request':   field(row, 'request')
				'workspace': field(row, 'workspace')
				'session':   request_session(row)
				'origin':    field(row, 'origin')
				'input':     field(row, 'input')
			})
		} else if table == 'request-conversations' && key.starts_with('request/') {
			origin := field(row, 'origin').as_map()
			rows << json2.Any({
				'request':      field(row, 'request')
				'conversation': field(origin, 'conversation')
				'toolCall':     field(origin, 'toolCall')
				'card':         delivery_status(row, false)
				'delivery':     delivery_status(row, true)
			})
		}
	}
	return encode(rows)
}

fn (mut w MakingWorld) step(method string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	person := str_field(args, 'person')
	request := str_field(args, 'request')
	session := str_field(args, 'session')
	payload := encode(field(args, 'args'))
	match method {
		'inputAt', 'answerAt' {
			assert people_time(field(args, 'version'))! == 1
			value := field(args, 'value')
			if method == 'inputAt' {
				question_input('make', value)!
			} else {
				question_answer({
					'shape': json2.Any('make')
				}, value)!
			}
			return encode(value)
		}
		'raiseWorker', 'readWorker' {
			worker := w.h.hold_session_requests(w.token('worker', session)!, session, ctx)!
			return worker.call(method.all_before('Worker'), payload, ctx)!
		}
		'holdRequest' {
			principal := field(args, 'principal').as_map()
			kind := str_field(principal, 'kind')
			token := w.token(kind, str_field(principal, if kind == 'person' {
				'person'
			} else {
				'session'
			}))!
			w.h.hold_request(token, request, ctx)!
			return 'true'
		}
		'raiseAsServer' { return w.t.raise_as_server(raw, ctx)! }
		'raiseAsPerson' {
			workspace := w.h.hold_workspace(w.token('person', person)!, str_field(args, 'workspace'), ctx)!
			return workspace.raise_request(payload, ctx)!
		}
		'read', 'respondRight', 'decline', 'answer', 'prepare' {
			if method == 'answer' && person in w.active {
				if 'commitAt' in args { w.clock.commit_at = people_time(field(args, 'commitAt'))! }
				return w.finish(person, payload)!
			}
			held := w.h.hold_request(w.token('person', person)!, request, ctx)!
			if method == 'prepare' { return w.prepare(held, payload)! }
			if method == 'read' { return held.call(method, '{}', ctx)! }
			if method == 'respondRight' {
				return encode(field(thing_args(held.call('rights', '{}', ctx)!)!, 'respond'))
			}
			if 'commitAt' in args { w.clock.commit_at = people_time(field(args, 'commitAt'))! }
			return held.call(method, payload, ctx)!
		}
		'effect' {
			select {
				done := <-w.effects {
					assert done.thing == str_field(args, 'thing')
					return encode(json2.Any(done.outcome))
				}
				else {
					return error('missing callback')
				}
			}
		}
		'observe', 'placeOf', 'thing', 'rolesAt' {
			return w.observe(method, str_field(args, 'thing'), str_field(args, 'table'))!
		}
		'expire' { w.t.expire_elevations(ctx)! }
		'reload' { w.install(true, ctx)! }
		'reopen' {
			w.h.crash()!
			w.h = w.h.restart()!
			w.t = w.h.things_store(ctx)!
			w.headers.clear()
			w.install(false, ctx)!
		}
		else { return w.t.call(method, raw, ctx)! }
	}
	return 'null'
}

fn check_making_case(c MakeCase, start i64) ! {
	ctx := context.background()
	mut clock := &MakingClock{ now: start }
	h := making_host(mut clock)!
	t := h.things_store(ctx)!
	mut w := MakingWorld{
		h:     h
		t:     t
		clock: clock
		ids:   {
			c.minted[0]: t.owner(ctx)!.person
		}
	}
	defer {
		for _, pending in w.active { pending.release <- false }
		w.h.close() or {}
	}
	w.install(false, ctx)!
	for i, s in c.steps {
		where := 'Make line ' + c.line.str() + ' step ' + i.str() + ' ' + s.method
		snapshot := making_state(w.h)!
		before := snapshot.revision
		reply := w.step(s.method, w.bind(s.args), ctx) or {
			assert s.refused, where + ' rejected ' + err.msg()
			want := thing_json(s.answer)!.str()
			assert err.msg() == want, where + ' got ' + err.msg() + ' expected ' + want
			after := making_state(w.h)!
			mut before_docs := snapshot.docs.clone()
			for key in before_docs.keys() {
				if key.starts_with(make_pending_prefix) { before_docs.delete(key) }
			}
			assert before_docs == after.docs && w.ids.len == s.minted, where
			continue
		}
		assert !s.refused, where + ' accepted'
		if s.method == 'prepare' {
			after := making_state(w.h)!
			assert after.revision == before + 1 && after.docs.len == snapshot.docs.len + 1
			id := thing_json(reply)!.str()
			assert make_pending_prefix + id in after.docs && 'thing/' + id !in after.docs
			assert w.t.pending_make_cleanup(ctx)!.len == 0
		}
		if s.minted > w.ids.len {
			assert s.minted == w.ids.len + 1, where
			out := thing_json(reply)!
			id := if out is string {
				out.str()
			} else if s.method == 'answer' {
				str_field(field(out.as_map(), 'result').as_map(), 'thing')
			} else {
				str_field(out.as_map(), 'request')
			}
			assert directory_id(id) && id !in w.ids.values(), where
			w.ids[c.minted[w.ids.len]] = id
		}
		if s.method in ['holdRequest', 'respondRight', 'read', 'readWorker', 'effect', 'observe',
			'placeOf', 'thing', 'rolesAt', 'inputAt', 'answerAt'] {
			assert making_state(w.h)!.revision == before, where
		}
		expected := render(thing_json(w.bind(s.answer))!, .canonical)
		actual := render(thing_json(reply)!, .canonical)
		mut j := 0
		for j < actual.len && j < expected.len && actual[j] == expected[j] { j++ }
		assert actual == expected, where + ' got ' + actual[j..].limit(100) + ' expected ' + expected[j..].limit(100)
	}
	assert w.ids.len == c.minted.len && w.active.len == 0 && w.effects.len == 0
	saved := encode(making_state(w.h)!.docs)
	for private in ['Ada secret', 'Bo secret', 'not a request reply', 'fail in making',
		'permission changes', 'past deadline', '"secret"'] {
		assert !saved.contains(private)
	}
}

fn make_cases(first int, last int) ! {
	trace := json2.decode[MakeTrace]($embed_file('testdata/request_thing.json').to_string())!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && trace.cases.len == 14
	mut steps := 0
	for c in trace.cases[first - 1..last] {
		check_making_case(c, trace.start)!
		steps += c.steps.len
	}
	println('PASS Make callbacks ' + first.str() + ' to ' + last.str() + ' in ' + steps.str() + ' steps')
}

fn test_make_suggestions() ! { make_cases(1, 3)! }

fn test_make_exact() ! { make_cases(4, 4)! }

fn test_make_interface() ! { make_cases(5, 6)! }

fn test_make_reload() ! { make_cases(7, 7)! }

fn test_make_changed_offer() ! { make_cases(8, 8)! }

fn test_make_cleanup() ! { make_cases(9, 9)! }

fn test_make_racing_replies() ! { make_cases(10, 10)! }

fn test_make_declines() ! { make_cases(11, 12)! }

fn test_make_expiry() ! { make_cases(13, 13)! }

fn test_make_receipt() ! { make_cases(14, 14)! }

fn test_make_registry_transitions() {
	rows := $embed_file('testdata/make_targets.txt').to_string().trim_space().split_into_lines()
	assert rows.len == 512
	mut matches := 0
	mut permitted := 0
	for n, row in rows {
		mut yes := []bool{}
		for k in 0 .. 9 { yes << ((n & (1 << k)) != 0) }
		category := contracts.make_request_category(yes[0], yes[1])
		compatible := contracts.make_request_interface(yes[5], yes[6], yes[7])
		matched := contracts.make_request_match(category, yes[2], yes[3], yes[4], compatible)
		may := contracts.make_request_respond(true, matched && yes[8])
		actual := [n, category, int(matched), int(may)].map(it.str()).join(' ')
		assert actual == row, 'case ' + n.str()
		matches += int(matched)
		permitted += int(may)
	}
	assert matches == 76 && permitted == 38
	println('PASS 512 registry transitions, ' + matches.str() + ' matches, ' + permitted.str() + ' permitted')
}

struct MakingFixture {
	worker HeldSessionRequests
	at     string
	header string
}

fn making_fixture(h Host, t TestThings, ctx context.Context) !MakingFixture {
	area := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Lab","input":{},"by":{"kind":"plugin","plugin":"test.request-thing"}}', ctx)!
	at := thing_json(area)!.str()
	worker := t.call('makeWorkspace', '{"workspace":' + area + ',"kind":"test.session","name":"Asking session","input":{"shared":true},"by":{"kind":"plugin","plugin":"test.request-thing"}}', ctx)!
	session := thing_json(worker)!.str()
	t.call('setRole', '{"workspace":' + area + ',"party":{"kind":"agent","session":' + worker + '},"role":"participant","source":{"kind":"plugin","plugin":"test.request-thing"},"by":{"kind":"plugin","plugin":"test.request-thing"}}', ctx)!
	ada := t.person('Ada', [at], 'editor', ctx)!
	signed := 'Bearer ' + h.token('worker', session)!
	return MakingFixture{h.hold_session_requests(signed, session, ctx)!, at, 'Bearer ' + h.token('person', ada.person)!}
}

fn (f MakingFixture) ask(n int) string {
	return '{"type":"pi.things.thing","workspace":"' + f.at + '","input":{"kind":"test.request-thing.basic"},"why":"Install lab","origin":{"conversation":"2","toolCall":"call_make"},"invocation":"' + n.str() + '"}'
}

const making_choice = '{"answer":{"name":"Resource","kind":"test.request-thing.basic","input":{"secret":"transient"}}}'

fn test_make_recovery_of_preparations_and_notifications() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	seen := chan string{cap: 6}
	k := MakeKind{
		name:         make_basic
		input_schema: make_secret_schema
		making:       fn (p MakePreparation, _ context.Context) ! {
			assert str_field(thing_args(p.input)!, 'secret') == 'transient'
			return error('fixture failed')
		}
		deleted:      fn [seen] (id string, _ context.Context) ! {
			seen <- id
			return error('private failure detail')
		}
	}
	t.bind_make_kinds([k], [], ctx)!
	receipt := f.worker.call('raise', f.ask(1), ctx)!
	id := str_field(thing_args(receipt)!, 'request')
	held := h.hold_request(f.header, id, ctx)!
	failure := held.call('answer', making_choice, ctx) or { err.msg() }
	assert failure == 'fixture failed' && seen.len == 1
	aborted := <-seen
	assert t.pending_make_cleanup(ctx)! == [aborted]
	saved := making_state(h)!
	journal := field(saved.docs, make_pending_prefix + aborted).as_map()
	assert journal.len == 2 && str_field(journal, 'thing') == aborted && str_field(journal, 'kind') == make_basic
	assert !encode(saved.docs).contains('transient') && !encode(saved.docs).contains('private failure detail')
	assert 'thing/' + aborted !in saved.docs && t.request_outcome(id, ctx)! == '{"kind":"open"}'
	h.crash()!
	next := h.restart()!
	service := next.things_store(ctx)!
	if _ := service.retry_make_cleanup(aborted, ctx) {
		assert false, 'unbound cleanup'
	}
	assert service.pending_make_cleanup(ctx)! == [aborted]
	service.bind_make_kinds([MakeKind{
		name:         make_basic
		input_schema: make_secret_schema
		making:       fn (_ MakePreparation, _ context.Context) ! {}
		deleted:      fn [seen] (value string, _ context.Context) ! { seen <- value }
		made:         fn [seen] (task MadeTask, _ context.Context) ! {
			seen <- task.thing
			return error('post-commit fixture failure')
		}
	}], [], ctx)!
	service.retry_make_cleanup(aborted, ctx)!
	assert seen.len == 1
	cleared := <-seen
	assert cleared == aborted
	if _ := service.retry_make_cleanup(aborted, ctx) {
		assert false, 'duplicate cleanup'
	}
	assert service.pending_make_cleanup(ctx)!.len == 0
	author := question_members(field(saved.docs, 'request/' + id).as_map())[0]
	header := 'Bearer ' + next.token('person', author)!
	view := next.hold_request(header, id, ctx)!
	reply := view.call('answer', making_choice, ctx)!
	done := str_field(field(thing_args(reply)!, 'result').as_map(), 'thing')
	assert done != aborted && seen.len == 1
	notified := <-seen
	assert notified == done
	after := making_state(next)!
	assert make_pending_prefix + done !in after.docs && 'made/' + done in after.docs && 'thing/' + done in after.docs
	assert !encode(after.docs).contains('transient') && !encode(after.docs).contains('post-commit fixture failure')
	next.crash()!
	last := next.restart()!
	defer { last.close() or {} }
	store := last.things_store(ctx)!
	assert store.request_outcome(id, ctx)! == reply
	store.deliver_made(done, fn [seen] (task MadeTask, _ context.Context) ! {
		assert task.attempts == 1
		seen <- task.thing
	}, ctx)!
	assert seen.len == 1
	retried := <-seen
	assert retried == done && store.made_pending(ctx)!.len == 0
	assert store.pending_make_cleanup(ctx)!.len == 0
	println('PASS failed cleanup, unbound and duplicate denial, successful retry and failed notification across two disk restarts')
}

fn test_make_registration_and_restore_fences() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	mut w := MakingWorld{ clock: clock, h: h, t: t }
	w.install(false, ctx)!
	first := f.worker.call('raise', f.ask(1), ctx)!
	id := str_field(thing_args(first)!, 'request')
	held := h.hold_request(f.header, id, ctx)!
	for i in 0 .. 2 {
		item := thing_json(w.prepare(held, making_choice)!)!.str()
		if _ := t.retry_make_cleanup(item, ctx) {
			assert false, 'cleanup while making'
		}
		if i == 0 {
			w.install(false, ctx)!
		} else {
			token := t.begin_request_restore(ctx)!
			t.end_request_restore(token, ctx)!
		}
		failure := w.finish(held.actor.id, making_choice) or { err.msg() }
		assert failure in ['forbidden/mayNotMake', unavailable]
		assert w.effects.len == 1
		effect := <-w.effects
		assert effect.thing == item && effect.outcome == 'retired'
		assert 'thing/' + item !in making_state(h)!.docs && t.pending_make_cleanup(ctx)!.len == 0
		assert t.request_outcome(id, ctx)! == '{"kind":"open"}'
	}
	println('PASS registration replacement and completed restore invalidate prepared writes')
}

fn test_make_request_timings() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	t.bind_make_kinds([MakeKind{
		name:         make_basic
		input_schema: make_secret_schema
		making:       fn (_ MakePreparation, _ context.Context) ! {}
		deleted:      fn (_ string, _ context.Context) ! {}
		made:         fn (_ MadeTask, _ context.Context) ! {}
	}], [], ctx)!
	mut raises := []i64{}
	mut makes := []i64{}
	mut retries := []i64{}
	for n in 1 .. 36 {
		payload := f.ask(n)
		mut watch := time.new_stopwatch()
		first := f.worker.call('raise', payload, ctx)!
		ask := watch.elapsed().microseconds()
		id := str_field(thing_args(first)!, 'request')
		held := h.hold_request(f.header, id, ctx)!
		watch.restart()
		answer := held.call('answer', making_choice, ctx)!
		write := watch.elapsed().microseconds()
		assert str_field(thing_args(answer)!, 'kind') == 'resolved'
		before := making_state(h)!.revision
		watch.restart()
		retry := f.worker.call('raise', payload, ctx)!
		repeat_us := watch.elapsed().microseconds()
		assert first.replace('open', 'resolved') == retry && making_state(h)!.revision == before
		if n > 5 {
			raises << ask
			makes << write
			retries << repeat_us
		}
	}
	state := making_state(h)!
	assert state.docs.keys().filter(it.starts_with('thing/')).len == 35
	assert state.docs.keys().all(!it.starts_with('made/') && !it.starts_with(make_pending_prefix))
	println('Make timings (microseconds) ' + json2.encode({
		'raise': raises
		'make':  makes
		'retry': retries
	}))
}

fn test_make_interrupted_hook_and_redaction() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	mut w := MakingWorld{ clock: clock, h: h, t: t }
	w.install(false, ctx)!
	first := f.worker.call('raise', f.ask(1), ctx)!
	id := str_field(thing_args(first)!, 'request')
	held := h.hold_request(f.header, id, ctx)!
	old := thing_json(w.prepare(held, making_choice)!)!.str()
	assert t.pending_make_cleanup(ctx)!.len == 0
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	w.h = next
	w.t = next.things_store(ctx)!
	w.install(false, ctx)!
	assert w.t.pending_make_cleanup(ctx)! == [old]
	rejected := w.finish(held.actor.id, making_choice) or { err.msg() }
	assert rejected == unavailable
	assert w.effects.len == 0 && w.t.request_outcome(id, ctx)! == '{"kind":"open"}'
	w.t.retry_make_cleanup(old, ctx)!
	assert w.effects.len == 1
	retired := <-w.effects
	assert retired.thing == old && retired.outcome == 'retired'
	user := 'Bearer ' + next.token('person', held.actor.id)!
	fresh := next.hold_request(user, id, ctx)!
	new_id := thing_json(w.prepare(fresh, making_choice)!)!.str()
	answer := thing_args(w.finish(fresh.actor.id, making_choice)!)!
	assert new_id != old && str_field(field(answer, 'result').as_map(), 'thing') == new_id
	owner := 'Bearer ' + next.token('person', w.t.owner(ctx)!.person)!
	w.t.remove_person(owner, fresh.actor.id, ctx)!
	out := thing_args(w.t.request_outcome(id, ctx)!)!
	assert field(out, 'answers').as_array().len == 0
	assert str_field(field(out, 'result').as_map(), 'thing') == new_id
	assert 'thing/' + new_id in making_state(next)!.docs && w.t.pending_make_cleanup(ctx)!.len == 0
	println('PASS restart during a blocked preparation, stale completion denied, cleanup and author redaction')
}

fn test_make_guard_and_atomic_catalog() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	kind := MakeKind{ name: 'test.guard' }
	t.bind_make_kinds([kind], [], ctx)!
	for bad in [[kind, kind], [MakeKind{ name: 'invalid' }],
		[MakeKind{ name: 'test.guard', at_least: 'unknown' }],
		[MakeKind{ name: 'test.guard', input_schema: '{"type":"array"}' }]] {
		if _ := t.bind_make_kinds(bad, [], ctx) {
			assert false, 'invalid catalog installed'
		}
	}
	first := f.worker.call('raise', f.ask(1).replace(make_basic, 'test.guard'), ctx)!
	id := str_field(thing_args(first)!, 'request')
	held := h.hold_request(f.header, id, ctx)!
	choice := '{"answer":{"name":"Guarded","kind":"test.guard","input":{}}}'
	t.board_kinds(false, ctx)!
	assert field(thing_args(held.call('rights', '{}', ctx)!)!, 'respond') == json2.Any(false)
	if _ := held.call('answer', choice, ctx) {
		assert false, 'board uninstalled'
	}
	assert t.request_outcome(id, ctx)! == '{"kind":"open"}'
	t.board_kinds(true, ctx)!
	assert field(thing_args(held.call('rights', '{}', ctx)!)!, 'respond') == json2.Any(true)
	out := thing_args(held.call('answer', choice, ctx)!)!
	item := str_field(field(out, 'result').as_map(), 'thing')
	t.board_kinds(false, ctx)!
	mut snapshot := PeopleView{ boards_absent: true, docs: making_state(h)!.docs }
	assert snapshot.guarded_item(item)
	mut row := snapshot.row('thing/' + item)!.clone()
	row.delete('placeAtLeast')
	if _ := snapshot.validate_item('thing/' + item, row) {
		assert false, 'lost placement restriction'
	}
	println('PASS rejected four invalid catalog updates, revoked Make on uninstall and preserved guarded placement')
}

fn test_restrict_make_between_prepare_and_commit() ! {
	ctx := context.background()
	mut clock := &MakingClock{}
	h := making_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	f := making_fixture(h, t, ctx)!
	mut w := MakingWorld{ clock: clock, h: h, t: t }
	w.install(false, ctx)!
	first := f.worker.call('raise', f.ask(1), ctx)!
	id := str_field(thing_args(first)!, 'request')
	held := h.hold_request(f.header, id, ctx)!
	old := thing_json(w.prepare(held, making_choice)!)!.str()
	assert t.bind_make_policy([MakeRestriction{ kind: make_basic, locked: 'admin' }], ctx)! == [make_basic]
	failure := w.finish(held.actor.id, making_choice) or { err.msg() }
	assert failure == 'forbidden/notGiven'
	assert w.effects.len == 1
	retired := <-w.effects
	assert retired.thing == old && retired.outcome == 'retired'
	assert 'thing/' + old !in making_state(h)!.docs && t.pending_make_cleanup(ctx)!.len == 0
	assert t.request_outcome(id, ctx)! == '{"kind":"open"}'
	assert !field(thing_args(held.call('rights', '{}', ctx)!)!, 'respond').bool()
	assert t.bind_make_policy([], ctx)! == [make_basic]
	new_id := thing_json(w.prepare(held, making_choice)!)!.str()
	answer := thing_args(w.finish(held.actor.id, making_choice)!)!
	assert new_id != old && str_field(field(answer, 'result').as_map(), 'thing') == new_id
	println('PASS policy revocation at commit retires the preparation and permits a fresh answer after reinstatement')
}
