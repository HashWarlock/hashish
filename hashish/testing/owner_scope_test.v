module testing

import context
import hashish.internal.chord
import hashish.internal.model { field, render, str_field }
import json2

struct OwnerTraceCorpus {
	revision string
	cases    []OwnerTraceCase
}

struct OwnerTraceCase {
	file   string
	line   int
	title  string
	minted []string
	steps  []OwnerTraceStep
}

struct OwnerTraceStep {
	method  string
	args    string
	answer  string
	minted  int
	refused bool
}

fn trace_owner_corpus() !OwnerTraceCorpus {
	return json2.decode[OwnerTraceCorpus]($embed_file('testdata/owner_scope.json').to_string(),
		strict: true
	)!
}

fn trace_owner_host() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'Ann'

			now: fn () i64 { return 1700000000000 }
		})!]
	})!
}

fn trace_owner_snapshot(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn owner_trace_replace(text string, ids map[string]string) string {
	mut result := text
	for key, id in ids { result = result.replace(key, id) }
	return result
}

fn owner_admitted(a OwnerAccess, ctx context.Context) !bool {
	a.role_persons('', ctx) or {
		if err.msg() != unavailable { return err }
		return false
	}
	return true
}

fn replay_owner(c OwnerTraceCase) ! {
	ctx := context.background()
	h := trace_owner_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	owner := t.owner(ctx)!
	mut ids := {
		c.minted[0]: owner.person
	}
	mut held := map[string]OwnerAccess{}
	access := t.owner_access('Bearer ' + h.token('person', owner.person)!)!
	for i, s in c.steps {
		label := c.file + ':' + c.line.str() + ' step ' + i.str() + ' ' + s.method
		assert !s.refused, label
		prior := trace_owner_snapshot(h)!.revision
		raw := owner_trace_replace(s.args, ids)
		args := thing_args(raw)!
		actual := match s.method {
			'machineOwner' { json2.encode(t.owner(ctx)!) }
			'rolePersons' { json2.encode(access.role_persons(str_field(args, 'workspace'), ctx)!) }
			'ownerFlag', 'admitOwner', 'heldOwner' {
				p := field(args, 'principal').as_map()
				kind := str_field(p, 'kind')
				if kind == 'server' {
					if _ := h.token(kind, 'server') { return error('server sign-in issued') }
					view := PeopleView{}
					view.owner_right(Actor{ kind: kind }).str()
				} else {
					assert kind in ['person', 'worker']
					id := str_field(p, if kind == 'person' { 'person' } else { 'session' })
					key := kind + '/' + id
					if key !in held {
						assert s.method != 'heldOwner'
						held[key] = t.owner_access('Bearer ' + h.token(kind, id)!)!
					}
					a := held[key] or { return error(label) }
					if s.method == 'ownerFlag' {
						a.read(ctx)!.str()
					} else {
						owner_admitted(a, ctx)!.str()
					}
				}
			}
			else { t.call(s.method, raw, ctx)! }
		}
		if s.method in ['makeWorkspace', 'make', 'createPerson', 'makeGroup'] {
			// Parallel creations may reserve several IDs before the first reply.
			key := thing_json(s.answer)!.str()
			id := thing_json(actual)!.str()
			assert key in c.minted && key !in ids && directory_id(id) && id !in ids.values(), label
			ids[key] = id
		}
		assert ids.len <= s.minted && s.minted <= c.minted.len, label
		a := render(thing_json(actual)!, .canonical)
		b := render(thing_json(owner_trace_replace(s.answer, ids))!, .canonical)
		if a != b { return error(label + ' got ' + a + ' expected ' + b) }
		if s.method in ['ownerFlag', 'heldOwner', 'admitOwner', 'machineOwner', 'rolePersons'] {
			assert trace_owner_snapshot(h)!.revision == prior, label
		}
	}
	assert ids.len == c.minted.len
	println('PASS ' + c.file + ' ' + c.line.str() + ' in ' + c.steps.len.str() + ' steps')
}

fn test_pinned_owner_scope() ! {
	corpus := trace_owner_corpus()!
	assert corpus.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert corpus.cases.len == 5
	mut count := 0
	for c in corpus.cases {
		replay_owner(c)!
		count += c.steps.len
	}
	assert count == 62
	println('Owner access and branch roles 5 callbacks 62 steps')
}

fn test_workspace_admin_cannot_read_owner_roster() ! {
	ctx := context.background()
	h := trace_owner_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	admin := t.person('Admin', ['pi'], 'admin', ctx)!
	a := t.owner_access('Bearer ' + h.token('person', admin.person)!)!
	assert !a.read(ctx)! && !owner_admitted(a, ctx)!
	if _ := t.owner_access('Bearer forged') {
		assert false
	}
	o := t.owner_access('Bearer ' + h.token('person', t.owner(ctx)!.person)!)!
	if _ := o.role_persons('missing', ctx) {
		assert false
	}
	println('PASS owner roster refuses workspace Admin, forged sign-in and missing branch')
}

fn test_saved_share_reopens_only_for_a_new_authorized_session() ! {
	ctx := context.background()
	h := trace_owner_host()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	person := t.owner(ctx)!.person
	header := 'Bearer ' + h.token('person', person)!
	other := t.person('Rae', [], '', ctx)!.person
	prior := 'Bearer ' + h.token('person', other)!
	grant := t.owner_access(prior)!
	t.set_owner(header, other, true, ctx)!
	assert grant.read(ctx)!
	watch := t.watch_share(prior, 'pi', '', ctx)!
	assert watch.read(ctx)!.rows.len == 2
	t.set_owner(header, other, false, ctx)!
	assert !grant.read(ctx)! && !owner_admitted(grant, ctx)!
	if _ := watch.read(ctx) {
		assert false
	}
	t.person('Lee', ['pi'], 'viewer', ctx)!
	held := t.owner_access(header)!
	people := held.role_persons('pi', ctx)!
	assert people.len == 2 && other !in people
	open := t.watch_share(header, 'pi', '', ctx)!
	expected := open.read(ctx)!
	assert expected.rows.len == 2
	h.crash()!
	if _ := open.read(ctx) {
		assert false
	}
	if _ := held.read(ctx) {
		assert false
	}
	if _ := held.role_persons('pi', ctx) {
		assert false
	}
	next := h.restart()!
	defer { next.close() or {} }
	restore := next.things_store(ctx)!
	if _ := restore.owner_access(header) {
		assert false
	}
	if _ := restore.watch_share(header, 'pi', '', ctx) {
		assert false
	}
	active := 'Bearer ' + next.token('person', person)!
	reopened := restore.owner_access(active)!
	assert reopened.read(ctx)! && reopened.role_persons('pi', ctx)! == people
	current := restore.watch_share(active, 'pi', '', ctx)!
	defer { current.close() }
	assert current.read(ctx)! == expected
	revoked := 'Bearer ' + next.token('person', other)!
	former := restore.owner_access(revoked)!
	assert !former.read(ctx)! && !owner_admitted(former, ctx)!
	if _ := restore.watch_share(revoked, 'pi', '', ctx) {
		assert false
	}
	println('PASS crash restored the roster and Share rows, rejected stale sessions and preserved withdrawal')
}
