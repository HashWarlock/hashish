module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, render, str_field }
import json2
import time

struct ObserverTrace {
	revision string
	cases    []ObserverCase
}

struct ObserverCase {
	line   int
	title  string
	minted []string
	steps  []ObserverStep
}

struct ObserverStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn observer_server() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn () i64 {
				return 1700000000000
			}
		})!]
	})!
}

fn observer_snapshot(host Host) !chord.Snapshot {
	return chord.read(host.runtime.dirs.state, record_scope, directory_object)!
}

fn observer_fix(ids map[string]string, raw string) string {
	mut out := raw
	for placeholder, id in ids { out = out.replace(placeholder, id) }
	return out
}

// Construct and release on a thread that exits before collection. This
// keeps stale pointers on the test runner's stack out of Boehm's roots.
fn observer_steps(host Host, c ObserverCase) !GCWeakReference {
	ctx := context.background()
	t := host.things_store(ctx)!
	mut ids := {
		c.minted[0]: t.owner(ctx)!.person
	}
	mut opened := map[int]&WorkspaceSubscription{}
	mut weak := GCWeakReference{}
	mut child := 0
	for i, s in c.steps {
		label := 'watch ' + c.line.str() + ' #' + i.str() + ' ' + s.method
		raw := observer_fix(ids, s.args)
		version := observer_snapshot(host)!.revision
		args := thing_args(raw)!
		handle := field(args, 'handle').int()
		answer := match s.method {
			'attach' {
				header := 'Bearer ' + host.token('person', str_field(args, 'person'))!
				source := str_field(args, 'source')
				h := t.attach_workspace(header, str_field(args, 'workspace'), source, ctx)!
				if c.line == 1383 {
					$if gcboehm ?&& !gcboehm_leak ? {
						weak = unsafe { gc_weak_reference(h) } or { return error('weak handle unavailable') }
						assert !isnil(weak.get())
					}
				}
				opened[handle] = h
				if source == 'children' { child = handle }
				assert t.workspace_counts().attachments == opened.len
				'null'
			}
			'detach' {
				h := opened[handle] or { return error('missing listener') }
				detach := h.detach
				detach()
				detach()
				opened.delete(handle)
				assert t.workspace_counts().attachments == opened.len
				if _ := h.children(ctx) {
					assert false
				}
				'null'
			}
			'facts' {
				h := opened[child] or { return error('missing child listener') }
				mut rows := [][]json2.Any{}
				for x in h.children(ctx)! {
					p := x.presence.as_map()
					rows << [json2.Any(x.workspace), field(p, 'kind'),
						json2.Any(field(p, 'touchedAt').i64()), json2.Any(str_field(p, 'attention'))]
					if str_field(p, 'kind') == 'inert' {
						assert p.len == 1
					}
				}
				json2.encode(rows)
			}
			'views' { t.workspace_counts().views.str() }
			'pathBuilds' { t.workspace_counts().builds.str() }
			'collected' {
				// The caller tests the actual weak handle after this thread exits.
				assert c.line == 1383 && s.answer == 'true' && opened.len == 0 && s.minted == ids.len && !s.refused
				continue
			}
			'released' {
				status := t.workspace_counts()
				(status.views == 0 && status.attachments == 0 && status.paths == 0).str()
			}
			else {
				result := t.call(s.method, raw, ctx)!
				if s.method == 'setFacts' {
					holder := opened[child] or { return error('missing listener at commit') }
					assert holder.changed() && !holder.changed()
				}
				result
			}
		}
		assert !s.refused
		if s.minted > ids.len {
			id := thing_json(answer)!.str()
			assert s.minted == ids.len + 1 && directory_id(id) && id !in ids.values(), label
			ids[c.minted[ids.len]] = id
		}
		expected := observer_fix(ids, s.answer)
		assert render(thing_json(answer)!, .canonical) == render(thing_json(expected)!, .canonical), label + ' ' + answer + ' expected ' + expected
		if s.method in ['attach', 'detach', 'released', 'pathBuilds', 'views', 'facts'] {
			assert observer_snapshot(host)!.revision == version, label
		}
	}
	assert ids.len == c.minted.len
	return weak
}

fn observer_case(c ObserverCase) ! {
	host := observer_server()!
	defer { host.close() or {} }
	runner := spawn observer_steps(host, c)
	ref := runner.wait()!
	if c.line != 1383 { return }
	$if gcboehm ?&& !gcboehm_leak ? {
		for _ in 0 .. 20 {
			gc_collect()
			if isnil(ref.get()) {
				println('Workspace collection | weak V handle released on Boehm')
				return
			}
			time.sleep(time.millisecond)
		}
		return error('retained workspace subscription')
	} $else {
		println('Workspace collection | scope released, weak collection requires Boehm')
	}
}

fn test_workspace_listener_callbacks() ! {
	data := json2.decode[ObserverTrace]($embed_file('testdata/workspace_observers.json').to_string(),
		strict: true
	)!
	assert data.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert data.cases.map(it.line) == [1309, 1383, 1397, 1667]
	mut count := 0
	for c in data.cases {
		observer_case(c)!
		count += c.steps.len
	}
	assert count == 60
	println('Workspace observers | 4 original callbacks, 60 steps')
}

fn observer_team(t TestThings, at string) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + at + '","name":"Area","input":{},"by":{"kind":"manual"}}', context.background())!)!.str()
}

