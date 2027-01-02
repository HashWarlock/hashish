module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode, field, str_field }
import json2
import os
import time

struct RadiusReplay {
	revision      string
	path          string
	cases         []string
	mcp           []string
	contributions []RadiusBinding
	url           string
	steps         []RadiusObservation
}

struct RadiusBinding {
	kind string
	key  string
	lock PolicySwitch
}

struct RadiusObservation {
	field  string
	action string
	on     bool
	placed bool
	exists bool
	open   bool
	usable bool
	error  string
}

fn radius_fixture() !Host {
	return test_server(Options{
		plugins: [
			people_plugin(PeopleConfig{ user: 'ann', radius: true, hold_radius: true })!,
			Plugin{ name: 'pi.radius' },
			Plugin{ name: 'pi.mcp' },
		]
	})
}

fn radius_record(h Host) !chord.Snapshot {
	return chord.read(h.runtime.dirs.state, record_scope, directory_object)!
}

fn radius_owner(h Host, t TestThings, ctx context.Context) !string {
	return 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
}

fn radius_area(t TestThings, ctx context.Context) !string {
	return thing_json(t.call('makeWorkspace', '{"kind":"test.area","workspace":"pi","name":"Area","input":{},"by":{"kind":"manual"}}', ctx)!)!.str()
}

fn radius_move(t TestThings, thing string, from string, to string, ctx context.Context) ! {
	t.call('move', '{"thing":"' + thing + '","from":"' + from + '","workspace":"' + to + '"}', ctx)!
}

fn radius_remove(t TestThings, id string, ctx context.Context) ! {
	t.call('remove', '{"thing":"' + id + '","workspace":"pi"}', ctx)!
}

fn radius_lock(t TestThings, r PolicySnapshots, name string, action string, ctx context.Context) ! {
	t.install_policy_locks([], ctx)!
	if action in ['clear', 'open'] { return }
	t.install_policy_locks([PolicyRequest{radius_account, 'admin', [name], []}], ctx)!
	entry := r.read(ctx)!.gates[radius_account]
	assert entry.seed == t.radius_status(name, ctx)!.account
	if action == 'gate' { return }
	if action == 'closed' {
		t.step_policy_lock(entry, PolicyStep{ action: .fail, why: 'badValue' }, ctx)!
		return
	}
	on := action == 'locked'
	bind := PolicyStep{ action: .bind, seed: entry.seed, values: '{"' + name + '":' + on.str() + '}' }
	t.step_policy_lock(entry, bind, ctx)!
	t.write_radius_switch(name, on, ctx)!
	t.step_policy_lock(r.read(ctx)!.gates[radius_account], PolicyStep{ action: .read }, ctx)!
	assert r.read(ctx)!.locked[radius_account].fields[name] == on.str()
}

fn radius_replay(trace RadiusReplay, binding RadiusBinding, ctx context.Context) ! {
	h := radius_fixture()!
	defer { h.close() or {} }
	r := h.policy_snapshots(ctx)!
	assert !r.read(ctx)!.effects_open(radius_account)
	t := h.things_store(ctx)!
	header := radius_owner(h, t, ctx)!
	id := t.thing_id_for(binding.kind, binding.key, ctx)!
	name := binding.lock.field
	assert r.read(ctx)!.keeps[id] == binding.lock
	assert r.read(ctx)!.effects_open(radius_account)
	mut at := ''
	for step in trace.steps {
		if step.field != name { continue }
		mut failure := ''
		match step.action {
			'connect', 'reconnect' { t.radius_access('https://radius.example///', ctx)! }
			'disconnect' { t.radius_access('', ctx)! }
			'manual' { radius_remove(t, id, ctx)! }
			'cut' {
				at = radius_area(t, ctx)!
				radius_move(t, id, t.pi, at, ctx)!
				root := h.hold_workspace(header, t.pi, ctx)!
				if _ := root.edit('removeWorkspace', '{"workspace":"' + at + '"}', ctx) {
					assert false
				} else {
					assert err.msg() == 'forbidden/policyKeptInside'
				}
				t.call('removeWorkspace', '{"workspace":"' + at + '"}', ctx)!
			}
			'archive' {
				at = radius_area(t, ctx)!
				radius_move(t, id, t.pi, at, ctx)!
				t.call('setArchived', '{"parent":"pi","workspace":"' + at + '","archived":true}', ctx)!
			}
			'restore' {
				t.call('setArchived', '{"parent":"pi","workspace":"' + at + '","archived":false}', ctx)!
			}
			'on', 'off' {
				t.set_radius(header, name, step.action == 'on', ctx) or {
					failure = if err.msg() == 'invalid/keptArchived' {
						'archived'
					} else {
						err.msg().all_after('/')
					}
				}
			}
			'gate', 'closed', 'open', 'locked', 'lockedOff', 'clear' {
				radius_lock(t, r, name, step.action, ctx)!
			}
			'start', 'follow' {}
			else {
				assert false, step.action
			}
		}
		if step.action !in ['on', 'off'] {
			t.follow_radius(ctx) or {
				assert step.action == 'lockedOff' && err.msg() == 'invalid/keptArchived'
			}
		}
		state := t.radius_status(name, ctx)!
		if step.action == 'connect' {
			raw := radius_record(h)!.docs['thing/' + id] or { return error('missing Radius item') }
			assert str_field(raw.as_map(), 'name') == if name == 'tools' {
				'radius'
			} else {
				'Radius'
			}
			assert str_field(field(raw.as_map(), 'by').as_map(), 'plugin') == 'pi.radius'
		}
		assert failure == step.error, step.action
		assert state.thing == id && state.exists == step.exists && state.placed == step.placed, step.action
		assert state.on == step.on && state.open == step.open && state.usable == step.usable, step.action
		assert r.read(ctx)!.effects_open(radius_account) == step.open
		assert state.url == if step.usable && name == 'tools' { trace.url } else { '' }
	}
}

