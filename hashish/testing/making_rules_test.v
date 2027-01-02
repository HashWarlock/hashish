module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct MakingCorpus {
	revision string
	cases    []MakingCase
}

struct MakingCase {
	file   string
	line   int
	title  string
	minted []string
	steps  []MakingStep
}

struct MakingStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn making_corpus() !MakingCorpus {
	return json2.decode[MakingCorpus]($embed_file('testdata/making_rules.json').to_string(),
		strict: true
	)!
}

fn making_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user:         'ann'
			making_rules: true
			now:          fn () i64 { return 1700000000000 }
		})!]
	})!
}

fn making_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn making_header(h Host, principal json2.Any) !string {
	key := thing_key(principal, true)!
	kind := if key.starts_with('person/') { 'person' } else { 'worker' }
	return 'Bearer ' + h.token(kind, key.all_after('/'))!
}

fn making_bind_parts(t TestThings, space string, part WorkspacePart, ctx context.Context) ! {
	t.bind_make_kinds([MakeKind{
		name:               part.kind
		single:             part.kind == 'test.preset'
		applies_only_below: part.kind == 'test.preset'
		making:             fn (_ MakePreparation, _ context.Context) ! {}
		deleted:            fn (_ string, _ context.Context) ! {}
	}], [], ctx)!
	t.bind_pending_workspaces([PendingWorkspace{
		name:  space
		leaf:  space == 'test.room'
		hook:  PendingHook{ run: fn (_ PendingCall, _ context.Context) ! {} }
		setup: WorkspaceSetup{
			prepare: fn [part] (_ MakePreparation, _ context.Context) ![]WorkspacePart {
				return [part]
			}
			deleted: fn (_ string, _ context.Context) ! {}
		}
	}], ctx)!
}

fn making_rows(t TestThings, method string, raw string, ctx context.Context) !string {
	args := thing_args(raw)!
	if method == 'children' && str_field(args, 'parent') == '' {
		return encode(json2.Any([json2.Any({
			'workspace': json2.Any(t.pi)
		})]))
	}
	name := match method {
		'grants' { 'rolesAt' }
		'places' { 'placesIn' }
		'home' { 'placeOf' }
		'private' { 'workspace' }
		else { 'children' }
	}
	mut result := []json2.Any{}
	for text in t.read(name, raw, ctx)! {
		row := thing_args(text)!
		keys := match method {
			'grants' { ['party', 'role', 'source'] }
			'places' { ['thing'] }
			'private' { ['private'] }
			else { ['workspace'] }
		}
		mut out := map[string]json2.Any{}
		for key in keys { out[key] = field(row, key) }
		result << json2.Any(out)
	}
	return encode(json2.Any(result))
}

