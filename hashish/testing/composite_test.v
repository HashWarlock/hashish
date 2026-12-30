module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, sorted_keys, str_field }
import json2
import time

struct CompositeTrace {
	revision string
	cases    []CompositeCase
}

struct CompositeCase {
	file  string
	line  int
	title string
	steps []string
}

fn composite_trace() !CompositeTrace {
	return json2.decode[CompositeTrace]($embed_file('testdata/composite.json').to_string(),
		strict: true
	)!
}

struct CompositeRun {
	delivered chan PendingCall = chan PendingCall{cap: 4}
	h         Host
	t         TestThings
	line      int
	ctx       context.Context
	out       chan string = chan string{cap: 128}
	started   chan string = chan string{cap: 32}
	retired   chan string = chan string{cap: 32}
}

fn (r CompositeRun) snapshot() !chord.Snapshot {
	return chord.read(r.h.runtime.dirs.state, record_scope, directory_object)!
}

fn composite_row(state chord.Snapshot, key string) map[string]json2.Any {
	doc := state.docs[key] or { panic('missing row ' + key) }
	return doc.as_map()
}

fn (r CompositeRun) header(person string) !string {
	return 'Bearer ' + r.h.token('person', person)!
}

fn (r CompositeRun) held(person string, at string) !HeldWorkspace {
	return r.h.hold_workspace(r.header(person)!, at, r.ctx)!
}

fn (r CompositeRun) rung(at string, person string, role string) ! {
	r.t.call('setRole', encode({
		'workspace': json2.Any(at)
		'party':     directory_party(person)
		'role':      role
		'by':        {
			'kind':   json2.Any('plugin')
			'plugin': 'test.maker'
		}
		'source':    {
			'kind': json2.Any('manual')
		}
	}), r.ctx)!
}

fn (r CompositeRun) pending() PendingHook {
	return PendingHook{
		run: fn [r] (call PendingCall, _ context.Context) ! {
			// Report results to the test thread. Assertions on worker
			// threads can race V's shared test runner.
			r.delivered <- call
		}
	}
}

fn (r CompositeRun) start(p MakePreparation, cleanup bool) ! {
	s := r.snapshot()!
	assert 'thing/' + p.thing !in s.docs && 'workspace/' + p.thing !in s.docs
	assert str_field(composite_row(s, make_pending_prefix + p.thing), 'kind') == p.kind
	if r.line == 626 { r.out <- 'begin ' + p.kind }
	if cleanup {
		r.out <- 'start ' + p.kind
		r.started <- p.thing
	}
}

fn (r CompositeRun) deleted(id string, _ context.Context) ! {
	s := r.snapshot()!
	assert 'thing/' + id !in s.docs && 'workspace/' + id !in s.docs
	key := make_pending_prefix + id
	assert key in s.docs
	r.retired <- id
	r.out <- 'retire ' + str_field(composite_row(s, key), 'kind')
}

fn (r CompositeRun) bind_item(kind string) ! {
	schema := if kind in ['test.seeded', 'test.fixture'] {
		'{"type":"object","properties":{"text":{"type":"string"}},"required":[],"additionalProperties":false}'
	} else {
		request_empty_schema
	}
	mut k := MakeKind{ name: kind, input_schema: schema, people: kind == 'test.seeded' }
	if kind in ['test.seeded', 'test.fixture', 'test.later'] {
		k = MakeKind{ ...k, pending: r.pending() }
	}
	if kind !in ['test.later', 'test.badge'] {
		k = MakeKind{
			...k
			making: fn [r] (p MakePreparation, ctx context.Context) ! {
				r.start(p, p.kind != 'test.prepared')!
				match r.line {
					189 {
						assert p.person != '' && str_field(thing_args(p.input)!, 'text') == 'a'
					}
					219 {
						assert r.t.pending_stats(ctx)!.commit_offers == 0
					}
					246 { r.rung(p.workspace, p.person, 'viewer')! }
					504 { r.t.bind_make_kind(MakeKind{ name: 'test.board' }, ctx)! }
					806 {
						for key, row in r.snapshot()!.docs {
							if key.starts_with('workspace/') && str_field(row.as_map(), 'kind') == 'test.area' {
								r.t.call('removeWorkspace', json2.encode({
									'workspace': key.all_after('/')
								}), ctx)!
							}
						}
					}
					826, 850 { r.t.bind_make_kind(MakeKind{ name: 'test.seeded' }, ctx)! }
					else {}
				}
			}
		}
		if kind != 'test.prepared' {
			k = MakeKind{
				...k
				deleted: fn [r] (id string, ctx context.Context) ! {
					r.deleted(id, ctx)!
				}
			}
		}
	}
	r.t.bind_make_kind(k, r.ctx)!
}

