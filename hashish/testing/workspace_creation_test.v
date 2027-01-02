module testing

import context
import hashish.internal.chord
import hashish.internal.model { field, render, str_field }
import json2
import time

struct CatalogTrace {
	revision string
	cases    []CatalogCase
}

struct CatalogCase {
	line   int
	title  string
	minted []string
	steps  []CatalogStep
}

struct CatalogStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn catalog_server() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn () i64 {
				return 1700000000000
			}
		})!]
	})!
}

fn catalog_snapshot(host Host) !chord.Snapshot {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!
}

fn catalog_fix(ids map[string]string, raw string) string {
	mut out := raw
	for placeholder, id in ids { out = out.replace(placeholder, id) }
	return out
}

fn catalog_open(host Host, person string, at string, ctx context.Context) !HeldWorkspace {
	return host.hold_workspace('Bearer ' + host.token('person', person)!, at, ctx)!
}

fn catalog_replay(c CatalogCase) ! {
	ctx := context.background()
	host := catalog_server()!
	defer { host.close() or {} }
	store := host.things_store(ctx)!
	store.extra_workspace_kind(false, ctx)!
	mut ids := {
		c.minted[0]: store.owner(ctx)!.person
	}
	mut held := ?CreationMenu(none)
	mut versions := map[string]u64{}
	for i, s in c.steps {
		label := 'catalog ' + c.line.str() + ' #' + i.str() + ' ' + s.method
		raw := catalog_fix(ids, s.args)
		before := catalog_snapshot(host)!.revision
		args := thing_args(raw)!
		answer := match s.method {
			'hold' {
				w := catalog_open(host, str_field(args, 'person'), str_field(args, 'workspace'), ctx)!
				menu := w.creation_menu(ctx)!
				held = menu
				json2.encode(menu.read(ctx)!.kinds)
			}
			'choices', 'count' {
				menu := held or { return error('menu was not opened') }
				now := menu.read(ctx)!
				if s.method == 'choices' {
					json2.encode(now.kinds)
				} else if str_field(args, 'what') == 'world-asks' {
					now.catalog_updates.str()
				} else {
					now.computations.str()
				}
			}
			'bind' {
				name := str_field(args, 'name')
				binding := if field(args, 'hook') == json2.Any(true) {
					WorkspaceKindBinding{ installed: true, making: fn (_ context.Context) ! {} }
				} else {
					WorkspaceKindBinding{ installed: field(args, 'installed') == json2.Any(true) }
				}
				version := store.bind_workspace_kind(name, binding, ctx)!
				assert version > versions[name], label
				versions[name] = version
				if menu := held { menu.read(ctx)! }
				'null'
			}
			else { store.call(s.method, raw, ctx)! }
		}
		assert !s.refused
		if s.minted > ids.len {
			id := thing_json(answer)!.str()
			assert s.minted == ids.len + 1 && directory_id(id) && id !in ids.values(), label
			ids[c.minted[ids.len]] = id
		}
		expected := catalog_fix(ids, s.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + answer + ' expected ' + expected
		if s.method in ['hold', 'choices', 'count', 'bind'] {
			assert catalog_snapshot(host)!.revision == before, label
		}
	}
	assert ids.len == c.minted.len
}

fn test_pinned_creation_menus() ! {
	data := json2.decode[CatalogTrace]($embed_file('testdata/workspace_creation.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.map(it.line) == [1127, 1150, 1162]
	mut count := 0
	for c in data.cases {
		catalog_replay(c)!
		count += c.steps.len
	}
	assert count == 40
	println('Workspace creation | 3 original callbacks, 40 steps, 0 refusals')
}

fn catalog_make(kind string) string {
	return '{"kind":"test.' + kind + '","name":"Demo","input":{}}'
}

fn catalog_create(w HeldWorkspace, kind string, workspace bool, ctx context.Context) !string {
	method := if workspace { 'makeWorkspace' } else { 'makeThing' }
	return thing_json(w.edit(method, catalog_make(kind), ctx)!)!.str()
}

fn test_creation_commit_and_invalidation() ! {
	ctx := context.background()
	host := catalog_server()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	owner := t.owner(ctx)!.person
	root := catalog_open(host, owner, 'pi', ctx)!
	at := catalog_create(root, 'area', true, ctx)!
	admin := catalog_open(host, owner, at, ctx)!
	person := t.person('Ada', [at], 'editor', ctx)!.person
	w := catalog_open(host, person, at, ctx)!
	menu := w.creation_menu(ctx)!
	initial := menu.read(ctx)!
	assert initial.computations == 1 && 'test.defaults' in initial.kinds
	defaults := catalog_create(w, 'defaults', false, ctx)!
	rev := catalog_snapshot(host)!.revision
	assert 'test.defaults' !in menu.read(ctx)!.kinds
	if _ := catalog_create(w, 'defaults', false, ctx) {
		assert false
	}
	if _ := catalog_create(w, 'board', true, ctx) {
		assert false
	}
	if _ := w.edit('makeThing', '{"name":"Forged","kind":"test.board","by":{"kind":"manual"},"input":{}}', ctx) {
		assert false
	}
	assert catalog_snapshot(host)!.revision == rev
	w.edit('removeThing', '{"thing":"' + defaults + '"}', ctx)!
	assert menu.read(ctx)!.kinds == initial.kinds
	catalog_create(w, 'guide', false, ctx)!
	catalog_create(w, 'login', false, ctx)!
	assert menu.read(ctx)!.computations == 3
	leaf := catalog_create(w, 'leaf', true, ctx)!
	child := catalog_open(host, person, leaf, ctx)!
	assert 'test.area' !in child.creation_menu(ctx)!.read(ctx)!.kinds
	if _ := catalog_create(child, 'area', true, ctx) {
		assert false
	}
	t.bind_workspace_kind('test.extra', WorkspaceKindBinding{
		installed: true
		making:    fn [t] (c context.Context) ! {
			t.extra_workspace_kind(true, c)!
		}
	}, ctx)!
	before := catalog_snapshot(host)!.revision
	if _ := catalog_create(w, 'extra', true, ctx) {
		assert false
	}
	assert catalog_snapshot(host)!.revision == before
	assert menu.read(ctx)!.computations == 3 && menu.read(ctx)!.catalog_updates == 0
	catalog_create(w, 'extra', true, ctx)!
	t.bind_workspace_kind('test.extra', WorkspaceKindBinding{
		installed: true
		making:    fn [admin, person] (c context.Context) ! {
			admin.set_role(person, 'participant', '', c)!
		}
	}, ctx)!
	last := catalog_snapshot(host)!.revision
	if _ := w.edit('makeWorkspace', '{"name":"Bad","kind":"test.extra","input":{"bad":true}}', ctx) {
		assert false
	}
	assert catalog_snapshot(host)!.revision == last
	if _ := catalog_create(w, 'extra', true, ctx) {
		assert false
	}
	assert catalog_snapshot(host)!.revision == last + 1
	assert menu.read(ctx)!.kinds.len == 0
	println('Creation commits | duplicate default, forged identity, leaf child, replaced hook, malformed input and demoted creator denied')
}

fn test_creation_worker_and_read_samples() ! {
	ctx := context.background()
	host := catalog_server()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	root := catalog_open(host, t.owner(ctx)!.person, 'pi', ctx)!
	at := catalog_create(root, 'session', true, ctx)!
	w := host.hold_workspace('Bearer ' + host.token('worker', at)!, at, ctx)!
	menu := w.creation_menu(ctx)!
	assert menu.read(ctx)!.kinds == ['test.board', 'test.seeded']
	for kind in ['defaults', 'guide', 'login'] {
		if _ := catalog_create(w, kind, false, ctx) {
			assert false
		}
	}
	id := catalog_create(w, 'board', false, ctx)!
	doc := catalog_snapshot(host)!.docs['thing/' + id] or { return error('missing worker item') }
	assert thing_key(field(doc.as_map(), 'by'), false)! == 'agent/' + at
	for _ in 0 .. 7 { catalog_create(root, 'board', false, ctx)! }
	mut samples := []i64{}
	for i in 0 .. 35 {
		timer := time.new_stopwatch()
		now := menu.read(ctx)!
		elapsed := timer.elapsed().microseconds()
		assert now.computations == 1 && now.kinds == ['test.board', 'test.seeded']
		if i >= 5 { samples << elapsed }
	}
	println('Creation worker | person-only and admin-only choices denied, creator bound to session')
	println('8 boards | creation menu us ' + samples.str())
}
