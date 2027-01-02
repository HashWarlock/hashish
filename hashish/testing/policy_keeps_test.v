module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode }
import json2

struct KeepReplay {
	revision string
	path     string
	cases    []string
	steps    []KeepDecision
}

struct KeepDecision {
	state    string
	value    string
	by       string
	protects bool
	direct   string
	inside   string
	layer    string
}

const keep_switch = PolicySwitch{'test.board', 'tools'}
const keep_target = PolicyKeep{'test.remote', 'fixture-key', keep_switch}

fn test_pi_keeps_and_refusals() ! {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-policy-keeps.json').to_string()
	trace := json2.decode[KeepReplay](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.path == 'test/things/policy.test.ts'
	assert trace.cases.len == 2 && trace.steps.len == 40
	kind := keep_switch.kind
	for step in trace.steps {
		fields := if step.value == 'missing' {
			map[string]string{}
		} else {
			{
				'tools': step.value
			}
		}
		entry := PolicyLock{ kind: kind, by: step.by, state: step.state, fields: fields }
		all := {
			kind: entry
		}
		now := PolicyNow{
			keeps:    {
				'kept': keep_switch
			}
			gates:    if step.state in ['heldClosed', 'applying'] {
				all
			} else {
				map[string]PolicyLock{}
			}
			locked:   if step.state == 'locked' { all } else { map[string]PolicyLock{} }
			released: if step.state == 'released' { all } else { map[string]PolicyLock{} }
		}
		assert (now.protects('kept') != none) == step.protects
		assert now.protects('other') == none
		assert now.kept_by('kept') == step.layer
		mut view := PeopleView{ config: PeopleConfig{ pi: 'pi', user: 'ann' }, locks: all }
		view.docs[policy_keeps_key] = thing_json('{"kept":{"kind":"test.board","field":"tools"}}')!
		view.docs['thing/kept'] = thing_json('{"workspace":"pi"}')!
		mut direct := ''
		mut inside := ''
		view.check_removal('kept') or { direct = err.msg().all_after('/') }
		view.check_kept_inside(WorkspaceIntent{ actor: Actor{ kind: 'person' }, method: 'removeWorkspace', item: 'pi' }) or {
			inside = err.msg().all_after('/')
		}
		assert direct == step.direct && inside == step.inside
	}
}

fn keep_fixture() !Host {
	return test_server(Options{ plugins: [people_plugin(PeopleConfig{ user: 'ann' })!] })
}

fn keep_area(t TestThings, parent string, ctx context.Context) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"' + parent + '","name":"Area","input":{},"by":{"kind":"manual"}}', ctx)!)!.str()
}

fn keep_owner(h Host, at string, ctx context.Context) !HeldWorkspace {
	t := h.things_store(ctx)!
	return h.hold_workspace('Bearer ' + h.token('person', t.owner(ctx)!.person)!, at, ctx)!
}

fn keep_make(t TestThings, at string, ctx context.Context) !string {
	return t.make_registered(ServerMake{ kind: keep_target.kind, workspace: at, plugin: 'test.maker', name: 'Remote', key: keep_target.key }, ctx)!
}