fn test_pi_radius_kept_switches_on_chord() ! {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-radius-sync.json').to_string()
	trace := json2.decode[RadiusReplay](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.path == 'test/things/policy.test.ts'
	assert trace.cases.len == 4 && trace.mcp.len == 6 && trace.contributions.len == 2 && trace.steps.len == 54
	for binding in trace.contributions { radius_replay(trace, binding, context.background())! }
}

fn test_radius_authority_and_no_credentials_in_chord() ! {
	h := radius_fixture()!
	defer { h.close() or {} }
	ctx := context.background()
	t := h.things_store(ctx)!
	hdr := radius_owner(h, t, ctx)!
	other := t.person('Luna', [t.pi], 'admin', ctx)!
	admin := 'Bearer ' + h.token('person', other.person)!
	t.radius_access('https://radius.example', ctx)!
	item := t.radius_status('tools', ctx)!
	rev := radius_record(h)!.revision
	for bad in ['http://example.org', 'https://token@radius.example',
		'https://radius.example/?access=secret', 'https://bad host'] {
		if _ := t.radius_access(bad, ctx) {
			assert false
		}
	}
	for token in [admin, 'Bearer invalid', ''] {
		if _ := t.set_radius(token, 'tools', false, ctx) {
			assert false
		}
	}
	if _ := t.set_radius(hdr, 'extra', false, ctx) {
		assert false
	}
	if _ := radius_remove(t, item.account, ctx) {
		assert false
	} else {
		assert err.msg() == 'invalid/fixedStays'
	}
	assert radius_record(h)!.revision == rev
	assert !encode(json2.Any(radius_record(h)!.docs)).contains('radius.example')
	assert !encode(json2.Any(radius_record(h)!.docs)).contains(hdr.all_after(' '))
	t.set_owner(hdr, other.person, true, ctx)!
	t.set_radius(admin, 'tools', false, ctx)!
	t.set_owner(hdr, other.person, false, ctx)!
	if _ := t.set_radius(admin, 'tools', true, ctx) {
		assert false
	}
	assert !t.radius_status('tools', ctx)!.exists
	assert t.radius_status('models', ctx)!.exists
}

fn test_radius_restart_manual_deletion_and_retry() ! {
	ctx := context.background()
	h := radius_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	t.bind_make_policy([MakeRestriction{ kind: 'pi.radius.models', blocked: 'admin' }], ctx)!
	if _ := t.radius_access('https://radius.example', ctx) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyNoMake'
	}
	assert t.radius_status('tools', ctx)!.exists
	assert !t.radius_status('models', ctx)!.exists
	t.bind_make_policy([], ctx)!
	t.follow_radius(ctx)!
	manual := t.radius_status('models', ctx)!
	assert manual.exists
	radius_remove(t, manual.thing, ctx)!
	t.write_radius_switch('tools', false, ctx)!
	assert t.radius_status('tools', ctx)!.exists
	h.crash()!
	fresh := h.restart()!
	defer { fresh.close() or {} }
	new_store := fresh.things_store(ctx)!
	assert !new_store.radius_status('tools', ctx)!.usable
	new_store.radius_access('https://radius.example', ctx)!
	for name in ['tools', 'models'] {
		status := new_store.radius_status(name, ctx)!
		assert !status.on && !status.placed && !status.exists
	}
	new_store.set_radius(radius_owner(fresh, new_store, ctx)!, 'models', true, ctx)!
	assert new_store.radius_status('models', ctx)!.thing == manual.thing
	assert new_store.radius_status('models', ctx)!.exists
}