// Synchronous callbacks force each registry or permission change at a
// deterministic boundary, with no sleep-based races.
fn (r CompositeRun) bind_space(kind string, parts []WorkspacePart, drop bool) ! {
	k := PendingWorkspace{
		name:         kind
		leaf:         kind != 'test.studio'
		agents:       kind in ['test.room', 'test.session']
		people:       r.line in [321, 877]
		input_schema: if r.line == 321 {
			'{"type":"object","properties":{"old":{"type":"string"}},"required":["old"],"additionalProperties":false}'
		} else if kind == 'test.room' {
			'{"type":"object","properties":{"shared":{"type":"boolean"}},"required":[],"additionalProperties":false}'
		} else {
			request_empty_schema
		}
		checkpoint:   fn [r, kind] (phase WorkspaceCheckpoint, ctx context.Context) {
			if r.line == 291 && phase == .commit {
				r.t.bind_pending_workspaces([], ctx) or { panic(err) }
			} else if r.line == 385 && phase == .journal {
				s := r.snapshot() or { panic(err) }
				assert s.docs.keys().filter(it.starts_with(make_pending_prefix)).len == 1
				r.out <- 'begin ' + kind
				r.t.bind_pending_workspace(PendingWorkspace{ name: kind }, ctx) or { panic(err) }
			} else if r.line in [321, 877] && phase == .offer {
				r.t.bind_pending_workspace(PendingWorkspace{
					name:         kind
					leaf:         true
					people:       true
					agents:       kind == 'test.room'
					input_schema: if r.line == 321 {
						'{"type":"object","properties":{"current":{"type":"string"}},"required":["current"],"additionalProperties":false}'
					} else {
						request_empty_schema
					}
					setup:        WorkspaceSetup{
						prepare: fn (_ MakePreparation, _ context.Context) ![]WorkspacePart {
							return error('replacement hook received stale input')
						}
					}
				}, ctx) or { panic(err) }
			}
		}
		appearance:   fn [kind] (p MakePreparation, _ context.Context) !WorkspaceAppearance {
			if kind == 'test.session' {
				return WorkspaceAppearance{ quiet: true, opens_with: '{"kind":"view","view":"test.view"}' }
			}
			return WorkspaceAppearance{ private: field(thing_args(p.input)!, 'shared') == json2.Any(false) }
		}
	}
	if r.line in [291, 321] {
		r.t.bind_pending_workspace(k, r.ctx)!
		return
	}
	mut setup := WorkspaceSetup{
		prepare: fn [r, parts, drop] (p MakePreparation, ctx context.Context) ![]WorkspacePart {
			if p.kind != 'test.studio' { r.start(p, true)! }
			match r.line {
				456 {
					if drop {
						r.t.bind_pending_workspaces([], ctx)!
					} else {
						r.t.bind_pending_workspace(PendingWorkspace{ name: p.kind, leaf: true, agents: true }, ctx)!
					}
				}
				504 { r.t.bind_pending_workspace(PendingWorkspace{ name: 'test.other' }, ctx)! }
				694 {
					r.t.call('removeWorkspace', json2.encode({
						'workspace': p.workspace
					}), ctx)!
				}
				else {}
			}
			return parts.clone()
		}
	}
	if kind == 'test.studio' {
		r.t.bind_pending_workspace(PendingWorkspace{ ...k, setup: setup, hook: r.pending() }, r.ctx)!
	} else {
		setup = WorkspaceSetup{
			...setup
			deleted: fn [r] (id string, ctx context.Context) ! {
				r.deleted(id, ctx)!
			}
		}
		r.t.bind_pending_workspace(PendingWorkspace{ ...k, setup: setup }, r.ctx)!
	}
}

