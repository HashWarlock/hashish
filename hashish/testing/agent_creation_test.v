module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, sorted_keys, str_field }
import json2

struct AgentCreationTrace {
	revision string
	note     string
	cases    []AgentCreationCase
}

struct AgentCreationCase {
	file   string
	line   int
	title  string
	minted []string
	steps  []AgentCreationStep
}

struct AgentCreationStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn maker_host() !Host {
	return test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'ann', places: true })!] })
}

fn maker_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn signed_maker(h Host, session string, ctx context.Context) !HeldWorkspace {
	return h.hold_workspace('Bearer ' + h.token('worker', session)!, session, ctx)!
}

fn maker_step(h Host, t TestThings, method string, raw string, ctx context.Context) !string {
	mut args := thing_args(raw)!
	at := str_field(args, 'workspace')
	session := str_field(args, 'session')
	kind := str_field(args, 'kind')
	name := str_field(args, 'name')
	match method {
		'makeThrough' {
			header := 'Bearer ' + h.token('person', str_field(args, 'person'))!
			ref := h.hold_workspace(header, at, ctx)!
			return json2.encode(ref.make_through(kind, name, encode(field(args, 'input')), ctx)!)
		}
		'makeAsAgents', 'makeWorkspaceAsAgents' {
			assert (method == 'makeWorkspaceAsAgents') == workspace_maker(kind)
			held := signed_maker(h, session, ctx)!
			return json2.encode(held.make_as_agents(at, kind, name, encode(field(args, 'input')), ctx)!)
		}
		'place' {
			args.delete('session')
			held := signed_maker(h, session, ctx)!
			return held.make_place(encode(json2.Any(args)), ctx)!
		}
		'inEffectAt' {
			held := signed_maker(h, session, ctx)!
			found := held.in_effect_at(at, kind, ctx)!
			if found.thing == '' { return 'null' }
			assert directory_id(found.thing)
			return json2.encode(found.name)
		}
		'reload' {
			t.bind_workspace_kind('test.session', WorkspaceKindBinding{}, ctx)!
			return 'null'
		}
		'canOpen' {
			header := 'Bearer ' + h.token('worker', session)!
			w := h.hold_workspace(header, at, ctx) or { return 'false' }
			visible := w.managed_items('test.board', ctx)!
			return visible.any(it.thing == str_field(args, 'thing') && !it.hidden && it.let_in).str()
		}
		'workspace' {
			s := maker_snapshot(h)!
			row := field(s.docs, 'workspace/' + at).as_map()
			return encode(json2.Any([field(row, 'parent'), field(row, 'name'),
				json2.Any('private/' + at in s.docs)]))
		}
		'agentRows' {
			s := maker_snapshot(h)!
			prefix := 'role/' + str_field(args, 'at') + '/agent/'
			mut rows := [][]string{}
			for key in sorted_keys(s.docs.keys()) {
				if key.starts_with(prefix) {
					rows << [key.all_after_last('/'), str_field(field(s.docs, key).as_map(), 'role')]
				}
			}
			return json2.encode(rows)
		}
		'makeWorkspace' {
			// Pi's harness uses an area named S1 as a stand-in for an
			// agent session. Issue a real signed session in the V host.
			if kind == 'test.area' && name == 'S1' {
				args['kind'] = 'test.session'
				return t.call(method, encode(json2.Any(args)), ctx)!
			}
			return t.call(method, raw, ctx)!
		}
		else { return t.call(method, raw, ctx)! }
	}
}

fn maker_fix(ids map[string]string, raw string) string {
	mut s := raw
	for key, id in ids { s = s.replace(key, id) }
	return s
}