fn test_private_marks_and_scoped_child_watch() ! {
	ctx := context.background()
	host := observer_server()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	at := observer_team(t, 'pi')!
	child := observer_team(t, at)!
	other := observer_team(t, 'pi')!
	ada := t.person('Ada', [at], 'editor', ctx)!.person
	bo := t.person('Bo', [at], 'editor', ctx)!.person
	header := 'Bearer ' + host.token('person', ada)!
	second := 'Bearer ' + host.token('person', bo)!
	t.register_marks([define_mark(MarkSpec{ name: 'test.seen', scalar: 'integer', fallback: '0', rises: true })!], ctx)!
	if _ := t.attach_workspace(second, other, 'children', ctx) {
		assert false
	}
	assert t.workspace_counts().paths == 0
	first := t.attach_workspace(header, at, 'children', ctx)!
	also := t.attach_workspace(header, at, 'children', ctx)!
	peer := t.attach_workspace(second, at, 'children', ctx)!
	assert t.workspace_counts().paths == 2 && t.workspace_counts().attachments == 3 && t.workspace_counts().views == 2
	initial := t.workspace_counts().builds
	t.set_mark(header, child, child, 'test.seen', '5', ctx)!
	t.set_mark(header, child, child, 'test.seen', '7', ctx)!
	assert !peer.changed() && first.changed() && !first.changed() && also.changed()
	row := first.children(ctx)![0]
	assert field(field(row.presence.as_map(), 'marks').as_map(), 'test.seen').int() == 7
	assert field(peer.children(ctx)![0].presence.as_map(), 'marks').as_map().len == 0
	t.call('setFacts', '{"row":"' + other + '","kind":"test.area","attention":"working","touchedAt":17}', ctx)!
	assert !peer.changed() && !first.changed()
	assert t.workspace_counts().builds == initial
	first.detach()
	assert t.workspace_counts().paths == 2
	also.detach()
	peer.detach()
	assert t.workspace_counts().paths == 0
	t.with_children(header, at, ctx, fn (s &WorkspaceSubscription) ! {
		assert s.children(context.background())!.len == 1
		return error('end of page')
	}) or { assert err.msg() == 'end of page' }
	assert t.workspace_counts().attachments == 0 && t.workspace_counts().paths == 0
	println('Workspace observers | one path per caller, private marks, coalesced signals and cleanup on error')
}

fn test_child_path_revocation_and_reload() ! {
	ctx := context.background()
	host := observer_server()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	team := observer_team(t, 'pi')!
	middle := observer_team(t, team)!
	deep := observer_team(t, middle)!
	other := observer_team(t, 'pi')!
	person := t.person('Kim', [deep], 'editor', ctx)!.person
	header := 'Bearer ' + host.token('person', person)!
	branch := t.attach_workspace(header, team, 'children', ctx)!
	assert branch.children(ctx)![0].presence.as_map().len == 1
	if _ := t.attach_workspace(header, team, 'picker', ctx) {
		assert false
	}
	t.call('setFacts', '{"row":"' + middle + '","kind":"test.area","attention":"working","touchedAt":17}', ctx)!
	assert !branch.changed()
	before_move := t.workspace_counts().builds
	t.call('moveWorkspace', '{"workspace":"' + deep + '","parent":"' + middle + '","to":"' + other + '"}', ctx)!
	assert t.workspace_counts().builds == before_move + 1
	assert branch.changed()
	if _ := branch.children(ctx) {
		assert false
	}
	t.call('moveWorkspace', '{"workspace":"' + deep + '","parent":"' + other + '","to":"' + middle + '"}', ctx)!
	assert branch.children(ctx)![0].presence.as_map().len == 1
	host.reload_people(ctx)!
	assert t.workspace_counts().attachments == 0 && t.workspace_counts().paths == 0
	if _ := branch.children(ctx) {
		assert false
	}
	branch.detach()
	println('Workspace observers | no inert activity, move revokes path, return restores it, reload drops holds')
}

fn test_child_summary_checks_access_after_migration() ! {
	ctx := context.background()
	host := observer_server()!
	defer { host.close() or {} }
	t := host.things_store(ctx)!
	chat := thing_json(t.call('makeWorkspace', '{"workspace":"pi","kind":"test.chat","name":"Review","input":{},"by":{"kind":"plugin","plugin":"test.notes"}}', ctx)!)!.str()
	person := t.person('Kim', [chat], 'viewer', ctx)!.person
	header := 'Bearer ' + host.token('person', person)!
	form := RowSummary{
		kind:    'test.chat'
		version: 1
		fields:  {
			'turns': 'integer'
		}
	}
	t.register_summary(form, ctx)!
	t.call('setFacts', '{"row":"' + chat + '","kind":"test.chat","summary":{"turns":3}}', ctx)!
	reader := t.attach_workspace(header, 'pi', 'children', ctx)!
	defer { reader.detach() }
	row := reader.children(ctx)![0]
	assert field(field(row.presence.as_map(), 'summary').as_map(), 'turns').int() == 3
	t.register_summary(RowSummary{
		...form
		version: 2
		migrate: fn [t, person, chat] (old string, _ int) !string {
			t.call('unsetRole', encode({
				'workspace': json2.Any(chat)
				'party':     directory_party(person)
			}), context.background())!
			return old
		}
	}, ctx)!
	assert reader.changed()
	if _ := reader.children(ctx) {
		assert false
	}
	if _ := reader.children(ctx) {
		assert false
	}
	println('Workspace migration | revoked during migration, withheld summary and rejected next read')
}