// Read committed rows independently of the hook return values. A link
// in V is the item's unique workspace field, not a second write.
fn (r CompositeRun) inspect(before chord.Snapshot, id string, at string, by json2.Any) ! {
	s := r.snapshot()!
	assert s.revision > before.revision
	if r.line in [681, 741, 923, 968, 626, 597] {
		keys := s.docs.keys().filter(it.starts_with('workspace/') || it.starts_with('thing/'))
		journals := keys.filter(it !in before.docs && str_field(composite_row(s, it), 'kind') in [
			'test.room',
			'test.session',
			'test.fixture',
			'test.seeded',
			'test.board',
			'test.prepared',
		])
		assert s.revision == before.revision + journals.len + 1
	}
	if r.line == 219 && 'thing/' + id in s.docs {
		assert r.t.pending_stats(r.ctx)!.commit_offers == 1
		r.out <- 'offer ' + str_field(composite_row(s, 'workspace/' + at), 'kind')
	}
	mut names := map[string]string{}
	for prefix in ['workspace/', 'thing/'] {
		for key in sorted_keys(s.docs.keys()) {
			if !key.starts_with(prefix) || key in before.docs { continue }
			row := composite_row(s, key)
			x := key.all_after('/')
			kind := str_field(row, 'kind')
			names[x] = kind
			if prefix == 'workspace/' {
				assert x == id && str_field(row, 'parent') == at && field(row, 'madeBy') == by
				closed := 'private/' + x in s.docs
				shown := 'hidden/' + x !in s.docs
				view := if opening := s.docs['opening/' + x] {
					str_field(field(opening.as_map(), 'opensWith').as_map(), 'view')
				} else {
					'-'
				}
				r.out <- 'workspace ${kind} ${closed} ${shown} ${view}'
			} else {
				home := str_field(row, 'workspace')
				assert home == if id == x { at } else { id }
				assert field(row, 'by') == by
				r.out <- 'item ' + kind + ' ' + str_field(row, 'name') + ' ' + ('fixed' in row).str() + ' ' + str_field(by.as_map(), 'kind')
			}
		}
	}
	assert id in names
	for key in sorted_keys(s.docs.keys()) {
		if !key.starts_with('role/') || key in before.docs { continue }
		row := composite_row(s, key)
		target := str_field(row, 'at')
		assert target in names
		party := field(row, 'party')
		if str_field(party.as_map(), 'kind') == 'agent' {
			assert str_field(party.as_map(), 'session') == target
		} else {
			assert party == by
		}
		r.out <- 'grant ' + names[target] + ' ' + str_field(party.as_map(), 'kind') + ' ' + str_field(row, 'role') + ' ' + str_field(field(row, 'source').as_map(), 'as')
	}
	for key in sorted_keys(s.docs.keys()) {
		if key.starts_with('made/') {
			r.out <- 'job ' + str_field(composite_row(s, key), 'kind')
			d := r.t.service.directory or { return error(unavailable) }
			assert d.pending_turn(r.ctx)! == 0
			timer := time.new_stopwatch()
			for r.t.pending_stats(r.ctx)!.running != 0 {
				if timer.elapsed() > 10 * time.second { return error('delivery timeout') }
				time.sleep(time.millisecond)
			}
			assert key !in r.snapshot()!.docs
			assert r.delivered.len == 1
			call := <-r.delivered
			assert 'made/' + call.thing == key
			assert call.workspace == r.t.pi || 'workspace/' + call.workspace in s.docs
			if call.parent != '' {
				assert call.workspace == call.thing && call.input == ''
				assert call.parent == at
			} else {
				item := composite_row(s, 'thing/' + call.thing)
				assert str_field(item, 'workspace') == call.workspace
				assert field(item, 'by') == thing_json(call.by)!
			}
			r.out <- 'deliver ' + call.kind
		}
	}
}

fn (r CompositeRun) attempt(space bool, at string, kind string, name string, raw string, person string, signed bool, extra string) !string {
	input := thing_json(raw)!
	mut args := {
		'kind':  json2.Any(kind)
		'name':  name
		'input': input
	}
	by := if person != '' {
		directory_party(person)
	} else {
		json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'test.maker'
		})
	}
	for key, val in thing_args(extra)! { args[key] = val }
	if signed {
		w := r.held(person, at)!
		return w.edit(if space { 'makeWorkspace' } else { 'makeThing' }, encode(args), r.ctx)!
	}
	args['workspace'] = at
	args['by'] = by
	return r.t.call(if space { 'makeWorkspace' } else { 'make' }, encode(args), r.ctx)!
}