fn replay_agent_creation(c AgentCreationCase) !int {
	ctx := context.background()
	h := maker_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	mut ids := {
		c.minted[0]: t.owner(ctx)!.person
	}
	mut refused := 0
	for i, s in c.steps {
		where := c.file + '#' + c.line.str() + ' / ' + i.str() + ' ' + s.method
		input := maker_fix(ids, s.args)
		before := maker_snapshot(h)!
		mut failed := false
		result := maker_step(h, t, s.method, input, ctx) or {
			failed = true
			if !s.refused { return error(where + ' ' + err.msg()) }
			json2.encode(if s.method == 'makeThrough' {
				err.msg().all_before('/')
			} else {
				err.msg()
			})
		}
		assert failed == s.refused, where
		if failed { refused++ }
		if s.minted > ids.len {
			id := if s.method == 'place' {
				str_field(thing_args(result)!, 'workspace')
			} else {
				thing_json(result)!.str()
			}
			assert s.minted == ids.len + 1 && directory_id(id) && id !in ids.values(), where
			ids[c.minted[ids.len]] = id
		}
		assert s.minted == ids.len, where
		expected := maker_fix(ids, s.answer)
		assert render(thing_json(result)!, .canonical) == render(thing_json(expected)!, .canonical), where + ' ' + result + ' expected ' + expected
		after := maker_snapshot(h)!
		if failed || s.method in ['agentRows', 'workspace', 'canOpen', 'reload', 'inEffectAt'] {
			assert before.revision == after.revision, where
		}
		if !failed && s.method in ['makeThrough', 'makeAsAgents', 'makeWorkspaceAsAgents', 'place'] {
			assert after.revision == before.revision + 1, where
			id := ids[c.minted[ids.len - 1]]
			who := thing_args(input)!
			if s.method == 'makeThrough' {
				key := role_key(id, 'person/' + str_field(who, 'person'))
				assert str_field(field(after.docs, key).as_map(), 'role') == 'admin', where
			} else {
				assert role_key(id, 'agent/' + str_field(who, 'session')) !in after.docs, where
			}
		}
	}
	assert ids.len == c.minted.len
	return refused
}

fn test_pinned_agent_creation() ! {
	trace := json2.decode[AgentCreationTrace]($embed_file('testdata/agent_creation.json').to_string(),
		strict: true
	)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708' && trace.note == maker_note
	assert trace.cases.map(it.line) == [62, 91, 105, 124, 145, 170, 182, 201, 223, 68, 108]
	mut steps := 0
	mut errors := 0
	for i, c in trace.cases {
		errs := replay_agent_creation(c)!
		errors += errs
		steps += c.steps.len
		println('PASS creation callback ' + (i + 1).str() + ' in ' + c.steps.len.str() + ' steps with ' + errs.str() + ' refusals')
	}
	assert steps == 92 && errors == 13
}

