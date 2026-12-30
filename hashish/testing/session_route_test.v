module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field, string_list }
import json2
import time

struct RouteCorpus {
	revision string
	checks   []RouteCheck
	declared []string
	grants   []RouteGrant
	cases    []RouteCase
}

struct RouteCheck {
	kind     int
	key      string
	own      bool
	ask      bool
	rank     int
	refused  bool
	decision int
	granted  []string
}

struct RouteGrant {
	rank   int
	worker bool
	ticks  []string
}

struct RouteCase {
	title  string
	one    bool
	minted []string
	steps  []RouteStep
}

struct RouteStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn route_corpus() !RouteCorpus {
	trace := json2.decode[RouteCorpus]($embed_file('@VMODROOT/hashish/testing/testdata/pi-session-route.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 9 && trace.grants.len == 10 && trace.checks.len == 50
	return trace
}

fn test_pinned_session_admission_and_object_grants() ! {
	trace := route_corpus()!
	mut people := map[int][]string{}
	for grant in trace.grants {
		mut ticks := []string{}
		for i, tick in agent_tick_names {
			if contracts.session_agent_tick(grant.rank, i + 1, grant.worker) { ticks << tick }
		}
		ticks.sort()
		assert ticks == grant.ticks
		if !grant.worker { people[grant.rank] = ticks }
	}
	for c in trace.checks {
		assert contracts.session_inquiry(c.kind, c.key == 'person:a', c.own) == c.ask
		assert contracts.session_link(c.kind, c.rank > 0, c.refused) == c.decision
		given := if c.rank == 0 {
			SessionAccess{}
		} else {
			SessionAccess{1, 'agent', people[c.rank]!, c.refused}
		}
		assert session_granted(c.kind, c.own, trace.declared, given) == c.granted
	}
	println('Matched 50 Pi route decisions and 10 role projections.')
}

const route_hash = 'c0ffeefeedb00b00'

struct RouteRig {
	starts  chan SessionCaller = chan SessionCaller{cap: 32}
	stops   chan bool          = chan bool{cap: 32}
	actions chan int           = chan int{cap: 256}
}

fn (r RouteRig) worker(signal chord.LiveSignal) SessionObject {
	return SessionObject{
		name:          'test.probe'
		version:       1
		fingerprint:   route_hash
		ticks:         ['send', 'unused', 'read', 'configure']
		requires_tick: {
			0: 'read'
			1: 'send'
			2: 'configure'
			4: 'configure'
		}
		admit:         fn [r, signal] (caller SessionCaller, _ json2.Any) !ObjectBinding {
			r.starts <- caller
			return ObjectBinding{
				permissions: [0, 1, 2, 3, 4]
				followed:    {
					0: signal
				}
				methods:     [0, 1, 2, 3, 4]
				payloads:    {
					4: PayloadMethod{
						schema: PayloadSchema{ arguments: true, result: true }
						invoke: fn [r] (value Payload) !Payload {
							r.actions <- 4
							return value
						}
					}
				}
				live:        fn () bool { return true }
				invoke:      fn [r, caller] (method int, _ json2.Any) !json2.Any {
					r.actions <- method
					return json2.Any(caller.caller_key)
				}
				close:       fn [r] () ! { r.stops <- true }
			}
		}
	}
}

fn route_object(client LocalClient, session string) !ClientObject {
	return client.hold_session(session, 'test.probe', 1, route_hash, {
		'session': json2.Any(session)
	}, [0])!
}

fn route_host() !Host {
	return test_server(Options{ plugins: [people_plugin(PeopleConfig{ session_agents: true })!] })!
}

fn route_header(h Host, principal map[string]json2.Any) !string {
	kind := str_field(principal, 'kind')
	id := str_field(principal, if kind == 'worker' { 'session' } else { 'person' })
	return 'Bearer ' + h.token(kind, id)!
}

fn route_lookup(t TestThings, h Host, args map[string]json2.Any) !SessionAccess {
	principal := field(args, 'principal').as_map()
	session := str_field(args, 'session')
	key := str_field(args, 'callerKey')
	if str_field(principal, 'kind') == 'server' { return t.server_session_access(session, key)! }
	return t.session_access(route_header(h, principal)!, session, key)!
}

fn route_replace(raw string, ids map[string]string) string {
	mut text := raw
	for alias, id in ids { text = text.replace(alias, id) }
	return text
}

fn route_methods(w HeldWorkspace, ctx context.Context) ![]string {
	rights := w.rights(ctx)!
	mut names := []string{}
	if w.creation_menu(ctx)!.read(ctx)!.kinds.len > 0 { names << 'makeThing' }
	if rights.move { names << ['moveThing', 'removeThing'] }
	if rights.rename { names << ['setName', 'renameThing'] }
	if rights.hide { names << 'hideThing' }
	if rights.share { names << 'setRole' }
	return names
}

fn replay_session_route(case RouteCase) ! {
	ctx := context.background()
	items := if case.one { ['test.defaults'] } else { ['test.board'] }
	h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ session_agents: true, session_items: items })!] })!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	mut ids := {
		case.minted[0]: t.owner(ctx)!.person
	}
	rig := RouteRig{}
	state := chord.new_live_state()
	view := state.writable(0)!
	mut routes := []SessionRoute{}
	mut listener := ?Loopback(none)
	mut held := ?ClientObject(none)
	for i, step in case.steps {
		where := case.title + ' / ' + i.str() + ' ' + step.method
		raw := route_replace(step.args, ids)
		args := thing_args(raw)!
		answer := route_replace(step.answer, ids)
		session := str_field(args, 'session')
		match step.method {
			'makeWorkspace', 'createPerson', 'agent', 'makeGroup' {
				key := thing_json(step.answer)!.str()
				assert key == case.minted[ids.len], where
				id := if step.method == 'agent' {
					access := t.server_session_access(session, 'worker:' + session)!
					assert access.ticks == ['archive', 'configure', 'read', 'spawn'], where
					routes << t.session_route(session, [rig.worker(view.signal())])!
					access.agent_thing
				} else {
					thing_json(t.call(step.method, raw, ctx)!)!.str()
				}
				assert directory_id(id) && id !in ids.values(), where
				ids[key] = id
			}
			'setRole', 'setArchived', 'unsetRole', 'setPrivate', 'addToGroup' {
				t.call(step.method, raw, ctx)!
			}
			'queries' {
				readers, lookups := route_counts(t)!
				assert readers == 0 && lookups.str() == answer, where
			}
			'granted' {
				given := t.server_session_access(session, str_field(args, 'callerKey'))!
				assert (given.agent_thing == '') == step.refused, where
				if !step.refused {
					assert given.agent_members() == json2.decode[[]string](answer)!, where
				}
			}
			'methods', 'edit' {
				header := 'Bearer ' + h.token('person', str_field(args, 'person'))!
				at := str_field(args, 'workspace')
				w := h.hold_workspace(header, at, ctx)!
				if step.method == 'methods' {
					assert route_methods(w, ctx)! == json2.decode[[]string](answer)!, where
				} else {
					op := str_field(args, 'op')
					input := field(args, 'input')
					before := chord.read(h.runtime.dirs.state, record_scope, directory_object)!.revision
					reply := w.edit(op, encode(input), ctx) or {
						reason := err.msg()
						assert step.refused && op == 'moveThing', where + ' ' + op + ' ' + reason
						assert reason == 'invalid/mayNotMove', where + ' ' + reason
						after := chord.read(h.runtime.dirs.state, record_scope, directory_object)!
						assert after.revision == before, where
						key := 'thing/' + str_field(input.as_map(), 'thing')
						assert str_field(after.docs[key]!.as_map(), 'workspace') == str_field(input.as_map(), 'from'), where
						continue
					}
					assert !step.refused, where + ' unexpected grant'
					if op == 'makeThing' {
						key := thing_json(step.answer)!.str()
						assert key == case.minted[ids.len], where
						id := thing_json(reply)!.str()
						assert directory_id(id) && id !in ids.values(), where
						ids[key] = id
						if case.one {
							if _ := w.edit(op, encode(input), ctx) {
								assert false, where
							}
						}
					} else if op == 'setName' {
						info := thing_args(t.workspace_info(header, at, ctx)!)!
						assert field(info, 'name') == field(input.as_map(), 'name'), where
					}
				}
			}
			'ask', 'answer' {
				received := route_lookup(t, h, args) or {
					assert step.refused && err.msg() == 'forbidden', where
					continue
				}
				assert !step.refused, where
				if answer == 'null' {
					assert received.agent_thing == '' && received.ticks.len == 0, where
				} else {
					expected := thing_args(answer)!
					assert received.agent_thing == str_field(expected, 'agentThing'), where
					assert received.ticks == string_list(expected, 'ticks'), where
				}
			}
			'probe' {
				if listener == none { listener = h.loopback(ListenerOptions{ sessions: routes })! }
				site := listener or { return error(where) }
				p := field(args, 'principal').as_map()
				kind := str_field(p, 'kind')
				id := str_field(p, if kind == 'person' { 'person' } else { 'session' })
				client := site.client(kind, id)!
				before := rig.starts.len
				probe := route_object(client, session) or {
					assert step.refused && answer == 'false', where
					assert err.msg() == 'forbidden', err.msg()
					assert client.principal()!.id == id && rig.starts.len == before, where
					continue
				}
				assert !step.refused && answer == 'true' && rig.starts.len == before + 1, where
				observed := <-rig.starts
				assert observed.caller_key == 'person:' + id && observed.session == session, where
				held = probe
			}
			'state' {
				obj := held or { return error(where) }
				if _ := obj.updates() {
					assert answer == '"live"', where
				} else {
					assert answer == '"failed"' && rig.stops.len == 1, where
				}
			}
			else { return error(where) }
		}
		assert ids.len == step.minted, where
	}
}