fn (r CompositeRun) make(space bool, at string, kind string, name string, raw string, person string, signed bool, extra string) !string {
	before := r.snapshot()!
	value := r.attempt(space, at, kind, name, raw, person, signed, extra) or {
		msg := err.msg()
		if !msg.starts_with('forbidden/') && !msg.starts_with('invalid/') {
			return error(kind + ' failed: ' + msg)
		}
		r.out <- 'refused ' + if msg.starts_with('invalid/') && msg != 'invalid/makeRefused' {
			'invalid'
		} else {
			msg
		}
		after := r.snapshot()!
		for k, _ in after.docs {
			if k.starts_with('thing/') || k.starts_with('workspace/') || k.starts_with('made/') {
				assert k in before.docs
			}
		}
		assert r.t.pending_make_cleanup(r.ctx)!.len == 0
		return ''
	}
	id := thing_json(value)!.str()
	by := if person != '' {
		directory_party(person)
	} else {
		json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'test.maker'
		})
	}
	r.inspect(before, id, at, by)!
	return id
}

fn (r CompositeRun) area(parent string, name string) !string {
	return r.make(true, parent, 'test.area', name, '{}', '', false, '{}')!
}

fn (r CompositeRun) room(parent string, person string, common bool) !string {
	return r.make(true, parent, 'test.room', if common { 'Room' } else { 'Secret' }, if common {
		'{}'
	} else {
		'{"shared":false}'
	}, person, false, '{}')!
}

fn (r CompositeRun) privacy(team string, person string) ! {
	leo := r.t.person('Leo', [team], 'editor', r.ctx)!
	token := r.header(leo.person)!
	r.t.with_children(token, team, r.ctx, fn [r, team, person, token] (s &WorkspaceSubscription) ! {
		assert s.children(r.ctx)!.len == 0
		secret := r.room(team, person, false)!
		assert secret != '' && s.children(r.ctx)!.len == 0
		state := r.snapshot()!
		parts := state.docs.keys().filter(it.starts_with('thing/'))
		assert parts.len == 1
		assert r.t.role_on(token, secret, parts[0].all_after('/'), r.ctx)!.role == 'none'
		if _ := r.h.hold_workspace(token, secret, r.ctx) {
			assert false
		}
		common := r.room(team, person, true)!
		visible := s.children(r.ctx)!
		assert visible.len == 1 && visible[0].workspace == common
		assert r.t.workspace_children(token, team, r.ctx)!.map(it.workspace) == [common]
	})!
}

fn (r CompositeRun) signed_items() ! {
	team := r.area(r.t.pi, 'Team')!
	person := r.t.person('Ada', [team], 'editor', r.ctx)!.person
	w := r.held(person, team)!
	if r.line == 950 {
		for extra in ['{"fixed":[{"kind":"test.seeded","name":"s","input":{}}]}', '{}'] {
			r.make(true, team, 'test.area', 'p', '{}', person, true, extra)!
			r.make(false, team, 'test.seeded', 'p', '{}', person, true, extra)!
		}
		return
	}
	if r.line == 246 {
		r.make(false, team, 'test.seeded', 'Seed', '{}', person, true, '{}')!
		return
	}
	r.rung(team, person, 'viewer')!
	menu := w.creation_menu(r.ctx)!
	assert menu.read(r.ctx)!.kinds.len == 0
	if r.line == 219 {
		before := r.snapshot()!
		assert r.make(false, team, 'test.seeded', 's', '{}', person, true, '{}')! == ''
		assert r.snapshot()!.revision == before.revision
	}
	r.rung(team, person, 'editor')!
	assert 'test.seeded' in menu.read(r.ctx)!.kinds
	if r.line == 219 {
		r.make(false, team, 'test.seeded', 's', '{}', person, true, '{}')!
		return
	}
	r.make(false, team, 'test.seeded', 'Seed', '{"text":"a"}', person, true, '{}')!
	r.make(false, team, 'test.tools', 'b', '{}', person, true, '{}')!
	r.make(false, team, 'test.seeded', 's', '{"text":1}', person, true, '{}')!
	r.make(false, team, 'test.seeded', 's', '{}', person, true, '{"by":{"kind":"plugin","plugin":"test.maker"}}')!
}

