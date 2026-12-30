module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field, render, str_field }
import json2
import rand
import time

struct RequestRef {
	revision string
	start    i64
	cases    []RequestCase
}

struct RequestCase {
	suite  string
	line   int
	title  string
	forms  []string
	minted []string
	steps  []RequestStep
}

struct RequestStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct RequestClock {
mut:
	now  i64 = 1735689600000
	step i64
}

fn vote_count(raw string) !string {
	tally := thing_args(raw)!
	if field(tally, 'expired') != json2.Any(true) { return '' }
	count := field(tally, 'responses').as_array().filter(str_field(it.as_map(), 'kind') == 'answer').len
	return '{"votes":${count}}'
}

fn request_host(mut clock RequestClock, names []string) !Host {
	mut forms := map[string]RequestForm{}
	for name in names {
		forms[name] = match name {
			'test.raise.other-question' { RequestForm{} }
			'test.request-lifecycle.poll' {
				RequestForm{ shape: .ballot, rule: '{"kind":"majority","field":"vote"}' }
			}
			'test.request-lifecycle.at-deadline' {
				RequestForm{ shape: .ballot, rule: '{"kind":"custom"}', decide: vote_count }
			}
			else { return error(name) }
		}
	}
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:          'ann'
			request_forms: forms
			now:           fn [mut clock] () i64 {
				stamp := clock.now
				clock.now += clock.step
				return stamp
			}
		})!]
	})!
}

struct RequestReplay {
mut:
	host     Host
	store    TestThings
	ids      map[string]string
	tokens   map[string]string
	spaces   map[int]HeldWorkspace
	holds    map[int]HeldRequest
	restore  string
	revision string
	version  int
}

fn request_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn (r &RequestReplay) bound(raw string) string {
	mut out := raw
	for placeholder, id in r.ids { out = out.replace(placeholder, id) }
	return out
}

fn (mut r RequestReplay) header_for(kind string, who string) !string {
	key := kind + '/' + who
	if key !in r.tokens { r.tokens[key] = 'Bearer ' + r.host.token(kind, who)! }
	return r.tokens[key]
}

fn (mut r RequestReplay) play_request(method string, raw string, ctx context.Context) !string {
	t := r.store
	args := thing_args(raw)!
	person := str_field(args, 'person')
	actor := str_field(args, 'actor')
	id := field(args, 'id').int()
	at := str_field(args, 'workspace')
	request := str_field(args, 'request')
	payload := encode(field(args, 'args'))
	match method {
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		'rights' {
			kind := str_field(args, 'kind')
			if kind == 'server' { return t.server_workspace_rights(at, ctx)! }
			if id !in r.spaces {
				r.spaces[id] = r.host.hold_workspace(r.header_for(kind, actor)!, at, ctx)!
			}
			w := r.spaces[id] or { return error('missing workspace') }
			rights := w.rights(ctx)!
			return encode({
				'present': json2.Any(rights.present)
				'request': rights.request
				'share':   rights.share
			})
		}
		'raise' {
			w := r.spaces[id] or { return error('missing workspace') }
			return w.raise_request(payload, ctx)!
		}
		'raiseAsServer' { return t.raise_as_server(raw, ctx)! }
		'hold' {
			header := r.header_for('person', person)!
			r.holds[id] = r.host.hold_request(header, request, ctx)!
			return 'true'
		}
		'read', 'withdraw', 'decline', 'answer', 'grants' {
			held := r.holds[id] or { return error('missing hold') }
			if method == 'grants' { return held.call('rights', '{}', ctx)! }
			return held.call(method, payload, ctx)!
		}
		'page', 'count' {
			return t.request_inbox(r.header_for('person', person)!, method, payload, ctx)!
		}
		'revision' {
			actual := t.request_inbox(r.header_for('person', person)!, method, '{}', ctx)!
			if actual != r.revision {
				r.revision = actual
				r.version++
			}
			return r.version.str()
		}
		'removePerson' {
			t.remove_person(r.header_for('person', actor)!, person, ctx)!
			return 'null'
		}
		'emptyTable' {
			snapshot := request_state(r.host)!
			assert !snapshot.docs.keys().any(it.starts_with('request/'))
			return '[]'
		}
		'outcome' { return t.request_outcome(request, ctx)! }
		'person' {
			items := t.read('person', raw, ctx)!
			return if items.len == 0 { 'null' } else { items[0] }
		}
		'beginRestore' {
			r.restore = t.begin_request_restore(ctx)!
			assert r.restore != ''
			return 'null'
		}
		'endRestore' {
			t.end_request_restore(r.restore, ctx)!
			return 'null'
		}
		else { return t.call(method, raw, ctx)! }
	}
}