fn test_pinned_session_route_callbacks() ! {
	trace := route_corpus()!
	mut actions := 0
	for case in trace.cases {
		replay_session_route(case) or { return error(case.title + ' / ' + err.msg()) }
		actions += case.steps.len
	}
	assert actions == 115
	println('Replayed nine Pi route and access cases with 115 actions.')
}

fn route_static(name string, rig RouteRig, signal chord.LiveSignal, refused chan bool) SessionRoute {
	return SessionRoute{
		session: name
		objects: [rig.worker(signal)]
		access:  fn [refused] (actor Actor) SessionAccess {
			if actor.id != 'ann' { return SessionAccess{ refused: true } }
			return SessionAccess{1, 'agent', ['read', 'send'], refused.len != 0}
		}
	}
}

fn route_page(site Loopback, cases CaseWaits) !OpenedPage {
	return site.link_page(cases, PageOptions{ person: 'ann' }, fn (_ LocalClient, request BrowserRequest) !BrowserReply {
		return BrowserReply{ page: request.page, sequence: request.sequence, ok: true }
	})!
}

fn feed_text(object ClientObject) !string {
	count := object.updates()!.values[0]!.int()
	return count.str() + if 0 in object.permissions { ' sends' } else { ' reads' }
}

fn test_linked_session_page_and_unnamed_stand_ins() ! {
	for named in [false, true] {
		h := test_server(Options{})!
		defer { h.close() or {} }
		cases := new_case_waits('session')
		defer { cases.end(false) }
		rig := RouteRig{}
		state := chord.new_live_state()
		view := state.writable(0)!
		refused := chan bool{cap: 1}
		route := route_static('release-notes', rig, view.signal(), refused)
		site := h.loopback(ListenerOptions{ sessions: if named { [route] } else { []SessionRoute{} } })!
		page := route_page(site, cases)!
		client := page.client
		if _ := route_object(client, 'other') {
			assert false
		} else {
			assert err.msg() == 'forbidden'
		}
		assert rig.starts.len == 0 && client.principal()!.id == 'ann'
		if !named {
			page.close()!
			continue
		}
		first := route_object(client, 'release-notes')!
		assert first.permissions == [0, 2] && feed_text(first)! == '0 sends'
		view.set(1)!
		assert feed_text(first)! == '1 sends'
		second := site.client('person', 'ann')!
		assert second.principal()!.sign_in != page.person.sign_in
		copy := route_object(second, 'release-notes')!
		a := <-rig.starts
		b := <-rig.starts
		assert a == b && a.caller_key == 'person:ann' && a.ticks == ['send', 'read']
		assert first.call(1, json2.null)!.str() == 'person:ann'
		for method in [2, 3] {
			if _ := first.call(method, json2.null) {
				assert false
			}
		}
		if _ := first.call_payload(4, Payload('hello'.bytes()), PayloadSchema{true, true}) {
			assert false
		}
		assert rig.actions.len == 1
		action := <-rig.actions
		assert action == 1
		page.close()!
		if _ := first.updates() {
			assert false
		}
		assert feed_text(copy)! == '1 sends'
		refused <- true
		view.set(2)!
		if _ := copy.updates() {
			assert false
		}
		if _ := route_object(second, 'release-notes') {
			assert false
		} else {
			assert err.msg() == 'worker_refused'
		}
		guest := site.client('person', 'guest')!
		if _ := route_object(guest, 'release-notes') {
			assert false
		} else {
			assert err.msg() == 'forbidden'
		}
		assert rig.starts.len == 0
		second.close()
		guest.close()
		h.close()!
		assert rig.stops.len == 2
	}
	println('Linked page followed 0 sends → 1 sends. Unnamed workers denied with zero and one registrations.')
}