fn making_action(h Host, t TestThings, method string, raw string, ctx context.Context) !string {
	mut args := thing_args(raw)!
	at := str_field(args, 'workspace')
	kind := str_field(args, 'kind')
	match method {
		'seed' {
			owner := t.owner(ctx)!
			w := h.hold_workspace('Bearer ' + h.token('person', owner.person)!, t.pi, ctx)!
			seed := w.listed_items('test.switches', ctx)!
			assert seed.len == 1 && !seed[0].hidden
			return json2.encode(seed[0].thing)
		}
		'machineOwner' { return json2.encode(t.owner(ctx)!) }
		'children', 'places', 'home', 'grants', 'private' {
			return making_rows(t, method, raw, ctx)!
		}
		'offered', 'signedThing', 'signedWorkspace' {
			w := h.hold_workspace(making_header(h, field(args, 'by'))!, at, ctx)!
			if method == 'offered' {
				menu := w.creation_menu(ctx)!
				return (kind in menu.read(ctx)!.kinds).str()
			}
			args.delete('workspace')
			args.delete('by')
			return w.edit(if method == 'signedThing' { 'makeThing' } else { 'makeWorkspace' }, encode(json2.Any(args)), ctx)!
		}
		'list' {
			w := h.hold_workspace(making_header(h, field(args, 'caller'))!, at, ctx)!
			from := str_field(args, 'from')
			assert from == '' || (from == 'here' && at == t.pi)
			return json2.encode(w.listed_items(kind, ctx)!)
		}
		'present' {
			header := making_header(h, field(args, 'party'))!
			if access := t.scope_access(header, at, ctx) { return access.present.str() }
			assert t.role_at(header, at, ctx)!.role == 'none'
			return 'false'
		}
		'hideThing' {
			w := h.hold_workspace(making_header(h, field(args, 'caller'))!, at, ctx)!
			return w.edit('hideThing', encode({
				'thing': field(field(args, 'item').as_map(), 'thing')
				'shown': field(args, 'shown')
			}), ctx)!
		}
		'remove', 'move' {
			if 'caller' !in args { return t.call(method, raw, ctx)! }
			w := h.hold_workspace(making_header(h, field(args, 'caller'))!, at, ctx)!
			args.delete('caller')
			args.delete('workspace')
			return w.edit(if method == 'remove' { 'removeThing' } else { 'moveThing' }, encode(json2.Any(args)), ctx)!
		}
		'makeWorkspace' {
			if 'parts' in args {
				parts := field(args, 'parts').as_array()
				assert parts.len == 1
				part := parts[0].as_map()
				making_bind_parts(t, kind, WorkspacePart{
					kind:  str_field(part, 'kind')
					name:  str_field(part, 'name')
					fixed: field(part, 'fixed').bool()
				}, ctx)!
				args.delete('parts')
			}
			return t.call(method, encode(json2.Any(args)), ctx)!
		}
		else { return t.call(method, raw, ctx)! }
	}
}

fn making_resolve(text string, ids map[string]string) string {
	mut result := text
	for key, id in ids { result = result.replace(key, id) }
	return result
}

