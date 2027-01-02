module testing

import context
import hashish.internal.chord
import hashish.internal.model { digest, encode, field, render, sorted_keys, str_field }
import json2
import rand
import time

struct ApprovalTrace {
	revision string
	start    i64
	cases    []ApprovalCase
}

struct ApprovalCase {
	line   int
	title  string
	minted []string
	steps  []ApprovalStep
}

struct ApprovalStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

@[heap]
struct ApprovalClock {
mut:
	now       i64 = 1735689600000
	commit_at i64
}

fn approval_host(mut clock ApprovalClock) !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn [mut clock] () i64 {
				at := clock.now
				if clock.commit_at != 0 {
					clock.now = clock.commit_at
					clock.commit_at = 0
				}
				return at
			}
		})!]
	})!
}

fn approval_state(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

struct ApprovalWorld {
mut:
	h       Host
	t       TestThings
	clock   &ApprovalClock
	headers map[string]string
	ids     map[string]string
	notices map[string]string
	access  int = -1
}

fn (mut w ApprovalWorld) token(kind string, id string) !string {
	if kind == 'server' { return '' }
	key := kind + '/' + id
	if key !in w.headers { w.headers[key] = 'Bearer ' + w.h.token(kind, id)! }
	return w.headers[key]
}

fn (mut w ApprovalWorld) principal(p map[string]json2.Any) !string {
	kind := str_field(p, 'kind')
	return w.token(if kind == 'agent' { 'worker' } else { kind }, str_field(p, if kind == 'person' {
		'person'
	} else {
		'session'
	}))!
}

fn (w &ApprovalWorld) bind(s string) string {
	mut out := s
	for old, id in w.ids { out = out.replace(old, id) }
	return out
}

fn approval_rows(h Host, args map[string]json2.Any, table string) !string {
	snapshot := approval_state(h)!
	mut rows := []json2.Any{}
	for key in sorted_keys(snapshot.docs.keys()) {
		row := field(snapshot.docs, key).as_map()
		if key.starts_with('request/') {
			id := field(row, 'request')
			match table {
				'requests' {
					rows << json2.Any({
						'request': id
					})
				}
				'request-addressees' {
					for person in question_members(row) {
						reply := field(field(row, 'replies').as_map(), person).as_map()
						rows << json2.Any({
							'request':     id
							'person':      person
							'respondedAt': field(reply, 'at')
						})
					}
				}
				'request-conversations' {
					origin := field(row, 'origin').as_map()
					rows << json2.Any({
						'request':      id
						'conversation': field(origin, 'conversation')
						'toolCall':     field(origin, 'toolCall')
						'card':         delivery_status(row, false)
						'delivery':     delivery_status(row, true)
					})
				}
				else {}
			}
		}
		if key.starts_with(approval_prefix) && table == 'elevation-approvals' {
			rows << json2.Any(row)
		}
		if key.starts_with('workspace/') && table == 'workspaces' {
			rows << json2.Any({
				'workspace': field(row, 'workspace')
			})
		}
		if key.starts_with(end_prefix) && table == 'elevation-ends' {
			rows << json2.Any({
				'session': field(row, 'session')
				'at':      field(row, 'at')
				'place':   field(row, 'place')
				'why':     field(row, 'why')
			})
		}
		if table in ['grants', 'roles', 'elevations'] {
			if 'party' in args && field(row, 'party') != field(args, 'party') { continue }
			if 'workspace' in args && field(row, 'at') != field(args, 'workspace') { continue }
			if key.starts_with('elevation/') && table != 'roles' {
				rows << json2.Any({
					'at':      field(row, 'at')
					'party':   field(row, 'party')
					'by':      field(row, 'by')
					'until':   field(row, 'until')
					'request': field(row, 'request')
				})
			}
			if key.starts_with('role/') && table == 'roles' {
				rows << json2.Any({
					'at':   field(row, 'at')
					'role': field(row, 'role')
				})
			}
		}
	}
	return encode(rows)
}

@[heap]
struct EndCapture {
mut:
	main int
	body string
}

fn (mut w ApprovalWorld) place_end(args map[string]json2.Any, expect string, ctx context.Context) !string {
	expected := thing_args(expect)!
	original := str_field(expected, 'id')
	main := field(args, 'main')
	fail := field(args, 'failed') == json2.Any(true)
	state := approval_state(w.h)!
	for job in w.t.pending_request_deliveries(ctx)! {
		if !job.key.starts_with('elevation:') || job.session != str_field(args, 'session') {
			continue
		}
		if original in w.notices && job.request != w.notices[original] { continue }
		row := field(state.docs, end_prefix + job.request).as_map()
		if field(row, 'place') != field(expected, 'place') { continue }
		if original !in w.notices {
			assert job.request !in w.notices.values()
			w.notices[original] = job.request
		}
		mut cap := &EndCapture{}
		done := w.t.deliver_request(job, fn [mut cap, main, fail] (_ string, payload string, _ context.Context) !string {
			if payload == choose_end_main {
				cap.main++
				return encode(main)
			}
			assert cap.body == ''
			cap.body = payload
			if fail { return error('offline') }
			return '{"kind":"delivered","entry":"1"}'
		}, ctx)!
		assert done != fail && cap.main == int('main' in args)
		assert str_field(thing_args(cap.body)!, 'id') == 'elevation:' + job.request
		return cap.body.replace('elevation:' + job.request, original)
	}
	return error('notice missing')
}

fn (mut w ApprovalWorld) call(method string, raw string, expected string, ctx context.Context) !string {
	t := w.t
	args := thing_args(raw)!
	person := str_field(args, 'person')
	request := str_field(args, 'request')
	session := str_field(args, 'session')
	workspace := str_field(args, 'workspace')
	payload := encode(field(args, 'args'))
	match method {
		'clock' { w.clock.now = people_time(field(args, 'now'))! }
		'hold' {
			w.h.hold_session_requests(w.principal(field(args, 'principal').as_map())!, session, ctx)!
			return 'true'
		}
		'holdRequest' {
			w.h.hold_request(w.principal(field(args, 'principal').as_map())!, request, ctx)!
			return 'true'
		}
		'raiseWorker', 'readWorker' {
			held := w.h.hold_session_requests(w.token('worker', session)!, session, ctx)!
			return held.call(method.all_before('Worker'), payload, ctx)!
		}
		'raiseAsServer' { return t.raise_as_server(raw, ctx)! }
		'read', 'answer', 'decline', 'respondRight' {
			held := w.h.hold_request(w.token('person', person)!, request, ctx)!
			if method == 'respondRight' {
				return encode(field(thing_args(held.call('rights', '{}', ctx)!)!, 'respond'))
			}
			if 'commitAt' in args { w.clock.commit_at = people_time(field(args, 'commitAt'))! }
			return held.call(method, payload, ctx)!
		}
		'page' { return t.request_inbox(w.token('person', person)!, 'page', payload, ctx)! }
		'workspacePrivacy' {
			return json2.encode({
				'private': 'private/' + workspace in approval_state(w.h)!.docs
			})
		}
		'grants', 'roles' { return approval_rows(w.h, args, method)! }
		'observe' { return approval_rows(w.h, args, str_field(args, 'table'))! }
		'takeBack' {
			if 'caller' !in args { return t.call(method, raw, ctx)! }
			t.take_back(w.principal(field(args, 'caller').as_map())!, workspace, encode(field(args, 'party')), ctx)!
		}
		'moveWorkspace' { t.call(method, raw, ctx)! }
		'expire' { return t.expire_elevations(ctx)!.str() }
		'endRoute' { return w.place_end(args, expected, ctx)! }
		'storedEnd' {
			// Simulate a store which died after persisting an end but
			// before the first notification could be attempted.
			mut row := args.clone()
			row['why'] = 'expired'
			row['by'] = ''
			row['conversation'] = ''
			before := approval_state(w.h)!
			chord.commit(w.h.runtime.dirs.state, record_scope, directory_object, before.revision, rand.uuid_v4(),
				digest(json2.Any(row)), {
					end_prefix + str_field(args, 'id'): json2.Any(row)
				}, [])!
		}
		'reopen' {
			w.h.crash()!
			w.h = w.h.restart()!
			w.t = w.h.things_store(ctx)!
			w.headers.clear()
		}
		'accessChanged' {
			next := t.request_access_revision(ctx)!
			changed := next != w.access
			w.access = next
			return changed.str()
		}
		else { return t.call(method, raw, ctx)! }
	}
	return 'null'
}

fn check_approval_case(c ApprovalCase, start i64) ! {
	ctx := context.background()
	mut clock := &ApprovalClock{ now: start }
	h := approval_host(mut clock)!
	t := h.things_store(ctx)!
	mut w := ApprovalWorld{
		h:     h
		t:     t
		clock: clock
		ids:   {
			c.minted[0]: t.owner(ctx)!.person
		}
	}
	defer { w.h.close() or {} }
	for i, s in c.steps {
		where := 'elevation line ' + c.line.str() + ' step ' + i.str() + ' ' + s.method
		before := approval_state(w.h)!.revision
		answer := w.call(s.method, w.bind(s.args), w.bind(s.answer), ctx) or {
			assert s.refused, where + ' rejected ' + err.msg()
			want := thing_json(s.answer)!.str()
			if want == 'invalid/' {
				assert err.msg().starts_with('invalid/'), where + ' ' + err.msg()
			} else {
				assert err.msg() == want, where + ' ' + err.msg() + ' expected ' + want
			}
			assert approval_state(w.h)!.revision == before && s.minted == w.ids.len, where
			continue
		}
		assert !s.refused, where + ' accepted'
		if s.minted > w.ids.len {
			assert s.minted == w.ids.len + 1, where
			result := thing_json(answer)!
			id := if result is string {
				result.str()
			} else {
				str_field(result.as_map(), 'request')
			}
			assert directory_id(id) && id > w.ids[c.minted[w.ids.len - 1]], where
			w.ids[c.minted[w.ids.len]] = id
		}
		if s.method in ['hold', 'holdRequest', 'respondRight', 'read', 'readWorker', 'observe',
			'grants', 'roles', 'page', 'workspacePrivacy', 'accessChanged'] {
			assert approval_state(w.h)!.revision == before, where
		}
		actual := render(thing_json(answer)!, .canonical)
		expected := render(thing_json(w.bind(s.answer))!, .canonical)
		mut at := 0
		for at < actual.len && at < expected.len && actual[at] == expected[at] { at++ }
		assert actual == expected, where + ' got ' + actual[at..].limit(144) + ' expected ' + expected[at..].limit(144)
	}
	assert w.ids.len == c.minted.len
}

fn approval_cases(first int, last int) ! {
	trace := json2.decode[ApprovalTrace]($embed_file('testdata/request_elevation.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && trace.cases.len == 33
	mut count := 0
	for c in trace.cases[first - 1..last] {
		check_approval_case(c, trace.start)!
		count += c.steps.len
	}
	println('PASS elevation callbacks ' + first.str() + ' to ' + last.str() + ' in ' + count.str() + ' steps')
}

fn test_approval_admission() ! { approval_cases(1, 4)! }

fn test_approval_retries() ! { approval_cases(5, 6)! }

fn test_approval_membership() ! { approval_cases(7, 8)! }

fn test_approval_settlement() ! { approval_cases(9, 10)! }

fn test_approval_scope() ! { approval_cases(11, 13)! }

fn test_approval_competition() ! { approval_cases(14, 17)! }

fn test_approval_notices() ! { approval_cases(18, 19)! }

fn test_approval_recovery() ! { approval_cases(20, 22)! }

fn test_approval_archives() ! { approval_cases(23, 25)! }

fn test_approval_renewals() ! { approval_cases(26, 27)! }

fn test_approval_privacy() ! { approval_cases(28, 30)! }

fn test_approval_cold_start() ! { approval_cases(31, 33)! }

struct ApprovalRoom {
	at      string
	session string
	worker  HeldSessionRequests
}

fn make_approval_room(h Host, t TestThings, ctx context.Context) !ApprovalRoom {
	area := t.call('makeWorkspace', '{"workspace":"pi","kind":"test.area","name":"Release","input":{},"by":{"kind":"plugin","plugin":"test.request-elevation"}}', ctx)!
	session := thing_json(t.call('makeWorkspace', '{"workspace":' + area + ',"kind":"test.session","name":"Automation","input":{"shared":true},"by":{"kind":"plugin","plugin":"test.request-elevation"}}', ctx)!)!.str()
	token := 'Bearer ' + h.token('worker', session)!
	return ApprovalRoom{thing_json(area)!.str(), session, h.hold_session_requests(token, session, ctx)!}
}

fn approval_args(at string, conversation string, invocation int) string {
	return encode({
		'type':       json2.Any(elevation_type)
		'workspace':  at
		'why':        'Install release tools'
		'origin':     {
			'conversation': json2.Any(conversation)
			'toolCall':     'call_' + invocation.str()
		}
		'invocation': invocation.str()
		'input':      map[string]json2.Any{}
	})
}

fn approve_at(at string, until i64) string {
	return encode({
		'answer': json2.Any({
			'workspace': json2.Any(at)
			'until':     until
		})
	})
}

fn parallel_elevation(room ApprovalRoom, attempt int, ready chan bool, results chan string) {
	_ := <-ready
	value := room.worker.call('raise', approval_args(room.at, attempt.str(), attempt), context.background()) or { err.msg() }
	results <- value
}

fn parallel_approval(held HeldRequest, value string, ready chan bool, results chan string) {
	_ := <-ready
	reply := held.call('answer', value, context.background()) or { err.msg() }
	results <- reply
}

fn test_elevation_competitors_and_joined_conversations_survive_restart() ! {
	ctx := context.background()
	mut clock := &ApprovalClock{}
	h := approval_host(mut clock)!
	t := h.things_store(ctx)!
	room := make_approval_room(h, t, ctx)!
	ada := t.person('Ada', [room.at], 'admin', ctx)!
	bo := t.person('Bo', [room.at], 'admin', ctx)!
	ready := chan bool{cap: 2}
	results := chan string{cap: 2}
	spawn parallel_elevation(room, 2, ready, results)
	spawn parallel_elevation(room, 3, ready, results)
	ready <- true
	ready <- true
	first := <-results
	second := <-results
	assert first == second
	id := str_field(thing_args(first)!, 'request')
	third := room.worker.call('raise', approval_args(room.at, '2', 4), ctx)!
	assert third == first && t.pending_request_deliveries(ctx)!.len == 2
	a := h.hold_request('Bearer ' + h.token('person', ada.person)!, id, ctx)!
	b := h.hold_request('Bearer ' + h.token('person', bo.person)!, id, ctx)!
	before := approval_state(h)!.revision
	spawn parallel_approval(a, approve_at(room.at, clock.now + 60000), ready, results)
	spawn parallel_approval(b, approve_at(room.at, clock.now + 60000), ready, results)
	ready <- true
	ready <- true
	x := <-results
	y := <-results
	assert (x == 'invalid/requestSettled') != (y == 'invalid/requestSettled')
	winner := if x == 'invalid/requestSettled' { y } else { x }
	assert t.request_outcome(id, ctx)! == winner
	saved := approval_state(h)!
	assert saved.revision == before + 1
	assert 'private/' + room.session in saved.docs && approval_prefix + room.session in saved.docs
	assert saved.docs.keys().filter(it.starts_with('elevation/')).len == 1
	assert t.pending_request_deliveries(ctx)!.len == 4
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	reopened := next.things_store(ctx)!
	worker := next.hold_session_requests('Bearer ' + next.token('worker', room.session)!, room.session, ctx)!
	for n in [2, 3, 4] {
		retry := worker.call('raise', approval_args(room.at, if n == 4 { '2' } else { n.str() }, n), ctx)!
		assert retry == first.replace('open', 'resolved')
	}
	assert approval_state(next)!.revision == saved.revision
	mut seen := map[string]bool{}
	for job in reopened.pending_request_deliveries(ctx)! {
		assert job.key !in seen
		seen[job.key] = true
		conv := job.key.all_after_last(':')
		assert conv in ['2', '3']
		ok := reopened.deliver_request(job, fn [conv] (_ string, raw string, _ context.Context) !string {
			payload := thing_args(raw)!
			assert str_field(payload, 'conversation') == conv && 'result' !in payload && 'answer' !in payload
			if str_field(payload, 'kind') == 'card' {
				assert str_field(payload, 'toolCall') == 'call_' + conv
			} else {
				assert str_field(payload, 'kind') == 'notice' && str_field(payload, 'status') == 'resolved'
			}
			return '{"kind":"delivered","entry":"placed"}'
		}, ctx)!
		assert ok
	}
	assert seen.len == 4 && reopened.pending_request_deliveries(ctx)!.len == 0
	println('PASS competing workers and approvers, one grant, two conversations, four independent placements and restart')
}

fn test_elevation_session_end_choice_is_durable() ! {
	ctx := context.background()
	mut clock := &ApprovalClock{}
	h := approval_host(mut clock)!
	t := h.things_store(ctx)!
	room := make_approval_room(h, t, ctx)!
	party := json2.Any({
		'kind':    json2.Any('agent')
		'session': room.session
	})
	t.call('elevate', encode({
		'workspace': json2.Any(room.at)
		'party':     party
		'by':        {
			'kind': json2.Any('manual')
		}
		'until':     clock.now + 100
	}), ctx)!
	clock.now += 101
	assert t.expire_elevations(ctx)! == 1
	job := t.pending_request_deliveries(ctx)![0]
	wrong := t.deliver_request(job, fn (_ string, raw string, _ context.Context) !string {
		assert raw == choose_end_main
		return '{"kind":"delivered","entry":"invalid"}'
	}, ctx)!
	assert !wrong
	failed := t.deliver_request(job, fn (_ string, raw string, _ context.Context) !string {
		if raw == choose_end_main { return '{"kind":"main","conversation":"19"}' }
		assert str_field(thing_args(raw)!, 'conversation') == '19'
		return error('offline')
	}, ctx)!
	assert !failed
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	after := next.things_store(ctx)!
	assert after.pending_request_deliveries(ctx)! == [job]
	done := after.deliver_request(job, fn (_ string, raw string, _ context.Context) !string {
		assert raw != choose_end_main
		assert str_field(thing_args(raw)!, 'conversation') == '19'
		return '{"kind":"delivered","entry":"sent"}'
	}, ctx)!
	assert done && after.pending_request_deliveries(ctx)!.len == 0
	println('PASS refused malformed main lookup and retained chosen conversation through bridge failure and restart')
}

fn test_elevation_timings() ! {
	ctx := context.background()
	mut clock := &ApprovalClock{}
	h := approval_host(mut clock)!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	room := make_approval_room(h, t, ctx)!
	admin := t.person('Ada', [room.at], 'admin', ctx)!
	header := 'Bearer ' + h.token('person', admin.person)!
	value := approve_at(room.at, clock.now + 3600000)
	mut asks := []i64{}
	mut approvals := []i64{}
	mut retries := []i64{}
	for i in 1 .. 36 {
		raw := approval_args(room.at, '1', i)
		mut watch := time.new_stopwatch()
		first := room.worker.call('raise', raw, ctx)!
		raised := watch.elapsed().microseconds()
		id := str_field(thing_args(first)!, 'request')
		held := h.hold_request(header, id, ctx)!
		watch.restart()
		reply := held.call('answer', value, ctx)!
		applied := watch.elapsed().microseconds()
		assert str_field(thing_args(reply)!, 'kind') == 'resolved'
		before := approval_state(h)!.revision
		watch.restart()
		receipt := room.worker.call('raise', raw, ctx)!
		repeated := watch.elapsed().microseconds()
		assert receipt == first.replace('open', 'resolved') && approval_state(h)!.revision == before
		if i > 5 {
			asks << raised
			approvals << applied
			retries << repeated
		}
	}
	println('Elevation timings (microseconds) ' + json2.encode({
		'ask':     asks
		'approve': approvals
		'retry':   retries
	}))
}
