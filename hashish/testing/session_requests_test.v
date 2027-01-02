module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, sorted_keys, str_field }
import json2
import time

struct SessionAskTrace {
	revision string
	start    i64
	cases    []SessionAskCase
}

struct SessionAskCase {
	line   int
	title  string
	minted []string
	steps  []SessionAskStep
}

struct SessionAskStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct AskClock {
mut:
	now i64 = 1735689600000
}

fn ask_host(mut clock AskClock) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn [mut clock] () i64 { return clock.now }
		})!]
	})!
}

fn ask_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn review_forms(active bool) map[string]RequestForm {
	if !active { return map[string]RequestForm{} }
	review := RequestForm{
		shape:         .declared
		worker_raise:  true
		input_schema:  '{"type":"object","properties":{"subject":{"type":"string"}},"required":["subject"],"additionalProperties":false}'
		answer_schema: '{"type":"object","properties":{"accepted":{"type":"boolean"}},"required":["accepted"],"additionalProperties":false}'
	}
	return {
		'review':         review
		'gate-review':    RequestForm{ ...review, notice: false }
		'unopted-review': RequestForm{ ...review, worker_raise: false }
		'person-review':  RequestForm{ ...review, raised_by: 'people' }
	}
}

// Compare the columns the reference callbacks observe. Pi stores custom
// destinations separately. Here the request and both acknowledgments
// share one Chord document and therefore one commit.
fn compare_ask_rows(h Host, method string) !string {
	snapshot := ask_state(h)!
	mut rows := []json2.Any{}
	for key in sorted_keys(snapshot.docs.keys()) {
		if !key.starts_with('request/') { continue }
		row := field(snapshot.docs, key).as_map()
		id := field(row, 'request')
		question := str_field(row, 'type') == question_type
		origin := field(row, 'origin')
		card := field(field(row, 'dispatch').as_map(), 'card').as_map()
		state := delivery_status(row, true)
		match method {
			'stored' {
				rows << json2.Any({
					'request':   id
					'workspace': field(row, 'workspace')
					'by':        field(row, 'by')
					'origin':    origin
					'entry':     if question { field(card, 'entry') } else { json2.Any(json2.null) }
					'delivery':  if question && state != '' {
						json2.Any(state)
					} else {
						json2.Any(json2.null)
					}
					'closedAt':  if question_closed(row) {
						field(field(row, 'outcome').as_map(), 'at')
					} else {
						json2.Any(0)
					}
				})
			}
			'members' {
				for person in question_members(row) {
					rows << json2.Any({
						'request': id
						'person':  person
					})
				}
			}
			'destinations' {
				if question || 'origin' !in row { continue }
				mut projection := {
					'request':      id
					'conversation': field(origin.as_map(), 'conversation')
					'toolCall':     field(origin.as_map(), 'toolCall')
					'card':         delivery_status(row, false)
				}
				if 'entry' in card { projection['entry'] = field(card, 'entry') }
				if state != '' { projection['delivery'] = state }
				rows << json2.Any(projection)
			}
			else { return error('unknown columns') }
		}
	}
	return encode(rows)
}

@[heap]
struct CapturedRoute {
mut:
	payload string
	session string
}

fn replay_route(t TestThings, args map[string]json2.Any, ctx context.Context) !string {
	key := str_field(args, 'key')
	for job in t.pending_request_deliveries(ctx)! {
		if job.key != key { continue }
		mut capture := &CapturedRoute{}
		result := encode(field(args, 'result'))
		failed := 'failure' in args
		done := t.deliver_request(job, fn [mut capture, result, failed] (session string, body string, _ context.Context) !string {
			assert capture.payload == ''
			capture.payload = body
			capture.session = session
			if failed { return error(body) }
			return result
		}, ctx)!
		assert done != failed && capture.session == str_field(args, 'session')
		return capture.payload
	}
	return error('missing job ' + key)
}

fn queue_projection(t TestThings, ctx context.Context) !string {
	mut jobs := t.pending_request_deliveries(ctx)!
	jobs.sort(a.key < b.key)
	mut rows := []json2.Any{}
	for job in jobs {
		rows << json2.Any({
			'key':     json2.Any(job.key)
			'failure': job.failure
		})
	}
	return encode(rows)
}

struct AskingWorld {
	h Host
	t TestThings
mut:
	tokens map[string]string
	ids    map[string]string
}