fn replay_making(c MakingCase) ! {
	ctx := context.background()
	mut h := making_host()!
	defer { h.close() or {} }
	mut t := h.things_store(ctx)!
	mut ids := {
		c.minted[0]: t.owner(ctx)!.person
	}
	mut refusals := 0
	for i, s in c.steps {
		label := 'making rules ' + c.line.str() + ' #' + i.str() + ' ' + s.method
		raw := making_resolve(s.args, ids)
		before := making_snapshot(h)!
		mut actual := 'null'
		if s.method == 'restart' {
			h.crash()!
			h = h.restart()!
			t = h.things_store(ctx)!
			assert t.owner(ctx)!.person == ids[c.minted[0]]
		} else {
			actual = making_action(h, t, s.method, raw, ctx) or {
				assert s.refused && json2.encode(err.msg()) == s.answer, label + ' ' + err.msg() + ' expected ' + s.answer
				refusals++
				after := making_snapshot(h)!
				if s.method == 'makeWorkspace' {
					// Preparation journals may advance the revision, but a
					// refusal must leave no partial workspace, jobs or parts.
					assert render(json2.Any(after.docs), .canonical) == render(json2.Any(before.docs), .canonical), label
				} else {
					assert before.revision == after.revision, label
				}
				assert ids.len == s.minted
				continue
			}
		}
		assert !s.refused, label + ' accepted ' + actual
		if s.minted > ids.len {
			id := thing_json(actual)!.str()
			assert directory_id(id) && id !in ids.values(), label
			ids[c.minted[ids.len]] = id
			if s.minted > ids.len {
				assert s.method == 'makeWorkspace' && s.minted == ids.len + 1
				list := t.read('placesIn', encode({
					'workspace': json2.Any(id)
				}), ctx)!
				assert list.len == 1
				child := str_field(thing_args(list[0])!, 'thing')
				assert directory_id(child) && child !in ids.values()
				ids[c.minted[ids.len]] = child
			}
		}
		assert ids.len == s.minted, label
		expected := making_resolve(s.answer, ids)
		assert render(thing_json(actual)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + actual + ' expected ' + expected
		if s.method in ['seed', 'machineOwner', 'children', 'places', 'home', 'grants', 'private',
			'present', 'offered', 'list'] {
			assert making_snapshot(h)!.revision == before.revision, label
		}
		if s.method == 'signedWorkspace' {
			assert making_snapshot(h)!.revision == before.revision + 1, label
		}
	}
	assert ids.len == c.minted.len
	assert refusals == c.steps.filter(it.refused).len
	println('PASS making rules ' + c.line.str() + ' in ' + c.steps.len.str() + ' steps with ' + refusals.str() + ' refusals')
}

fn test_making_sources() ! {
	trace := making_corpus()!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.cases.map(it.line) == [183, 199, 204, 210, 223, 231, 240, 263, 263, 289, 304,
		309, 331, 437, 462, 483, 513, 548, 555, 568, 580, 600, 610, 627, 641]
	assert trace.cases.all(it.file == 'test/things/making-rules.test.ts' && it.title != '' && it.steps.len > 0)
	assert trace.cases[7].title != trace.cases[8].title
}

fn test_making_183() ! {
	replay_making(making_corpus()!.cases[0])!
}

fn test_making_199() ! {
	replay_making(making_corpus()!.cases[1])!
}

fn test_making_204() ! {
	replay_making(making_corpus()!.cases[2])!
}

fn test_making_210() ! {
	replay_making(making_corpus()!.cases[3])!
}

fn test_making_223() ! {
	replay_making(making_corpus()!.cases[4])!
}

fn test_making_231() ! {
	replay_making(making_corpus()!.cases[5])!
}

fn test_making_240() ! {
	replay_making(making_corpus()!.cases[6])!
}

fn test_making_263_fixed() ! {
	replay_making(making_corpus()!.cases[7])!
}

fn test_making_263_starter() ! {
	replay_making(making_corpus()!.cases[8])!
}

fn test_making_289() ! {
	replay_making(making_corpus()!.cases[9])!
}

fn test_making_304() ! {
	replay_making(making_corpus()!.cases[10])!
}

fn test_making_309() ! {
	replay_making(making_corpus()!.cases[11])!
}

fn test_making_331() ! {
	replay_making(making_corpus()!.cases[12])!
}

fn test_making_437() ! {
	replay_making(making_corpus()!.cases[13])!
}

fn test_making_462() ! {
	replay_making(making_corpus()!.cases[14])!
}

fn test_making_483() ! {
	replay_making(making_corpus()!.cases[15])!
}

fn test_making_513() ! {
	replay_making(making_corpus()!.cases[16])!
}

fn test_making_548() ! {
	replay_making(making_corpus()!.cases[17])!
}

fn test_making_555() ! {
	replay_making(making_corpus()!.cases[18])!
}

fn test_making_568() ! {
	replay_making(making_corpus()!.cases[19])!
}

fn test_making_580() ! {
	replay_making(making_corpus()!.cases[20])!
}

fn test_making_600() ! {
	replay_making(making_corpus()!.cases[21])!
}

fn test_making_610() ! {
	replay_making(making_corpus()!.cases[22])!
}

fn test_making_627() ! {
	replay_making(making_corpus()!.cases[23])!
}

fn test_making_641() ! {
	replay_making(making_corpus()!.cases[24])!
}

fn making_area(t TestThings, at string, kind string, ctx context.Context) !string {
	return thing_json(t.call('makeWorkspace', encode({
		'workspace': json2.Any(at)
		'name':      'Area'
		'kind':      kind
		'input':     json2.Any(map[string]json2.Any{})
		'by':        json2.Any({
			'kind':   json2.Any('plugin')
			'plugin': 'demo'
		})
	}), ctx)!)!.str()
}

fn test_making_registered_leaf_and_moved_rules_survive_restart() ! {
	ctx := context.background()
	mut h := making_host()!
	defer { h.close() or {} }
	mut t := h.things_store(ctx)!
	t.bind_pending_workspaces([PendingWorkspace{
		name: 'demo.leaf'
		leaf: true
		hook: PendingHook{ run: fn (_ PendingCall, _ context.Context) ! {} }
	}], ctx)!
	t.bind_make_kinds([MakeKind{ name: 'demo.template', applies_only_below: true }], [], ctx)!
	leaf := making_area(t, t.pi, 'demo.leaf', ctx)!
	base := making_area(t, t.pi, 'test.area', ctx)!
	id := t.make_registered(ServerMake{ kind: 'demo.template', plugin: 'demo', workspace: base, name: 'Template' }, ctx)!
	n := making_snapshot(h)!.revision
	if _ := t.make_registered(ServerMake{ kind: 'demo.template', plugin: 'demo', workspace: leaf, name: 'Invalid' }, ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/appliesOnlyBelow'
	}
	assert making_snapshot(h)!.revision == n
	h.crash()!
	h = h.restart()!
	t = h.things_store(ctx)!
	rev := making_snapshot(h)!.revision
	if _ := making_area(t, leaf, 'test.area', ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/leafHoldsNoWorkspaces'
	}
	if _ := t.call('move', encode({
		'workspace': json2.Any(leaf)
		'from':      base
		'thing':     id
	}), ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/appliesOnlyBelow'
	}
	assert making_snapshot(h)!.revision == rev
	t.call('move', encode({
		'workspace': json2.Any(t.pi)
		'from':      base
		'thing':     id
	}), ctx)!
	assert str_field(field(making_snapshot(h)!.docs, 'thing/' + id).as_map(), 'workspace') == t.pi
	println('PASS registered leaf and below-only item retain their restrictions after restart without plugin bindings')
}

fn test_making_independent_overrides_and_live_menu() ! {
	ctx := context.background()
	h := making_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	at := making_area(t, t.pi, 'test.area', ctx)!
	w := h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, at, ctx)!
	menu := w.creation_menu(ctx)!
	names := ['test.defaults', 'test.preset', 'test.switches']
	for i, k in names {
		choices := menu.read(ctx)!
		assert choices.computations == i + 1
		assert choices.kinds.filter(it in names) == names[i..]
		id := w.make_through(k, 'Local', '{}', ctx)!
		before := making_snapshot(h)!.revision
		if _ := w.make_through(k, 'Duplicate', '{}', ctx) {
			assert false
		} else {
			assert err.msg() == 'forbidden/oneHere'
		}
		assert making_snapshot(h)!.revision == before
		rows := w.listed_items(k, ctx)!
		assert rows.last().thing == id
	}
	assert menu.read(ctx)!.kinds.all(it !in names)
	// A local hide of the root switch must not suppress Defaults.
	next := making_area(t, at, 'test.area', ctx)!
	child := h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, next, ctx)!
	root := w.listed_items('test.switches', ctx)![0].thing
	child.edit('hideThing', encode({
		'thing': json2.Any(root)
		'shown': false
	}), ctx)!
	assert child.listed_items('test.defaults', ctx)!.filter(!it.hidden).len == 1
	assert child.listed_items('test.switches', ctx)!.all(it.hidden)
	assert menu.read(ctx)!.computations == 4
	println('PASS three independent override kinds, exact refusal, per-kind inheritance and live menu invalidation')
}