fn maker_session(t TestThings, ctx context.Context) !(string, string) {
	parent := thing_json(t.call('makeWorkspace', '{"workspace":"pi","name":"Team","kind":"test.area","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	session := thing_json(t.call('makeWorkspace', '{"workspace":"pi","name":"Room","kind":"test.session","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	maker_grant(t, parent, session, 'admin', ctx)!
	return parent, session
}

fn maker_grant(t TestThings, parent string, session string, role string, ctx context.Context) ! {
	t.call('setRole', '{"workspace":"' + parent + '","party":{"kind":"agent","session":"' + session + '"},"role":"' + role + '","source":{"kind":"manual"},"by":{"kind":"manual"}}', ctx)!
}

fn test_durable_agent_place_tool() ! {
	ctx := context.background()
	h := maker_host()!
	t := h.things_store(ctx)!
	parent, session := maker_session(t, ctx)!
	here := signed_maker(h, session, ctx)!
	plug := here.places_plugin(ctx)!
	assert plug.tools[0].replay_safe
	raw := '{"workspace":"' + parent + '","name":"Forecast","private":true}'
	args := thing_json(raw)!
	before := maker_snapshot(h)!.revision
	first := plug.tools[0].execute('proof-1', args)!
	id := str_field(thing_args(str_field(first.as_map(), 'text'))!, 'workspace')
	assert directory_id(id)
	after := maker_snapshot(h)!
	assert after.revision == before + 1 && 'private/' + id in after.docs
	assert after.docs.keys().filter(it.starts_with(place_receipt_prefix)).len == 1
	assert plug.tools[0].execute('proof-1', args)! == first
	assert maker_snapshot(h)!.revision == after.revision
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	w := signed_maker(next, session, ctx)!
	plugin := w.places_plugin(ctx)!
	run := plugin.tools[0].execute
	assert run('proof-1', args)! == first
	for other in [raw.replace('Forecast', 'Other'), raw.replace('true', 'false'),
		raw.replace('true', '"yes"'), raw.replace('true', 'true,"by":"owner"')] {
		if _ := run('proof-1', thing_json(other)!) {
			assert false, other
		}
	}
	assert maker_snapshot(next)!.revision == after.revision
	service := next.things_store(ctx)!
	maker_grant(service, parent, session, 'editor', ctx)!
	reduced := maker_snapshot(next)!.revision
	for receipt in ['proof-1', 'proof-2'] {
		if _ := run(receipt, args) {
			assert false, receipt
		} else {
			assert err.msg().contains('Private needs Admin')
		}
	}
	assert maker_snapshot(next)!.revision == reduced
	server := test_server(Options{ plugins: [test_model_provider(), plugin] })!
	defer { server.close() or {} }
	worker := test_harness(server, HarnessOptions{ plugins: ['pi.test-places'] })!
	defer { worker.close() or {} }
	shared := thing_json(raw.replace('true', 'false'))!
	worker.respond([call_answer('make', shared)!, 'Created'])!
	assert worker.ask('Create a test workspace')! == 'Created'
	last := worker.results()!.last()
	assert !last.is_error && last.tool == 'make'
	child := str_field(thing_args(last.text)!, 'workspace')
	assert directory_id(child) && child != id
	worker.restart()!
	final := maker_snapshot(next)!
	assert final.revision == reduced + 1 && 'private/' + child !in final.docs
	assert final.docs.keys().filter(it.starts_with(place_receipt_prefix)).len == 2
	println('PASS Place tool through Durable, atomic Chord receipts, crash replay, changed arguments and private grant revocation')
}

fn test_persisted_creation_policy_and_catalog_refresh() ! {
	ctx := context.background()
	h := maker_host()!
	t := h.things_store(ctx)!
	parent, session := maker_session(t, ctx)!
	here := signed_maker(h, session, ctx)!
	owner := h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, parent, ctx)!
	menu := owner.creation_menu(ctx)!
	initial := menu.read(ctx)!
	assert 'test.board' in initial.kinds
	active := MakeRestriction{ kind: 'test.board', gate: 'organization', locked: 'admin' }
	assert t.bind_make_policy([active], ctx)! == ['test.board']
	after := menu.read(ctx)!
	assert 'test.board' !in after.kinds && after.catalog_updates == initial.catalog_updates + 1
	rev := maker_snapshot(h)!.revision
	assert t.bind_make_policy([MakeRestriction{ ...active, locked: 'pi' }], ctx)!.len == 0
	for rules in [[active, active], [MakeRestriction{ ...active, blocked: 'bogus' }],
		[MakeRestriction{ kind: 'test.area', locked: 'pi' }]] {
		if _ := t.bind_make_policy(rules, ctx) {
			assert false
		}
	}
	assert menu.read(ctx)! == after
	if _ := owner.make_through('test.board', 'Board', '{}', ctx) {
		assert false
	}
	refusal := here.make_as_agents(parent, 'test.board', 'Board', '{}', ctx) or { err.msg() }
	assert refusal == "you may not make test__board: the policy sets it: change it in the policy, not here (the organization's policy)"
	assert maker_snapshot(h)!.revision == rev
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	fresh := signed_maker(next, session, ctx)!
	again := fresh.make_as_agents(parent, 'test.board', 'Board', '{}', ctx) or { err.msg() }
	assert again == refusal
	service := next.things_store(ctx)!
	assert service.bind_make_policy([], ctx)! == ['test.board']
	assert directory_id(fresh.make_as_agents(parent, 'test.board', 'Board', '{}', ctx)!)
	println('PASS policy refresh, precedence, rejected updates, owner and agent enforcement, restart and reinstatement')
}

struct PrivateMakerClock {
mut:
	now i64 = 100
}

fn test_private_agent_write_checks_temporary_admin_again() ! {
	mut clock := &PrivateMakerClock{}
	ctx := context.background()
	h := test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:   'ann'
			places: true
			now:    fn [mut clock] () i64 { return clock.now }
		})!]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	parent, session := maker_session(t, ctx)!
	maker_grant(t, parent, session, 'editor', ctx)!
	party := '{"kind":"agent","session":"' + session + '"}'
	t.call('elevate', '{"workspace":"' + parent + '","party":' + party + ',"until":200,"by":{"kind":"manual"}}', ctx)!
	args := thing_args('{"workspace":"' + parent + '","name":"Private","kind":"test.session","input":{"shared":false},"by":' + party + '}')!
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut v := d.load(false)!
	before := maker_snapshot(h)!.revision
	v.make_workspace(args)!
	v.validate()!
	clock.now = 200
	if _ := d.publish(v, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/makePrivateNeedsAdmin'
	}
	assert maker_snapshot(h)!.revision == before
	println('PASS private session creation checks expiration at the Chord write')
}