fn (mut w AskingWorld) header(kind string, id string) !string {
	if kind == 'server' { return '' }
	key := kind + '/' + id
	if key !in w.tokens { w.tokens[key] = 'Bearer ' + w.h.token(kind, id)! }
	return w.tokens[key]
}

fn (w &AskingWorld) bind_ids(raw string) string {
	mut out := raw
	for old, id in w.ids { out = out.replace(old, id) }
	return out
}

fn (mut w AskingWorld) play_session(method string, raw string, ctx context.Context) !string {
	t := w.t
	args := thing_args(raw)!
	session := str_field(args, 'session')
	person := str_field(args, 'person')
	payload := encode(field(args, 'args'))
	match method {
		'reviews' {
			assert t.serve_request_types('test.request-session', review_forms(field(args, 'active') == json2.Any(true)), ctx)! == []
			return 'null'
		}
		'hold' {
			p := field(args, 'principal').as_map()
			kind := str_field(p, 'kind')
			id := str_field(p, if kind == 'person' { 'person' } else { 'session' })
			w.h.hold_session_requests(w.header(kind, id)!, session, ctx)!
			return 'true'
		}
		'raiseWorker', 'withdrawWorker', 'readWorker', 'pageWorker' {
			held := w.h.hold_session_requests(w.header('worker', session)!, session, ctx)!
			return held.call(method.all_before('Worker'), payload, ctx)!
		}
		'read', 'answer', 'decline' {
			held := w.h.hold_request(w.header('person', person)!, str_field(args, 'request'), ctx)!
			return held.call(method, payload, ctx)!
		}
		'page' { return t.request_inbox(w.header('person', person)!, 'page', payload, ctx)! }
		'raiseAsServer' { return t.raise_as_server(raw, ctx)! }
		'route' { return replay_route(t, args, ctx)! }
		'queue' { return queue_projection(t, ctx)! }
		'stored', 'members', 'destinations' { return compare_ask_rows(w.h, method)! }
		else { return t.call(method, raw, ctx)! }
	}
}

fn check_ask_case(c SessionAskCase, start i64) ! {
	ctx := context.background()
	mut clock := &AskClock{ now: start }
	h := ask_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	mut w := AskingWorld{
		h:   h
		t:   t
		ids: {
			c.minted[0]: t.owner(ctx)!.person
		}
	}
	for i, step in c.steps {
		where := 'session line ' + c.line.str() + ' step ' + i.str() + ' ' + step.method
		raw := w.bind_ids(step.args)
		if step.method == 'clock' {
			clock.now = people_time(field(thing_args(raw)!, 'now'))!
			continue
		}
		before := ask_state(h)!.revision
		answer := w.play_session(step.method, raw, ctx) or {
			assert step.refused, where + ' rejected ' + err.msg() + ' ' + raw.limit(120)
			want := thing_json(step.answer)!.str()
			if want == 'invalid/' {
				assert err.msg().starts_with(want), where + ' ' + err.msg()
			} else {
				assert err.msg() == want, where + ' ' + err.msg() + ' expected ' + want
			}
			assert ask_state(h)!.revision == before && step.minted == w.ids.len, where
			continue
		}
		assert !step.refused, where + ' accepted'
		if step.minted > w.ids.len {
			assert step.minted == w.ids.len + 1, where
			result := thing_json(answer)!
			id := if result is string {
				result.str()
			} else {
				str_field(result.as_map(), 'request')
			}
			assert directory_id(id) && id > w.ids[c.minted[w.ids.len - 1]], where
			w.ids[c.minted[w.ids.len]] = id
		}
		if step.method in ['read', 'readWorker', 'page', 'pageWorker', 'stored', 'members',
			'destinations', 'queue'] {
			assert ask_state(h)!.revision == before, where
		}
		actual := render(thing_json(answer)!, .canonical)
		expected := render(thing_json(w.bind_ids(step.answer))!, .canonical)
		mut pos := 0
		for pos < actual.len && pos < expected.len && actual[pos] == expected[pos] { pos++ }
		assert actual == expected, where + ' got ' + actual[pos..].limit(122) + ' expected ' + expected[pos..].limit(122)
	}
	assert w.ids.len == c.minted.len
}