fn replay_request(c RequestCase, start i64) ! {
	ctx := context.background()
	mut clock := &RequestClock{ now: start }
	host := request_host(mut clock, c.forms)!
	store := host.things_store(ctx)!
	mut r := RequestReplay{
		host:  host
		store: store
		ids:   {
			c.minted[0]: store.owner(ctx)!.person
		}
	}
	defer { r.host.close() or {} }
	for index, step in c.steps {
		where := c.suite + ':' + c.line.str() + ' step ' + index.str() + ' ' + step.method
		raw := r.bound(step.args)
		before := request_state(r.host)!.revision
		if step.method == 'reopen' {
			clock.now = people_time(field(thing_args(raw)!, 'now'))!
			r.host = r.host.restart()!
			r.store = r.host.things_store(ctx)!
			r.tokens.clear()
			continue
		}
		answer := r.play_request(step.method, raw, ctx) or {
			assert step.refused, where + ' ' + err.msg() + ' ' + raw
			if step.method != 'hold' {
				want := thing_json(step.answer)!.str()
				if want == 'invalid/' {
					assert err.msg().starts_with(want), where + ' ' + err.msg()
				} else {
					assert err.msg() == want, where + ' ' + err.msg() + ' expected ' + want
				}
			} else {
				assert err.msg() in [unavailable, 'forbidden/notGiven'], where
			}
			assert request_state(r.host)!.revision == before && r.ids.len == step.minted, where
			continue
		}
		assert !step.refused, where + ' accepted ' + raw
		if step.minted > r.ids.len {
			assert step.minted == r.ids.len + 1, where
			value := thing_json(answer)!
			id := if value is string { value.str() } else { str_field(value.as_map(), 'request') }
			assert directory_id(id) && id > r.ids[c.minted[r.ids.len - 1]], where
			r.ids[c.minted[r.ids.len]] = id
		}
		expected := r.bound(step.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), where + ' actual ' + answer + ' expected ' + expected
		if step.method in ['page', 'count', 'rights', 'grants', 'hold', 'read', 'outcome', 'revision',
			'person', 'emptyTable'] {
			assert request_state(r.host)!.revision == before, where
		}
	}
	assert r.ids.len == c.minted.len
}