fn test_named_workers_are_isolated_and_fail_closed() ! {
	h := test_server(Options{})!
	defer { h.close() or {} }
	a := RouteRig{}
	b := RouteRig{}
	state := chord.new_live_state()
	refused := chan bool{cap: 1}
	left := route_static('west', a, state.writable(10)!.signal(), refused)
	right := route_static('east', b, state.writable(20)!.signal(), refused)
	for name in ['', '..', 'a/b', '.', 'bad name', 'x'.repeat(129)] {
		if _ := h.loopback(ListenerOptions{ sessions: [SessionRoute{ ...left, session: name }] }) {
			assert false
		}
	}
	for bad in [[left, left], [SessionRoute{ ...left, objects: []SessionObject{} }],
		[SessionRoute{ ...left, objects: [left.objects[0], left.objects[0]] }], [SessionRoute{
			...left
			objects: [SessionObject{
				...left.objects[0]
				ticks: [
					'send',
					'send',
				]
			}]
		}], [SessionRoute{
			...left
			objects: [SessionObject{
				...left.objects[0]
				requires_tick: {
					1: 'unknown'
				}
			}]
		}]] {
		if _ := h.loopback(ListenerOptions{ sessions: bad }) {
			assert false
		}
	}
	for target in [
		[json2.Any('session'), json2.Any({
			'session': json2.Any('east')
			'person':  'ann'
		})],
		[json2.Any('worker'), json2.Any({
			'session': json2.Any('east')
		})],
		[json2.Any('session'), json2.Any({
			'session': json2.Any(1)
		})],
		[json2.Any('server'), json2.Any({
			'session': json2.Any('west')
		})],
	] {
		if _ := hold_target(target) {
			assert false
		}
	}
	local := TestObject{
		name:        'test.probe'
		version:     1
		fingerprint: route_hash
		admit:       fn (_ Actor, _ json2.Any) !ObjectBinding { return error('no local fallback') }
	}
	site := h.loopback(ListenerOptions{ objects: [local], sessions: [left, right] })!
	client := site.client('person', 'ann')!
	worker := site.client('worker', 'west')!
	if _ := route_object(worker, 'west') {
		assert false
	}
	for key in ['session', 'actor', 'principal', 'signIn', 'callerKey', 'caller', 'bearer', 'ticks',
		'granted'] {
		if _ := client.hold_session('west', 'test.probe', 1, route_hash, {
			key: json2.Any('east')
		}, []) {
			assert false, key
		} else {
			assert err.msg() == 'forbidden', key
		}
	}
	if _ := client.hold_session('east', 'test.probe', 1, '0000000000000000', map[string]json2.Any{}, []) {
		assert false
	}
	if _ := client.hold_session('', 'test.probe', 1, route_hash, map[string]json2.Any{}, []) {
		assert false
	}
	if _ := client.hold('test.probe', 1, route_hash, map[string]json2.Any{}) {
		assert false
	}
	assert a.starts.len == 0 && b.starts.len == 0
	first := route_object(client, 'west')!
	second := route_object(client, 'east')!
	assert first.members[0]!.int() == 10 && second.members[0]!.int() == 20
	assert a.starts.len == 1 && b.starts.len == 1
	first.release()!
	assert a.stops.len == 1 && b.stops.len == 0
	second.release()!
	assert b.stops.len == 1
}