fn (r CompositeRun) parts() ! {
	ctx := r.ctx
	root := r.t.pi
	ada := r.t.person('Ada', if r.line == 877 { [root] } else { []string{} }, 'editor', ctx)!.person
	r.bind_item('test.fixture')!
	fixture := WorkspacePart{ kind: 'test.fixture', name: 'Agent', fixed: true, input: '{"text":"a"}' }
	seed := WorkspacePart{ kind: 'test.seeded', name: 'Seed', fixed: true }
	mut parts := [fixture]
	match r.line {
		780 {
			for bad in [
				[WorkspacePart{ kind: 'test.nowhere', name: 'x', fixed: true }],
				[WorkspacePart{ ...fixture, name: 'a' },
					WorkspacePart{ ...fixture, name: 'b', fixed: false }],
				[WorkspacePart{ ...fixture, name: 'a', input: '{"text":1}' }],
			] {
				r.bind_space('test.room', bad, false)!
				assert r.room(root, ada, true)! == ''
			}
			return
		}
		826 { parts = [seed] }
		850 {
			parts = [WorkspacePart{ ...fixture, name: 'First' },
				WorkspacePart{ ...seed, name: 'Second' }]
		}
		923 {
			r.bind_item('test.badge')!
			r.bind_space('test.studio', [WorkspacePart{ kind: 'test.badge', name: 'Starter' }], false)!
			team := r.area(root, 'Team')!
			studio := r.make(true, team, 'test.studio', 'Studio', '{}', ada, false, '{}')!
			id := r.snapshot()!.docs.keys().filter(it.starts_with('thing/'))[0].all_after('/')
			mut from := studio
			for to in [team, studio] {
				r.t.call('move', json2.encode({
					'workspace': to
					'from':      from
					'thing':     id
				}), ctx)!
				state := r.snapshot()!
				home := str_field(composite_row(state, 'thing/' + id), 'workspace')
				assert home == to
				r.out <- 'move ' + str_field(composite_row(state, 'workspace/' + home), 'kind')
				from = to
			}
			r.t.call('remove', json2.encode({
				'workspace': studio
				'thing':     id
			}), ctx)!
			r.out <- 'remove ' + r.snapshot()!.docs.keys().filter(it.starts_with('thing/')).len.str()
			return
		}
		else {}
	}
	r.bind_space('test.room', parts, false)!
	match r.line {
		877 { r.make(true, root, 'test.room', 'r', '{}', ada, true, '{}')! }
		968 { r.privacy(r.area(root, 'Team')!, ada)! }
		806 { r.room(r.area(root, 'Team')!, ada, true)! }
		else { r.room(root, ada, true)! }
	}
}

fn (r CompositeRun) run() ! {
	ctx := r.ctx
	root := r.t.pi
	r.bind_item('test.seeded')!
	match r.line {
		189, 219, 246, 950 { r.signed_items()! }
		291, 321, 385 {
			r.bind_space('test.changing', [], false)!
			if r.line == 321 {
				person := r.t.person('Ada', [root], 'editor', ctx)!.person
				r.make(true, root, 'test.changing', 'Child', '{"old":"yes"}', person, true, '{}')!
			} else {
				r.make(true, root, 'test.changing', if r.line == 291 { 'x' } else { 'Child' }, '{}', '', false, '{}')!
			}
		}
		456, 504 {
			for drop in [false, true] {
				r.bind_space('test.session', [], drop)!
				r.make(true, root, 'test.session', 's', '{}', '', false, '{}')!
				if r.line == 504 {
					r.make(false, root, 'test.seeded', 's', '{}', '', false, '{}')!
					break
				}
			}
		}
		533 {
			team := r.area(root, 'Team')!
			inner := r.area(team, 'Inner')!
			r.t.cut_workspace(team, ctx)!
			s := r.snapshot()!
			assert 'workspace/' + inner in s.docs && 'removed/' + inner in s.docs
			assert r.make(false, inner, 'test.seeded', 's', '{}', '', false, '{}')! == ''
			assert s.revision == r.snapshot()!.revision
		}
		597, 694 {
			r.bind_space('test.session', [], false)!
			team := r.area(root, 'Team')!
			ada := if r.line == 597 { r.t.person('Ada', [], 'editor', ctx)!.person } else { '' }
			r.make(true, team, 'test.session', 'S', '{}', ada, false, '{}')!
		}
		626 {
			r.bind_space('test.session', [], false)!
			for name in ['test.area', 'test.leaf', 'test.session'] {
				r.make(true, root, name, 'x', '{}', '', false, '{}')!
			}
			for name in ['test.seeded', 'test.board', 'test.later', 'test.prepared'] {
				r.bind_item(name)!
				r.make(false, root, name, 'x', '{}', '', false, '{}')!
			}
		}
		681 { r.make(true, root, 'test.area', 'Private', '{"private":true}', '', false, '{}')! }
		741, 780, 806, 826, 850, 877, 923, 968 { r.parts()! }
		else { return error('missing creation replay') }
	}
}