fn session_cases(first int, last int) ! {
	trace := json2.decode[SessionAskTrace]($embed_file('testdata/session_requests.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && trace.cases.len == 16
	mut steps := 0
	mut refusals := 0
	watch := time.new_stopwatch()
	for i, c in trace.cases {
		if i >= first && i < last { check_ask_case(c, trace.start)! }
		steps += c.steps.len
		refusals += c.steps.filter(it.refused).len
	}
	assert steps == 279 && refusals == 29
	println('PASS session request callbacks ${first + 1} to ${last} in ${watch.elapsed().milliseconds()} ms')
}

fn test_worker_request_binding() ! { session_cases(0, 2)! }

fn test_worker_request_wakes() ! { session_cases(2, 4)! }

fn test_worker_request_status() ! { session_cases(4, 5)! }

fn test_worker_request_legacy() ! { session_cases(5, 7)! }

fn test_worker_request_removal() ! { session_cases(7, 8)! }

fn test_worker_request_target() ! { session_cases(8, 9)! }

fn test_worker_request_late_card() ! { session_cases(9, 10)! }

fn test_worker_request_archive() ! { session_cases(10, 11)! }

fn test_worker_request_failure() ! { session_cases(11, 13)! }

fn test_worker_request_deleted() ! { session_cases(13, 15)! }

fn test_worker_request_history() ! { session_cases(15, 16)! }

const demo_ask = '{"type":"pi.things.question","input":{"question":"Proceed?"},"why":"Review","origin":{"conversation":"2","toolCall":"call_1"},"invocation":"11"}'
const demo_reply = '{"answer":{"text":"Private answer"}}'

struct AskFixture {
	t       TestThings
	worker  HeldSessionRequests
	reader  HeldRequest
	header  string
	area    string
	session string
	id      string
}

fn new_ask_fixture(h Host, ctx context.Context) !AskFixture {
	t := h.things_store(ctx)!
	by := '{"kind":"plugin","plugin":"test.request-session"}'
	a := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Release","input":{},"by":' + by + '}', ctx)!
	area := thing_json(a)!.str()
	s := t.call('makeWorkspace', '{"workspace":' + a + ',"kind":"test.session","name":"Room","input":{"shared":true},"by":' + by + '}', ctx)!
	session := thing_json(s)!.str()
	p := t.call('createPerson', '{"name":"Recipient","madeBy":' + by + '}', ctx)!
	t.call('setRole', '{"workspace":' + a + ',"party":{"kind":"person","person":' + p + '},"role":"participant","source":' + by + ',"by":' + by + '}', ctx)!
	header := 'Bearer ' + h.token('worker', session)!
	worker := h.hold_session_requests(header, session, ctx)!
	id := str_field(thing_args(worker.call('raise', demo_ask, ctx)!)!, 'request')
	person := 'Bearer ' + h.token('person', thing_json(p)!.str())!
	return AskFixture{t, worker, h.hold_request(person, id, ctx)!, header, area, session, id}
}

fn wait_for_route(events chan string) !string {
	select {
		value := <-events {
			return value
		}
		6 * time.second {
		}
	}
	return error('route timed out')
}

fn run_bridge(t TestThings, route RequestRoute, ctx context.Context) bool {
	t.run_request_bridge(route, ctx) or { return false }
	return true
}

fn unreachable_route(_ string, _ string, _ context.Context) !string {
	assert false, 'routed a removed, leased or completed reference'
	return ''
}

fn test_session_bridge_allows_reply_before_card_and_retries() ! {
	mut parent := context.background()
	ctx, cancel := context.with_cancel(mut parent)
	mut clock := &AskClock{}
	h := ask_host(mut clock)!
	defer { h.close() or {} }
	defer { cancel() }
	f := new_ask_fixture(h, ctx)!
	t := f.t
	original := t.pending_request_deliveries(ctx)![0]
	release := chan bool{cap: 1}
	events := chan string{cap: 6}
	attempts := chan bool{cap: 1}
	attempts <- true
	target := f.session
	route := fn [events, release, attempts, target] (session string, raw string, _ context.Context) !string {
		assert target == session
		kind := str_field(thing_args(raw)!, 'kind')
		if kind == 'raised' {
			events <- 'card'
			select {
				_ := <-release {
				}
				8 * time.second {
					return error('card blocked')
				}
			}
			return '{"kind":"delivered","entry":"original card"}'
		}
		assert kind == 'settled' && raw.contains('Private answer')
		if attempts.len > 0 {
			_ := <-attempts
			events <- 'failed'
			return error(raw)
		}
		events <- 'retried'
		return '{"kind":"delivered","entry":"reply"}'
	}
	driver := spawn run_bridge(t, route, ctx)
	assert wait_for_route(events)! == 'card'
	if _ := t.run_request_bridge(unreachable_route, ctx) {
		assert false
	}
	assert !t.deliver_request(original, unreachable_route, ctx)!
	f.reader.call('answer', demo_reply, ctx)!
	assert wait_for_route(events)! == 'failed'
	watch := time.new_stopwatch()
	assert wait_for_route(events)! == 'retried'
	assert watch.elapsed() >= 900 * time.millisecond
	for t.pending_request_deliveries(ctx)!.len != 1 {
		if watch.elapsed() > 6 * time.second { return error('reply did not commit') }
		time.sleep(5 * time.millisecond)
	}
	assert t.pending_request_deliveries(ctx)![0].key == original.key
	release <- true
	for t.pending_request_deliveries(ctx)!.len != 0 {
		if watch.elapsed() > 6 * time.second { return error('card did not commit') }
		time.sleep(5 * time.millisecond)
	}
	cancel()
	stopped := driver.wait()
	assert stopped
	assert events.len == 0
	assert !t.deliver_request(original, unreachable_route, parent)!
	println('PASS live bridge, concurrent card and reply, exclusive claims, delayed retry and shutdown')
}

fn test_session_bridge_crash_retry_and_stale_jobs() ! {
	ctx := context.background()
	mut clock := &AskClock{}
	h := ask_host(mut clock)!
	f := new_ask_fixture(h, ctx)!
	f.reader.call('answer', demo_reply, ctx)!
	jobs := f.t.pending_request_deliveries(ctx)!
	assert jobs.len == 2
	assert f.t.deliver_request(jobs[0], fn (_ string, _ string, _ context.Context) !string {
		return '{"kind":"delivered","entry":"original card"}'
	}, ctx)!
	job := jobs[1]
	assert job.settlement
	assert !f.t.deliver_request(job, fn (_ string, raw string, _ context.Context) !string {
		assert raw.contains('Private answer')
		return error(raw)
	}, ctx)!
	assert thing_json(queue_projection(f.t, ctx)!)! == thing_json(json2.encode([{
		'key':     job.key
		'failure': reply_failed
	}]))!
	h.crash()!
	reopened := h.restart()!
	defer { reopened.close() or {} }
	t := reopened.things_store(ctx)!
	if _ := reopened.hold_session_requests(f.header, f.session, ctx) {
		assert false
	}
	saved := t.pending_request_deliveries(ctx)!
	assert saved.len == 1 && saved[0].key == job.key && saved[0].failure == reply_failed
	assert !t.deliver_request(job, fn (_ string, _ string, _ context.Context) !string {
		return '{"kind":"delivered","entry":"ok","unexpected":"Private answer"}'
	}, ctx)!
	assert t.pending_request_deliveries(ctx)! == saved
	assert t.deliver_request(job, fn (_ string, raw string, _ context.Context) !string {
		assert raw.contains('Private answer')
		return '{"kind":"delivered","entry":"settled"}'
	}, ctx)!
	assert !t.deliver_request(job, unreachable_route, ctx)!
	assert t.pending_request_deliveries(ctx)!.len == 0
	w := reopened.hold_session_requests('Bearer ' + reopened.token('worker', f.session)!, f.session, ctx)!
	w.call('raise', demo_ask.replace('call_1', 'call_2'), ctx)!
	stale := t.pending_request_deliveries(ctx)![0]
	t.call('removeWorkspace', json2.encode({
		'parent':    f.area
		'workspace': f.session
	}), ctx)!
	assert !t.deliver_request(stale, unreachable_route, ctx)!
	assert t.pending_request_deliveries(ctx)!.len == 0
	println('PASS crash recovery, safe errors, malformed acknowledgments, old tokens and stale references')
}

fn settle_simultaneously(f AskFixture, answer bool, ready chan bool, result chan string, ctx context.Context) {
	_ := <-ready
	if answer {
		response := f.reader.call('answer', demo_reply, ctx) or { err.msg() }
		result <- response
	} else {
		response := f.worker.call('withdraw', json2.encode({
			'request': f.id
		}), ctx) or { err.msg() }
		result <- response
	}
}

fn test_worker_settlements_are_serialized() ! {
	ctx := context.background()
	mut clock := &AskClock{}
	h := ask_host(mut clock)!
	defer { h.close() or {} }
	f := new_ask_fixture(h, ctx)!
	ready := chan bool{cap: 2}
	result := chan string{cap: 2}
	before := ask_state(h)!.revision
	spawn settle_simultaneously(f, true, ready, result, ctx)
	spawn settle_simultaneously(f, false, ready, result, ctx)
	ready <- true
	ready <- true
	first := wait_for_route(result)!
	second := wait_for_route(result)!
	withdrawal := if first.contains('"status"') { first } else { second }
	answer := if first.contains('"status"') { second } else { first }
	actual := f.t.request_outcome(f.id, ctx)!
	kind := str_field(thing_args(actual)!, 'kind')
	assert kind in ['resolved', 'closed'] && str_field(thing_args(withdrawal)!, 'status') == kind
	if kind == 'resolved' {
		assert answer == actual
	} else {
		assert answer == 'invalid/requestSettled' && str_field(thing_args(actual)!, 'why') == 'withdrawn'
	}
	assert ask_state(h)!.revision == before + 1 && f.t.pending_request_deliveries(ctx)!.len == 2
	println('PASS racing withdrawal and answer commit a single outcome')
}

fn test_session_ask_timings() ! {
	ctx := context.background()
	mut clock := &AskClock{}
	h := ask_host(mut clock)!
	defer { h.close() or {} }
	f := new_ask_fixture(h, ctx)!
	query := json2.encode({
		'request': f.id
	})
	before := ask_state(h)!.revision
	mut retries := []i64{}
	mut lookups := []i64{}
	mut pending := []i64{}
	for i in 0 .. 35 {
		mut watch := time.new_stopwatch()
		receipt := f.worker.call('raise', demo_ask, ctx)!
		retry := watch.elapsed().microseconds()
		watch.restart()
		status := f.worker.call('read', query, ctx)!
		read := watch.elapsed().microseconds()
		watch.restart()
		jobs := f.t.pending_request_deliveries(ctx)!
		scan := watch.elapsed().microseconds()
		assert str_field(thing_args(receipt)!, 'request') == f.id && str_field(thing_args(status)!, 'status') == 'open'
		assert jobs.len == 1 && jobs[0].request == f.id
		if i >= 5 {
			retries << retry
			lookups << read
			pending << scan
		}
	}
	assert ask_state(h)!.revision == before
	println('Session timings (microseconds) ' + json2.encode({
		'retry':   retries
		'status':  lookups
		'pending': pending
	}))
}

fn test_worker_bridge_stops_and_recovers_unacknowledged_work() ! {
	ctx := context.background()
	mut clock := &AskClock{}
	h := ask_host(mut clock)!
	f := new_ask_fixture(h, ctx)!
	t := f.t
	job := t.pending_request_deliveries(ctx)![0]
	// A callback that returns after a restore cannot acknowledge even
	// if the restored store has the same key and payload.
	stale := t.deliver_request(job, fn [t] (_ string, _ string, run context.Context) !string {
		token := t.begin_request_restore(run)!
		t.end_request_restore(token, run)!
		return '{"kind":"delivered","entry":"before restore"}'
	}, ctx)!
	assert !stale && t.pending_request_deliveries(ctx)! == [job]
	events := chan string{cap: 2}
	driver := spawn run_bridge(t, fn [events] (_ string, _ string, run context.Context) !string {
		events <- 'started'
		watch := time.new_stopwatch()
		for !thing_cancelled(run) {
			if watch.elapsed() > 5 * time.second { return error('no shutdown signal') }
			time.sleep(5 * time.millisecond)
		}
		events <- 'cancelled'
		return error('stopped')
	}, ctx)
	assert wait_for_route(events)! == 'started'
	h.crash()!
	stopped := driver.wait()
	assert stopped && events.len == 1 && wait_for_route(events)! == 'cancelled'
	reopened := h.restart()!
	defer { reopened.close() or {} }
	after := reopened.things_store(ctx)!
	assert after.pending_request_deliveries(ctx)! == [job]
	assert after.deliver_request(job, fn (_ string, _ string, _ context.Context) !string {
		return '{"kind":"gone"}'
	}, ctx)!
	assert after.pending_request_deliveries(ctx)!.len == 0
	println('PASS restore invalidation, cancellation inside a route and recovery of interrupted work')
}