fn test_requests_at_pin() ! {
	ref := json2.decode[RequestRef]($embed_file('testdata/requests.json').to_string(), strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.cases.len == 35
	mut steps := 0
	mut refusals := 0
	mut clock := time.new_stopwatch()
	for c in ref.cases {
		replay_request(c, ref.start)!
		steps += c.steps.len
		refusals += c.steps.filter(it.refused).len
	}
	assert steps == 489 && refusals == 25
	println('PASS requests 35 callbacks ${steps} steps ${refusals} refusals ${clock.elapsed().milliseconds()} ms')
}

fn request_actor(h Host, t TestThings, role string, name string) !string {
	person := t.person(name, [t.pi], role, context.background())!
	return 'Bearer ' + h.token('person', person.person)!
}

fn ask_release(t TestThings, key string) !string {
	return t.raise_as_server('{"workspace":"pi","type":"pi.things.question","by":{"kind":"plugin","plugin":"demo.shipping"},"input":{"question":"Ship?"},"why":"Ready","key":"${key}"}', context.background())!
}

fn parallel_choice(held HeldRequest, pick string, ready chan bool, results chan string) {
	_ := <-ready
	raw := held.call('answer', '{"answer":{"text":"${pick}"}}', context.background()) or {
		results <- err.msg()
		return
	}
	results <- raw
}

fn parallel_raise(t TestThings, ready chan bool, results chan string) {
	_ := <-ready
	raw := ask_release(t, 'retry') or {
		results <- err.msg()
		return
	}
	results <- raw
}

fn test_parallel_retries_and_replies_publish_once_and_survive_crash() ! {
	ctx := context.background()
	mut clock := &RequestClock{}
	h := request_host(mut clock, [])!
	t := h.things_store(ctx)!
	ada := request_actor(h, t, 'participant', 'Ada')!
	bo := request_actor(h, t, 'participant', 'Bo')!
	ready := chan bool{cap: 2}
	results := chan string{cap: 2}
	start := request_state(h)!.revision
	spawn parallel_raise(t, ready, results)
	spawn parallel_raise(t, ready, results)
	ready <- true
	ready <- true
	first := <-results
	second := <-results
	assert first == second
	assert request_state(h)!.revision == start + 1
	id := str_field(thing_args(first)!, 'request')
	a := h.hold_request(ada, id, ctx)!
	b := h.hold_request(bo, id, ctx)!
	spawn parallel_choice(a, 'Go', ready, results)
	spawn parallel_choice(b, 'Wait', ready, results)
	ready <- true
	ready <- true
	x := <-results
	y := <-results
	assert (x == 'invalid/requestSettled') != (y == 'invalid/requestSettled')
	winner := if x == 'invalid/requestSettled' { y } else { x }
	assert t.request_outcome(id, ctx)! == winner
	assert request_state(h)!.revision == start + 2
	h.crash()!
	reopened := h.restart()!
	defer { reopened.close() or {} }
	after := reopened.things_store(ctx)!
	assert thing_json(after.request_outcome(id, ctx)!)! == thing_json(winner)!
	assert field(thing_args(ask_release(after, 'retry')!)!, 'status') == thing_json(winner)!
	assert request_state(reopened)!.revision == start + 2
	if _ := a.call('read', '{}', ctx) {
		assert false
	}
	if _ := reopened.hold_request(ada, id, ctx) {
		assert false
	}
	println('PASS concurrent retries, competing replies, crash recovery and old credentials')
}

fn test_question_grant_and_deadline_expire_under_writer() ! {
	ctx := context.background()
	mut clock := &RequestClock{}
	h := request_host(mut clock, [])!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	ada := t.person('Ada', [t.pi], 'viewer', ctx)!.person
	token := 'Bearer ' + h.token('person', ada)!
	grant := '{"workspace":"pi","by":{"kind":"plugin","plugin":"demo"},"party":{"kind":"person","person":"${ada}"},"until":'
	t.call('elevate', grant + (clock.now + 1).str() + '}', ctx)!
	w := h.hold_workspace(token, t.pi, ctx)!
	raise := '{"type":"pi.things.question","input":{"question":"Ship?"},"why":"Ready"}'
	id := str_field(thing_args(w.raise_request(raise, ctx)!)!, 'request')
	held := h.hold_request(token, id, ctx)!
	clock.step = 1
	before := request_state(h)!.revision
	if _ := held.call('answer', '{"answer":{"text":"Go"}}', ctx) {
		assert false
	}
	assert before == request_state(h)!.revision
	clock.step = 0
	assert t.request_outcome(id, ctx)! == '{"kind":"open"}'
	if _ := w.raise_request(raise, ctx) {
		assert false
	}
	t.call('elevate', grant + (clock.now + 1).str() + '}', ctx)!
	start := request_state(h)!.revision
	clock.step = 1
	if _ := ask_release(t, 'changing') {
		assert false
	}
	assert request_state(h)!.revision == start
	clock.step = 0
	t.call('elevate', grant + '0}', ctx)!
	brief := '{"type":"pi.things.question","input":{"question":"Now?"},"why":"","lasts":1}'
	short_id := str_field(thing_args(w.raise_request(brief, ctx)!)!, 'request')
	short := h.hold_request(token, short_id, ctx)!
	pre := request_state(h)!.revision
	clock.step = 1
	if _ := short.call('decline', '{}', ctx) {
		assert false
	}
	assert request_state(h)!.revision == pre
	clock.step = 0
	t.expire_elevations(ctx)!
	assert str_field(thing_args(t.request_outcome(short_id, ctx)!)!, 'kind') == 'expired'
	if _ := w.raise_request('{"type":"pi.things.question","input":{"question":"Ship?","question":"No"},"why":""}', ctx) {
		assert false
	}
	if _ := held.call('answer', '{"answer":{"text":"Go"},"by":"Ada"}', ctx) {
		assert false
	}
	println('PASS commit-time grant, audience change, deadline, duplicate keys and forged authorship')
}

fn test_request_inbox_cursors_and_vote_replacement() ! {
	ctx := context.background()
	mut clock := &RequestClock{}
	h := request_host(mut clock, ['test.request-lifecycle.poll'])!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	ada := request_actor(h, t, 'participant', 'Ada')!
	bo := request_actor(h, t, 'participant', 'Bo')!
	mut ids := []string{}
	for i in 0 .. 3 {
		ids << str_field(thing_args(ask_release(t, 'key' + i.str())!)!, 'request')
	}
	page := thing_args(t.request_inbox(ada, 'actionablePage', '{"limit":2}', ctx)!)!
	assert field(page, 'rows').as_array().map(str_field(it.as_map(), 'request')) == [
		ids[2],
		ids[1],
	]
	assert str_field(page, 'next') == ids[1]
	last := thing_args(t.request_inbox(ada, 'actionablePage', '{"limit":2,"after":"${ids[1]}"}', ctx)!)!
	assert 'next' !in last && field(last, 'rows').as_array().map(str_field(it.as_map(), 'request')) == [ids[0]]
	poll := t.raise_as_server('{"workspace":"pi","type":"test.request-lifecycle.poll","by":{"kind":"plugin","plugin":"demo"},"input":{},"why":""}', ctx)!
	id := str_field(thing_args(poll)!, 'request')
	a := h.hold_request(ada, id, ctx)!
	b := h.hold_request(bo, id, ctx)!
	assert a.call('answer', '{"answer":{"vote":false}}', ctx)! == 'null'
	assert a.call('answer', '{"answer":{"vote":true}}', ctx)! == 'null'
	assert t.request_inbox(ada, 'count', '{}', ctx)! == '3'
	assert t.request_inbox(bo, 'count', '{}', ctx)! == '4'
	outcome := thing_args(b.call('answer', '{"answer":{"vote":true}}', ctx)!)!
	assert field(outcome, 'result') == thing_json('{"value":true,"count":2}')!
	assert field(outcome, 'answers').as_array().len == 2
	println('PASS actionable cursor, replacement votes and per-person counts')
}

fn test_request_timings() ! {
	ctx := context.background()
	mut clock := &RequestClock{}
	h := request_host(mut clock, [])!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	ada := request_actor(h, t, 'participant', 'Ada')!
	request_actor(h, t, 'participant', 'Bo')!
	mut writes := []i64{}
	mut reads := []i64{}
	mut replies := []i64{}
	for i in 0 .. 35 {
		mut watch := time.new_stopwatch()
		raised := ask_release(t, 'bench' + i.str())!
		write := watch.elapsed().microseconds()
		id := str_field(thing_args(raised)!, 'request')
		watch.restart()
		raw := t.request_inbox(ada, 'page', '{"closed":false,"limit":10}', ctx)!
		read := watch.elapsed().microseconds()
		assert field(thing_args(raw)!, 'rows').as_array().len == 1
		held := h.hold_request(ada, id, ctx)!
		watch.restart()
		answer := held.call('answer', '{"answer":{"text":"Go"}}', ctx)!
		reply := watch.elapsed().microseconds()
		assert str_field(thing_args(answer)!, 'kind') == 'resolved'
		if i >= 5 {
			writes << write
			reads << read
			replies << reply
		}
	}
	println('Request timings (microseconds) ' + json2.encode({
		'raise':  writes
		'inbox':  reads
		'answer': replies
	}))
}

fn test_request_cache_detects_external_demotion_and_damaged_store() ! {
	ctx := context.background()
	mut clock := &RequestClock{}
	h := request_host(mut clock, [])!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	ada := t.person('Ada', [t.pi], 'participant', ctx)!.person
	header := 'Bearer ' + h.token('person', ada)!
	id := str_field(thing_args(ask_release(t, 'demo')!)!, 'request')
	held := h.hold_request(header, id, ctx)!
	assert t.request_inbox(header, 'count', '{}', ctx)! == '1'
	before := request_state(h)!
	chord.commit(h.runtime.dirs.state, record_scope, directory_object, before.revision, rand.uuid_v4(),
		digest(json2.Any('revoke')), map[string]json2.Any{}, [role_key(t.pi, 'person/' + ada)])!
	assert t.request_inbox(header, 'count', '{}', ctx)! == '0'
	if _ := held.call('answer', '{"answer":{"text":"Go"}}', ctx) {
		assert false
	}
	assert request_state(h)!.revision == before.revision + 1
	// A forged extra member must not expose the request.
	snapshot := request_state(h)!
	key := 'request/' + id
	mut row := field(snapshot.docs, key).as_map().clone()
	row['members'] = [json2.Any(ada), json2.Any(ada)]
	chord.commit(h.runtime.dirs.state, record_scope, directory_object, snapshot.revision, rand.uuid_v4(),
		digest(json2.Any('bad electorate')), {
			key: json2.Any(row)
		}, [])!
	if _ := held.call('read', '{}', ctx) {
		assert false
	}
	if _ := t.request_outcome(id, ctx) {
		assert false
	}
	println('PASS outside role removal and corrupt member rejection')
}