fn keep_read(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn keep_arm(t TestThings, ctx context.Context) ! {
	t.install_policy_locks([PolicyRequest{keep_switch.kind, 'admin', [keep_switch.field], ['write']}], ctx)!
	t.install_policy_keeps([keep_target], ctx)!
}

fn test_keeps_follow_moves_and_archives_and_recheck_staged_removal() ! {
	ctx := context.background()
	h := keep_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	t.bind_make_kind(MakeKind{ name: keep_target.kind }, ctx)!
	root := keep_owner(h, t.pi, ctx)!
	parent := keep_area(t, t.pi, ctx)!
	nested := keep_area(t, parent, ctx)!
	child := keep_owner(h, parent, ctx)!
	id := keep_make(t, nested, ctx)!
	item := '{"thing":"' + id + '"}'
	remove := '{"thing":"' + id + '","workspace":"' + nested + '"}'
	staged := root.stage_removal(parent, ctx)!
	keep_arm(t, ctx)!
	stamp := keep_read(h)!.revision
	if _ := t.call('remove', remove, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKept'
	}
	local := keep_owner(h, nested, ctx)!
	if _ := local.edit('removeThing', item, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKept'
	}
	if _ := root.edit('removeThing', item, ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/notHere'
	}
	if _ := root.edit('archiveWorkspace', '{"workspace":"' + parent + '","archived":true}', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKeptInside'
	}
	if _ := staged.commit(ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKeptInside'
	}
	assert keep_read(h)!.revision == stamp
	t.call('setArchived', '{"workspace":"' + nested + '","parent":"' + parent + '","archived":true}', ctx)!
	assert !local.present(ctx)
	if _ := root.edit('removeWorkspace', '{"workspace":"' + parent + '"}', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKeptInside'
	}
	if _ := root.edit('archiveWorkspace', '{"workspace":"' + parent + '","archived":true}', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKeptInside'
	}
	child.edit('archiveWorkspace', '{"workspace":"' + nested + '","archived":false}', ctx)!
	assert local.present(ctx)
	other := keep_area(t, t.pi, ctx)!
	t.call('move', '{"thing":"' + id + '","from":"' + nested + '","workspace":"' + other + '"}', ctx)!
	staged.commit(ctx)!
	assert !child.present(ctx)
	if _ := root.stage_removal(other, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKeptInside'
	}
	t.call('removeWorkspace', '{"workspace":"' + other + '"}', ctx)!
	assert 'thing/' + id !in keep_read(h)!.docs
	assert keep_make(t, t.pi, ctx)! == id
	if _ := root.edit('removeThing', item, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKept'
	}
	t.install_policy_keeps([], ctx)!
	root.edit('removeThing', item, ctx)!
	assert 'thing/' + id !in keep_read(h)!.docs
}

fn test_keeps_restart_frozen_and_false_unlocks() ! {
	ctx := context.background()
	h := keep_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	t.bind_make_kind(MakeKind{ name: keep_target.kind }, ctx)!
	id := t.thing_id_for(keep_target.kind, keep_target.key, ctx)!
	seed := thing_json(t.call('make', '{"kind":"test.board","workspace":"pi","name":"Board","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
	keep_arm(t, ctx)!
	frozen := r.read(ctx)!
	assert frozen.kept_by(id) == 'admin'
	assert (frozen.protects(id) or { return error('missing protection') }) == keep_switch
	assert keep_make(t, t.pi, ctx)! == id
	off := PolicyStep{ action: .bind, seed: seed, values: '{"tools":false}' }
	assert t.step_policy_lock(frozen.gates[keep_switch.kind], off, ctx)!.changed
	assert r.read(ctx)!.protects(id) == none
	assert t.step_policy_lock(r.read(ctx)!.gates[keep_switch.kind], PolicyStep{ action: .read, values: off.values }, ctx)!.changed
	assert r.read(ctx)!.kept_by(id) == ''
	assert frozen.kept_by(id) == 'admin'
	saved := keep_read(h)!
	assert !encode(saved.docs[policy_keeps_key] or { return error('missing keeps') }).contains(keep_target.key)
	h.crash()!
	fresh := h.restart()!
	defer { fresh.close() or {} }
	rebound := fresh.things_store(ctx)!
	current := fresh.policy_snapshots(ctx)!
	assert current.read(ctx)!.kept_by(id) == 'admin'
	remove := '{"thing":"' + id + '","workspace":"pi"}'
	if _ := rebound.call('remove', remove, ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyKept'
	}
	assert !rebound.step_policy_lock(frozen.gates[keep_switch.kind], off, ctx)!.changed
	assert rebound.step_policy_lock(current.read(ctx)!.gates[keep_switch.kind], off, ctx)!.changed
	rebound.call('remove', remove, ctx)!
	assert 'thing/' + id !in keep_read(fresh)!.docs
}

fn test_keeps_replacement_is_atomic_and_validated() ! {
	ctx := context.background()
	h := keep_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	keep_arm(t, ctx)!
	start := keep_read(h)!.revision
	inactive := PolicyKeep{keep_target.kind, keep_target.key, PolicySwitch{'test.board', 'different'}}
	t.install_policy_keeps([inactive, keep_target], ctx)!
	assert keep_read(h)!.revision == start
	for bad in [PolicyKeep{'invalid', 'x', keep_switch}, PolicyKeep{'test.area', 'x', keep_switch},
		PolicyKeep{'test.remote', 'x', PolicySwitch{'test.board', ''}},
		PolicyKeep{'test.remote', 'x', PolicySwitch{'test.area', 'tools'}}] {
		if _ := t.install_policy_keeps([inactive, bad], ctx) {
			assert false
		} else {
			assert err.msg() == 'invalid/policyKeep'
		}
	}
	id := t.thing_id_for(keep_target.kind, keep_target.key, ctx)!
	assert r.read(ctx)!.kept_by(id) == 'admin'
	assert keep_read(h)!.revision == start
	token := t.begin_request_restore(ctx)!
	if _ := t.install_policy_keeps([], ctx) {
		assert false
	}
	t.end_request_restore(token, ctx)!
	t.install_policy_keeps([keep_target, inactive], ctx)!
	assert r.read(ctx)!.kept_by(id) == ''
	assert r.read(ctx)!.generation == 4
	t.install_policy_keeps([], ctx)!
	assert policy_keeps_key !in keep_read(h)!.docs
}