fn test_radius_fields_and_queued_authority() ! {
	mut bg := context.background()
	h := radius_fixture()!
	defer { h.close() or {} }
	r := h.policy_snapshots(bg)!
	if _ := r.check_locks(radius_account, '', [], bg) {
		assert false
	} else {
		assert err.msg() == 'unavailable/policyUnavailable'
	}
	t := h.things_store(bg)!
	hdr := radius_owner(h, t, bg)!
	seed := t.radius_status('tools', bg)!.account
	dir := t.service.directory or { return error('directory missing') }
	queued := RadiusIntent{ actor: t.people_identity(hdr)!, seed: seed, name: 'tools', from: true, to: false }
	prior_rows := radius_record(h)!
	dir.radius_boundary(prior_rows.docs, queued, bg)!
	radius_lock(t, r, 'tools', 'gate', bg)!
	if _ := dir.radius_boundary(prior_rows.docs, queued, bg) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyLocked'
	}
	assert !r.read(bg)!.effects_open('test.unregistered')
	assert !r.read(bg)!.effects_open(radius_account)
	r.check_locks(radius_account, seed, [PolicyChange{'tools', '{"b":2,"a":[1]}', '{"a":[1],"b":2}'}], bg)!
	diff := PolicyChange{'tools', 'true', 'false'}
	r.check_locks(radius_account, '', [diff], bg)!
	r.check_locks(radius_account, t.owner(bg)!.person, [diff], bg)!
	if _ := r.check_locks(radius_account, seed, [PolicyChange{'models', '1', '2'}, diff], bg) {
		assert false
	} else {
		assert err.msg() == 'forbidden/policyLocked'
	}
	entry := r.read(bg)!.gates[radius_account]
	t.step_policy_lock(entry, PolicyStep{ action: .bind, seed: seed, values: '{"tools":false}' }, bg)!
	r.check_locks(radius_account, seed, [diff], bg)!
	if _ := t.step_policy_lock(r.read(bg)!.gates[radius_account], PolicyStep{ action: .read, values: '{"tools":false}' }, bg) {
		assert false
	}
	assert !r.read(bg)!.effects_open(radius_account)
	cancelled, cancel := context.with_cancel(mut bg)
	cancel()
	if _ := r.check_locks(radius_account, seed, [], cancelled) {
		assert false
	}
	if _ := dir.radius_boundary(prior_rows.docs, queued, cancelled) {
		assert false
	}
	if _ := t.set_radius(hdr, 'tools', false, cancelled) {
		assert false
	}
	assert t.radius_status('tools', bg)!.on
}

fn radius_wait(t TestThings, name string, enabled bool, present bool, ctx context.Context) !RadiusStatus {
	for _ in 0 .. 240 {
		state := t.radius_status(name, ctx)!
		if state.exists == present && state.placed == present && state.on == enabled {
			return state
		}
		time.sleep(25 * time.millisecond)
	}
	return error('timed out waiting for Radius ' + name)
}