fn route_space(t TestThings, parent string, kind string, name string) !string {
	return thing_json(t.call('makeWorkspace', encode({
		'workspace': json2.Any(parent)
		'name':      name
		'kind':      kind
		'input':     map[string]json2.Any{}
		'by':        {
			'kind':   json2.Any('plugin')
			'plugin': 'test.maker'
		}
	}), context.background())!)!.str()
}

fn route_assign(t TestThings, at string, party json2.Any, role string, agent string) ! {
	mut args := {
		'workspace': json2.Any(at)
		'party':     party
	}
	if agent != '' { args['thing'] = agent }
	if role == '' {
		t.call('unsetRole', encode(args), context.background())!
		return
	}
	args['role'] = role
	args['source'] = json2.Any({
		'kind': json2.Any('manual')
	})
	args['by'] = json2.Any({
		'kind':   json2.Any('plugin')
		'plugin': 'test.maker'
	})
	t.call('setRole', encode(args), context.background())!
}

fn route_counts(t TestThings) !(int, i64) {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	return d.readers.views.len, d.readers.lookups
}

fn test_shared_session_readers_survive_unrelated_commits_and_reject_regrant() ! {
	ctx := context.background()
	h := route_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	session := route_space(t, 'pi', 'test.session', 'Robot')!
	ann := t.person('Ann', [session], 'editor', ctx)!.person
	leo := t.person('Leo', [session], 'viewer', ctx)!.person
	agent := t.server_session_access(session, 'person:' + ann)!.agent_thing
	assert directory_id(agent)
	if _ := t.call('remove', encode({
		'workspace': json2.Any(session)
		'thing':     agent
	}), ctx) {
		assert false
	}
	if _ := t.call('move', encode({
		'workspace': json2.Any('pi')
		'from':      session
		'thing':     agent
	}), ctx) {
		assert false
	}
	state := chord.new_live_state()
	source := state.writable(0)!
	rig := RouteRig{}
	route := t.session_route(session, [rig.worker(source.signal())])!
	site := h.loopback(ListenerOptions{ sessions: [route] })!
	one := site.client('person', ann)!
	two := site.client('person', ann)!
	other := site.client('person', leo)!
	first := route_object(one, session)!
	mirror := route_object(two, session)!
	n1, reads1 := route_counts(t)!
	assert n1 == 1
	viewer := route_object(other, session)!
	n2, reads2 := route_counts(t)!
	assert n2 == 2 && reads2 == reads1
	assert viewer.permissions == [2] && first.permissions == [0, 2, 3]
	if _ := viewer.call(1, json2.null) {
		assert false
	}
	assert viewer.call(0, json2.null)!.str() == 'person:' + leo
	echo := first.call_payload(4, Payload('OK'.bytes()), PayloadSchema{true, true})!
	assert echo is []u8 && echo.bytestr() == 'OK'
	mirror.release()!
	t.person('Unrelated', [], 'viewer', ctx)!
	assert first.call(1, json2.null)!.str() == 'person:' + ann
	route_assign(t, session, directory_party(ann), 'none', agent)!
	route_assign(t, session, directory_party(ann), 'editor', agent)!
	source.set(2)!
	if _ := first.updates() {
		assert false
	}
	if _ := first.call(1, json2.null) {
		assert false
	}
	assert viewer.updates()!.values[0]!.int() == 2
	fresh := route_object(one, session)!
	assert fresh.call(2, json2.null)!.str() == 'person:' + ann
	t.bind_workspace_kind('test.session', WorkspaceKindBinding{}, ctx)!
	t.bind_workspace_kind('test.session', WorkspaceKindBinding{ installed: true }, ctx)!
	if _ := fresh.updates() {
		assert false
	}
	if _ := viewer.updates() {
		assert false
	}
	n3, _ := route_counts(t)!
	assert n3 == 0 && rig.stops.len == 4
	now := route_object(one, session)!
	now.release()!
	before := 'Bearer ' + h.token('person', ann)!
	next := h.restart()!
	defer { next.close() or {} }
	restored := next.things_store(ctx)!
	if _ := restored.session_access(before, session, 'person:' + ann) {
		assert false
	}
	resumed := restored.server_session_access(session, 'person:' + ann)!
	assert resumed.agent_thing == agent && 'configure' in resumed.ticks
	after := next.loopback(ListenerOptions{ sessions: [restored.session_route(session, [rig.worker(source.signal())])!] })!
	reopened := route_object(after.client('person', ann)!, session)!
	mut times := []i64{cap: 100}
	for _ in 0 .. 100 {
		watch := time.new_stopwatch()
		value := reopened.call(0, json2.null)!
		times << watch.elapsed().microseconds()
		assert value.str() == 'person:' + ann
	}
	times.sort()
	println('100 authorized calls after restart, microseconds p50=' + times[49].str() + ' p95=' + times[94].str() + ' max=' + times.last().str())
	reopened.release()!
	n4, _ := route_counts(restored)!
	assert n4 == 0 && rig.stops.len == 6
}