fn composite_drain(q chan string) []string {
	mut result := []string{}
	for q.len > 0 { result << <-q }
	return result
}

fn replay_composite(c CompositeCase) ! {
	println('Running composite case ' + c.line.str())
	mut h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann' })!] })!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	r := CompositeRun{ h: h, t: t, line: c.line, ctx: ctx }
	r.run()!
	state := r.snapshot()!
	keys := state.docs.keys()
	assert keys.filter(it.starts_with('made/') || it.starts_with(make_pending_prefix)).len == 0
	workspaces := keys.filter(it.starts_with('workspace/')).len + 1
	items := keys.filter(it.starts_with('thing/')).len
	mut links := 0
	for k in keys {
		if k.starts_with('thing/') {
			id := str_field(composite_row(state, k), 'workspace')
			assert id == t.pi || 'workspace/' + id in state.docs
			assert 'removed/' + id !in state.docs
			links++
		}
	}
	r.out <- 'rows ${workspaces} ${items} ${links}'
	observed := composite_drain(r.out)
	assert observed == c.steps
	started := composite_drain(r.started)
	retired := composite_drain(r.retired)
	assert started.filter('workspace/' + it !in state.docs && 'thing/' + it !in state.docs) == retired
	if c.line == 533 {
		assert t.sweep_workspace_cuts(ctx)! == 1
	}
	println('PASS composite ${c.line} in ${observed.len} observations')
}

fn test_composite_source() ! {
	trace := composite_trace()!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.len == 22
	for c in trace.cases {
		assert c.file == 'test/things/make.test.ts' && c.title != '' && c.steps.len > 0
	}
}

fn test_composite_callback_189() ! {
	c := composite_trace()!.cases[0]
	assert c.line == 189
	replay_composite(c)!
}

fn test_composite_callback_219() ! {
	c := composite_trace()!.cases[1]
	assert c.line == 219
	replay_composite(c)!
}

fn test_composite_callback_246() ! {
	c := composite_trace()!.cases[2]
	assert c.line == 246
	replay_composite(c)!
}

fn test_composite_callback_291() ! {
	c := composite_trace()!.cases[3]
	assert c.line == 291
	replay_composite(c)!
}

fn test_composite_callback_321() ! {
	c := composite_trace()!.cases[4]
	assert c.line == 321
	replay_composite(c)!
}

fn test_composite_callback_385() ! {
	c := composite_trace()!.cases[5]
	assert c.line == 385
	replay_composite(c)!
}

fn test_composite_callback_456() ! {
	c := composite_trace()!.cases[6]
	assert c.line == 456
	replay_composite(c)!
}

fn test_composite_callback_504() ! {
	c := composite_trace()!.cases[7]
	assert c.line == 504
	replay_composite(c)!
}

fn test_composite_callback_533() ! {
	c := composite_trace()!.cases[8]
	assert c.line == 533
	replay_composite(c)!
}

fn test_composite_callback_597() ! {
	c := composite_trace()!.cases[9]
	assert c.line == 597
	replay_composite(c)!
}