fn test_radius_follows_policy_and_archive_changes_after_reload() ! {
	ctx := context.background()
	h := test_server(Options{
		plugins: [
			people_plugin(PeopleConfig{ user: 'ann', radius: true })!,
			Plugin{ name: 'pi.radius' },
			Plugin{ name: 'pi.mcp' },
		]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	t.bind_make_policy([MakeRestriction{ kind: 'pi.radius.models', blocked: 'admin' }], ctx)!
	if _ := t.radius_access('https://radius.example', ctx) {
		assert false
	}
	assert t.radius_status('models', ctx)!.failure == 'forbidden/policyNoMake'
	t.bind_make_policy([], ctx)!
	models := radius_wait(t, 'models', true, true, ctx)!
	assert models.failure == ''
	assert t.radius_status('tools', ctx)!.url == 'https://radius.example/mcp'
	radius_remove(t, models.thing, ctx)!
	radius_wait(t, 'models', false, false, ctx)!
	t.write_radius_switch('models', true, ctx)!
	assert radius_wait(t, 'models', true, true, ctx)!.thing == models.thing
	radius_lock(t, r, 'models', 'locked', ctx)!
	area := radius_area(t, ctx)!
	radius_move(t, models.thing, t.pi, area, ctx)!
	t.call('removeWorkspace', '{"workspace":"' + area + '"}', ctx)!
	assert radius_wait(t, 'models', true, true, ctx)!.thing == models.thing
	another := radius_area(t, ctx)!
	radius_move(t, models.thing, t.pi, another, ctx)!
	t.call('setArchived', '{"parent":"pi","workspace":"' + another + '","archived":true}', ctx)!
	radius_lock(t, r, 'models', 'lockedOff', ctx)!
	t.call('setArchived', '{"parent":"pi","workspace":"' + another + '","archived":false}', ctx)!
	radius_wait(t, 'models', false, false, ctx)!
	h.reload_people(ctx)!
	if _ := t.radius_status('models', ctx) {
		assert false
	}
	fresh := h.things_store(ctx)!
	assert !fresh.radius_status('tools', ctx)!.usable
	assert !r.read(ctx)!.effects_open(radius_account)
	assert r.read(ctx)!.gates[radius_account].seed == models.account
	fresh.install_policy_locks([], ctx)!
	fresh.radius_access('https://new.example', ctx)!
	assert fresh.radius_status('tools', ctx)!.url == 'https://new.example/mcp'
	token := fresh.begin_request_restore(ctx)!
	if _ := fresh.radius_status('tools', ctx) {
		assert false
	}
	fresh.end_request_restore(token, ctx)!
	assert !fresh.radius_status('tools', ctx)!.usable
}

fn test_radius_source_is_reserved_and_plugin_approval_is_live() ! {
	ctx := context.background()
	mut approval := &RadiusApproval{ active: true }
	h := test_server(Options{
		plugins: [
			people_plugin(PeopleConfig{ user: 'ann', radius: true, hold_radius: true })!,
			Plugin{ name: 'pi.radius', approved: fn [approval] () bool { return approval.active } },
			Plugin{ name: 'pi.mcp' },
		]
	})!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	t.radius_access('https://radius.example', ctx)!
	if _ := t.bind_make_kind(MakeKind{ name: radius_account }, ctx) {
		assert false
	}
	if _ := t.bind_make_kind(MakeKind{ name: 'pi.radius.models' }, ctx) {
		assert false
	}
	if _ := t.install_policy_keeps([radius_targets[0]], ctx) {
		assert false
	}
	hdr := radius_owner(h, t, ctx)!
	for input in [
		ServerMake{ kind: 'pi.mcp.server', plugin: 'test.maker', workspace: t.pi, name: 'Other', key: 'pi.radius.mcp' },
		ServerMake{ kind: 'pi.mcp.server', plugin: 'test.maker', workspace: t.pi, name: 'Other', input: '{"source":"pi.radius"}' },
		ServerMake{ kind: 'pi.radius.models', plugin: 'test.maker', workspace: t.pi, name: 'Manual' },
	] {
		if _ := t.make_registered(input, ctx) {
			assert false
		} else {
			assert err.msg() == 'forbidden/sourceFixed'
		}
	}
	approval.active = false
	if _ := t.set_radius(hdr, 'tools', false, ctx) {
		assert false
	}
	if _ := t.radius_status('tools', ctx) {
		assert false
	}
	t.radius_access('', ctx) or { assert err.msg() == unavailable }
	approval.active = true
	assert t.radius_status('tools', ctx)!.on
	assert !t.radius_status('tools', ctx)!.usable
}

@[heap]
struct RadiusApproval {
mut:
	active bool
}

fn test_radius_switch_latency() ! {
	if os.getenv('HASHISH_RADIUS_BENCH') != '1' { return }
	ctx := context.background()
	h := radius_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	hdr := radius_owner(h, t, ctx)!
	t.radius_access('https://radius.example', ctx)!
	initial := t.radius_status('tools', ctx)!
	mut switches := []i64{}
	mut reads := []i64{}
	for i in 0 .. 54 {
		mut watch := time.new_stopwatch()
		t.set_radius(hdr, 'tools', i % 2 == 1, ctx)!
		written := watch.elapsed().nanoseconds()
		watch.restart()
		status := t.radius_status('tools', ctx)!
		read := watch.elapsed().nanoseconds()
		assert status.on == (i % 2 == 1) && status.on == status.exists && status.thing == initial.thing
		if i >= 4 {
			switches << written
			reads << read
		}
	}
	for operation, values in {
		'switch': switches
		'status': reads
	} {
		samples := values.sorted()
		println('Radius ' + operation + ' ' + json2.encode({
			'samples': i64(samples.len)
			'p50Ns':   samples[24]
			'p95Ns':   samples[47]
			'maxNs':   samples.last()
		}))
	}
}