fn test_group_grant_demotion_privacy_and_admin() ! {
	ctx := context.background()
	h := route_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	project := route_space(t, 'pi', 'test.area', 'Project')!
	kim := t.person('Kim', [], 'editor', ctx)!.person
	group := thing_json(t.call('makeGroup', '{"name":"G","managedBy":{"kind":"people"}}', ctx)!)!.str()
	t.call('addToGroup', encode({
		'person': json2.Any(kim)
		'group':  group
		'source': {
			'kind': json2.Any('manual')
		}
	}), ctx)!
	party := json2.Any({
		'kind':  json2.Any('group')
		'group': group
	})
	route_assign(t, project, party, 'editor', '')!
	session := route_space(t, project, 'test.session', 'S')!
	header := 'Bearer ' + h.token('person', kim)!
	key := 'person:' + kim
	editor := t.session_access(header, session, key)!
	assert editor.ticks == ['archive', 'configure', 'read', 'send', 'stop']
	w := h.hold_workspace(header, session, ctx)!
	assert w.rights(ctx)!.rename && !w.rights(ctx)!.share
	route_assign(t, session, directory_party(kim), 'viewer', '')!
	assert t.session_access(header, session, key)!.ticks == ['read']
	assert !w.rights(ctx)!.rename
	route_assign(t, session, directory_party(kim), '', '')!
	t.call('setPrivate', encode({
		'workspace': json2.Any(session)
		'private':   true
	}), ctx)!
	assert t.session_access(header, session, key)!.agent_thing == ''
	route_assign(t, project, party, 'admin', '')!
	assert t.session_access(header, session, key)!.ticks == editor.ticks && w.rights(ctx)!.share
}