fn test_making_list_timings() ! {
	ctx := context.background()
	h := making_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	header := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	middle := making_area(t, t.pi, 'test.area', ctx)!
	child := making_area(t, middle, 'test.area', ctx)!
	mut expected := []string{}
	// Create nearer items first to distinguish path order from UUID order.
	for at in [child, middle, t.pi] {
		ref := h.hold_workspace(header, at, ctx)!
		mut local := []string{}
		for i in 0 .. 8 {
			local << ref.make_through('test.guide', 'Guide ' + i.str(), '{}', ctx)!
		}
		expected.prepend(local)
	}
	w := h.hold_workspace(header, child, ctx)!
	menu := w.creation_menu(ctx)!
	rev := making_snapshot(h)!.revision
	mut offers := []i64{}
	mut lists := []i64{}
	for i in 0 .. 35 {
		timer := time.new_stopwatch()
		options := menu.read(ctx)!
		elapsed := timer.elapsed().microseconds()
		assert options.computations == 1 && 'test.guide' in options.kinds
		read := time.new_stopwatch()
		visible := w.listed_items('test.guide', ctx)!
		took := read.elapsed().microseconds()
		assert visible.map(it.thing) == expected && visible.all(!it.hidden)
		if i >= 5 {
			offers << elapsed
			lists << took
		}
	}
	assert making_snapshot(h)!.revision == rev
	println('PASS 24 additive guides in path order across three levels, 35 menu and list reads without a write')
	println('Creation permissions (microseconds) ' + json2.encode({
		'menu': offers
		'list': lists
	}))
}