fn test_composite_callback_626() ! {
	c := composite_trace()!.cases[10]
	assert c.line == 626
	replay_composite(c)!
}

fn test_composite_callback_681() ! {
	c := composite_trace()!.cases[11]
	assert c.line == 681
	replay_composite(c)!
}

fn test_composite_callback_694() ! {
	c := composite_trace()!.cases[12]
	assert c.line == 694
	replay_composite(c)!
}

fn test_composite_callback_741() ! {
	c := composite_trace()!.cases[13]
	assert c.line == 741
	replay_composite(c)!
}

fn test_composite_callback_780() ! {
	c := composite_trace()!.cases[14]
	assert c.line == 780
	replay_composite(c)!
}

fn test_composite_callback_806() ! {
	c := composite_trace()!.cases[15]
	assert c.line == 806
	replay_composite(c)!
}

fn test_composite_callback_826() ! {
	c := composite_trace()!.cases[16]
	assert c.line == 826
	replay_composite(c)!
}

fn test_composite_callback_850() ! {
	c := composite_trace()!.cases[17]
	assert c.line == 850
	replay_composite(c)!
}

fn test_composite_callback_877() ! {
	c := composite_trace()!.cases[18]
	assert c.line == 877
	replay_composite(c)!
}

fn test_composite_callback_923() ! {
	c := composite_trace()!.cases[19]
	assert c.line == 923
	replay_composite(c)!
}

fn test_composite_callback_950() ! {
	c := composite_trace()!.cases[20]
	assert c.line == 950
	replay_composite(c)!
}

fn test_composite_callback_968() ! {
	c := composite_trace()!.cases[21]
	assert c.line == 968
	replay_composite(c)!
}

// Time the actual commit and the first durable acknowledgement separately.
// Host creation, registry setup, snapshots and warm-up are outside samples.
fn test_composite_timings() ! {
	mut h := test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'Ann' })!] })!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	d := t.service.directory or { return error(unavailable) }
	t.bind_make_kind(MakeKind{
		name:    'test.fixture'
		making:  fn (_ MakePreparation, _ context.Context) ! {}
		deleted: fn (_ string, _ context.Context) ! {}
		pending: PendingHook{ run: fn (_ PendingCall, _ context.Context) ! {} }
	}, ctx)!
	t.bind_pending_workspace(PendingWorkspace{
		name:   'test.room'
		leaf:   true
		agents: true
		people: true
		setup:  WorkspaceSetup{
			prepare: fn (_ MakePreparation, _ context.Context) ![]WorkspacePart {
				return [WorkspacePart{ kind: 'test.fixture', name: 'Agent', fixed: true }]
			}
			deleted: fn (_ string, _ context.Context) ! {}
		}
	}, ctx)!
	person := t.person('Ada', [t.pi], 'editor', ctx)!.person
	w := h.hold_workspace('Bearer ' + h.token('person', person)!, t.pi, ctx)!
	assert 'test.room' in w.creation_menu(ctx)!.read(ctx)!.kinds
	mut commits := []i64{}
	mut deliveries := []i64{}
	for i in 0 .. 35 {
		raw := '{"kind":"test.room","name":"Room ' + i.str() + '","input":{}}'
		timer := time.new_stopwatch()
		w.edit('makeWorkspace', raw, ctx)!
		elapsed := timer.elapsed().microseconds()
		if d.pending_turn(ctx)! != 0 { return error('job unavailable') }
		for t.pending_stats(ctx)!.running != 0 {
			if timer.elapsed() > 15 * time.second { return error('delivery timed out') }
			time.sleep(time.millisecond)
		}
		if i >= 5 {
			commits << elapsed
			deliveries << timer.elapsed().microseconds() - elapsed
		}
	}
	state := chord.read(h.runtime.dirs.state, record_scope, directory_object)!
	assert state.docs.keys().filter(it.starts_with('workspace/')).len == 35
	assert state.docs.keys().filter(it.starts_with('thing/')).len == 35
	assert state.docs.keys().filter(it.starts_with('made/') || it.starts_with(make_pending_prefix)).len == 0
	assert t.pending_stats(ctx)!.commit_offers == 35
	println('Composite creation (microseconds) ' + json2.encode({
		'commit':   commits
		'delivery': deliveries
	}))
}