fn test_making_all_parts_checked_before_item_hooks() ! {
	ctx := context.background()
	h := making_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	calls := chan string{cap: 16}
	mut kinds := []MakeKind{}
	for k in ['demo.first', 'demo.second', 'demo.below'] {
		kinds << MakeKind{
			name:               k
			applies_only_below: k == 'demo.below'
			making:             fn [calls] (p MakePreparation, _ context.Context) ! {
				calls <- p.kind
			}
			deleted:            fn [calls] (_ string, _ context.Context) ! {
				calls <- 'item cleanup'
			}
		}
	}
	t.bind_make_kinds(kinds, [], ctx)!
	first := WorkspacePart{ kind: 'demo.first', name: 'First', fixed: true }
	tails := [
		WorkspacePart{ kind: 'demo.absent', name: 'Missing' },
		WorkspacePart{ kind: 'demo.first', name: 'Duplicate' },
		WorkspacePart{ kind: 'demo.second', name: 'Invalid', input: '{"extra":1}' },
		WorkspacePart{ kind: 'demo.below', name: 'Below' },
		WorkspacePart{ kind: 'demo.second', name: 'Second' },
	]
	errors := ['invalid/makeKind', 'invalid/makePart', 'invalid/makeInput', 'invalid/appliesOnlyBelow']
	for i, part in tails {
		pair := [first, part]
		t.bind_pending_workspaces([PendingWorkspace{
			name:  'demo.room'
			leaf:  true
			hook:  PendingHook{ run: fn (_ PendingCall, _ context.Context) ! {} }
			setup: WorkspaceSetup{
				prepare: fn [calls, pair] (p MakePreparation, _ context.Context) ![]WorkspacePart {
					calls <- p.thing
					return pair
				}
				deleted: fn [calls] (id string, _ context.Context) ! {
					calls <- 'room cleanup ' + id
				}
			}
		}], ctx)!
		before := making_snapshot(h)!
		if i < errors.len {
			if _ := making_area(t, t.pi, 'demo.room', ctx) {
				assert false
			} else {
				assert err.msg() == errors[i], err.msg()
			}
			assert calls.len == 2
			start := <-calls
			cleanup := <-calls
			assert directory_id(start) && cleanup == 'room cleanup ' + start
			after := making_snapshot(h)!
			assert render(json2.Any(before.docs), .canonical) == render(json2.Any(after.docs), .canonical)
			assert t.pending_make_cleanup(ctx)!.len == 0
		} else {
			id := making_area(t, t.pi, 'demo.room', ctx)!
			assert calls.len == 3
			room := <-calls
			a := <-calls
			b := <-calls
			assert room == id && a == 'demo.first' && b == 'demo.second'
			assert t.read('placesIn', '{"workspace":"' + id + '"}', ctx)!.len == 2
		}
	}
	println('PASS four invalid second parts started no item hooks, room cleanup ran once each, valid pair committed in order')
}
