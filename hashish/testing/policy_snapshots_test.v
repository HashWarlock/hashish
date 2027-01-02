module testing

import context
import hashish.internal.chord
import hashish.internal.model { encode }
import json2
import time

const policy_board = 'test.board'

struct PolicyReplay {
	revision string
	path     string
	cases    []string
	steps    []PolicyObservation
}

struct PolicyObservation {
	action  string
	by      string
	state   string
	seed    string
	fields  map[string]string
	why     string
	changed bool
	taken   bool
	kinds   []string
	things  []string
	access  []string
}

fn policy_fixture() !Host {
	return test_server(Options{
		plugins: [people_plugin(PeopleConfig{
			user: 'ann'
			now:  fn () i64 {
				return 1000
			}
		})!]
	})
}

fn policy_item(t TestThings, ctx context.Context) !string {
	return thing_json(t.call('make', '{"kind":"test.board","workspace":"pi","name":"Board","input":{},"by":{"kind":"plugin","plugin":"test.maker"}}', ctx)!)!.str()
}

fn board_request(by string) PolicyRequest {
	return PolicyRequest{policy_board, by, ['on', 'notes'], ['write']}
}

fn current_policy(r PolicySnapshots, ctx context.Context) !PolicyLock {
	v := r.read(ctx)!
	if p := v.gates[policy_board] { return p }
	if p := v.locked[policy_board] { return p }
	if p := v.released[policy_board] { return p }
	return PolicyLock{}
}

fn test_pi_policy_snapshots_on_chord() ! {
	raw := $embed_file('@VMODROOT/hashish/testing/testdata/pi-policy-locks.json').to_string()
	trace := json2.decode[PolicyReplay](raw, strict: true)!
	assert trace.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert trace.path == 'test/things/policy-locks.test.ts'
	assert trace.cases.len == 9 && trace.steps.len == 27
	ctx := context.background()
	h := policy_fixture()!
	defer { h.close() or {} }
	r := h.policy_snapshots(ctx)!
	assert !r.read(ctx)!.installed
	t := h.things_store(ctx)!
	seed := policy_item(t, ctx)!
	mut generation := 1
	mut previous := PolicyLock{}
	for i, step in trace.steps {
		mut effect := PolicyEffect{}
		match step.action {
			'install' {
				t.install_policy_locks([board_request(step.by)], ctx)!
				generation++
			}
			'seed' {
				effect = t.step_policy_lock(previous, PolicyStep{ action: .seed, seed: seed }, ctx)!
			}
			'bind', 'retry' {
				values := if step.action == 'retry' { '{"on":true}' } else { '{"on":false}' }
				effect = t.step_policy_lock(previous, PolicyStep{ action: .bind, seed: seed, values: values }, ctx)!
			}
			'mismatch', 'late', 'match' {
				effect = t.step_policy_lock(previous, PolicyStep{ action: .read, values: '{"on":true,"notes":false}' }, ctx)!
			}
			'restore' {
				token := t.begin_request_restore(ctx)!
				t.end_request_restore(token, ctx)!
			}
			'remove' {
				t.install_policy_locks([], ctx)!
				generation++
			}
			else {
				assert false, step.action
			}
		}
		now := r.read(ctx)!
		assert now.installed && now.generation == generation
		assert now.gates.len + now.locked.len <= 1
		actual := current_policy(r, ctx)!
		if step.action in ['install', 'restore', 'remove'] { effect = previous.changes(actual) }
		if step.action == 'restore' {
			assert previous.serial != actual.serial
			assert !t.step_policy_lock(previous, PolicyStep{ action: .fail, why: 'late' }, ctx)!.changed
		}
		assert effect.changed == step.changed && effect.taken == step.taken, i.str()
		assert effect.kinds == step.kinds && effect.access == step.access
		assert effect.things.map(if it == seed { 'seed-1' } else { it }) == step.things
		if step.state == 'released' {
			assert now.gates.len == 0 && now.locked.len == 0
		} else {
			assert actual.state == step.state && actual.by == step.by && actual.why == step.why
			assert actual.seed == if step.seed == '' { '' } else { seed }
			assert actual.fields == step.fields
		}
		previous = actual
	}
	println('PASS 27 pinned Pi lock transitions for pi, admin and organization on Chord')
}

fn test_policy_snapshot_deadlines_retries_and_disconnected_reads() ! {
	ctx := context.background()
	h := policy_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	seed := policy_item(t, ctx)!
	rule := board_request('pi')
	t.install_policy_locks([rule], ctx)!
	first := current_policy(r, ctx)!
	assert first.since == 1000
	t.install_policy_locks([rule], ctx)!
	assert current_policy(r, ctx)! == first
	t.step_policy_lock(first, PolicyStep{ action: .expire, why: 'timeout' }, ctx)!
	released := current_policy(r, ctx)!
	assert released.state == 'released'
	bind := PolicyStep{ action: .bind, seed: seed, values: '{"on":{"b":true,"a":null}}' }
	t.step_policy_lock(released, bind, ctx)!
	second := current_policy(r, ctx)!
	assert second.attempt != first.attempt && second.since == first.since
	assert !t.step_policy_lock(first, bind, ctx)!.changed
	assert !t.step_policy_lock(first, PolicyStep{ action: .expire, why: 'late' }, ctx)!.changed
	assert !t.step_policy_lock(second, bind, ctx)!.changed
	reading := PolicyStep{ action: .read, values: '{"on":{"a":null,"b":true},"notes":null}' }
	assert !t.step_policy_lock(first, reading, ctx)!.taken
	assert current_policy(r, ctx)! == second
	assert t.step_policy_lock(second, reading, ctx)!.changed
	held_now := current_policy(r, ctx)!
	assert held_now.state == 'locked' && held_now.fields['notes'] == 'null'
	assert first.fields['on'] == '' && first.fields['notes'] == ''
	assert !t.step_policy_lock(second, PolicyStep{ action: .fail, why: 'late' }, ctx)!.changed
	records := chord.read(h.runtime.dirs.state, record_scope, directory_object)!
	text := encode(records.docs[policy_locks_key] or { return error('missing lock declarations') })
	assert !text.contains(held_now.serial) && !text.contains('true') && !text.contains('null')
	h.reload_people(ctx)!
	assert !r.read(ctx)!.installed
	if _ := t.step_policy_lock(held_now, bind, ctx) {
		assert false
	}
	rebound := h.things_store(ctx)!
	again := current_policy(r, ctx)!
	assert again.state == 'applying' && again.registration != held_now.registration
	assert again.fields['on'] == '' && again.seed == ''
	assert !rebound.step_policy_lock(held_now, bind, ctx)!.changed
	h.crash()!
	new_host := h.restart()!
	defer { new_host.close() or {} }
	if _ := r.read(ctx) {
		assert false
	}
	new_host.things_store(ctx)!
	fresh := new_host.policy_snapshots(ctx)!
	assert fresh.read(ctx)!.generation == 2
	assert current_policy(fresh, ctx)!.state == 'applying'
}

fn test_policy_menu_item_visibility_and_untrusted_inputs() ! {
	ctx := context.background()
	h := policy_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	seed := policy_item(t, ctx)!
	other := policy_item(t, ctx)!
	header := 'Bearer ' + h.token('person', t.owner(ctx)!.person)!
	owner := h.hold_workspace(header, 'pi', ctx)!
	menu := owner.creation_menu(ctx)!
	items := t.watch_items(header, 'pi', ItemFilter{ kind: policy_board }, ctx)!
	defer { items.close() }
	assert items.read(ctx)!.rows.len == 2 && policy_board in menu.read(ctx)!.kinds
	rule := board_request('organization')
	t.install_policy_locks([rule], ctx)!
	assert items.read(ctx)!.rows.len == 0 && policy_board !in menu.read(ctx)!.kinds
	if _ := t.step_policy_lock(current_policy(r, ctx)!, PolicyStep{ action: .seed, seed: t.owner(ctx)!.person }, ctx) {
		assert false
	}
	if _ := owner.make_through(policy_board, 'Disallowed', '{}', ctx) {
		assert false
	}
	old := current_policy(r, ctx)!
	for rejected in [[rule, rule], [PolicyRequest{ ...rule, fields: ['on', 'on'] }],
		[PolicyRequest{ ...rule, kind: 'test.area' }], [PolicyRequest{ ...rule, by: 'guest' }],
		[PolicyRequest{ ...rule, withholds: [''] }]] {
		if _ := t.install_policy_locks(rejected, ctx) {
			assert false
		}
	}
	for bad in [
		PolicyStep{ action: .bind, seed: seed, values: '{"on":true,"on":false}' },
		PolicyStep{ action: .fail, why: 'unsafe reason' },
		PolicyStep{ action: .seed, seed: '' },
	] {
		if _ := t.step_policy_lock(old, bad, ctx) {
			assert false
		}
	}
	assert current_policy(r, ctx)! == old
	t.step_policy_lock(old, PolicyStep{ action: .seed, seed: seed }, ctx)!
	staged := current_policy(r, ctx)!
	assert !t.step_policy_lock(staged, PolicyStep{ action: .seed, seed: other }, ctx)!.changed
	turn := PeopleView{ locks: r.read(ctx)!.gates }
	ticks, _ := turn.policy_ticks(policy_board, 3, false)
	assert 'write' in ticks
	assert turn.lock_block(policy_board, seed) == 'applying'
	assert turn.lock_block(policy_board, other) == 'locked'
	t.step_policy_lock(staged, PolicyStep{ action: .read, values: '{"notes":true}' }, ctx)!
	list := items.read(ctx)!
	assert list.rows.len == 1 && list.rows[0].thing == seed
	assert 'read' in list.rows[0].ticks && 'write' !in list.rows[0].ticks
	t.board_kinds(false, ctx)!
	assert r.read(ctx)!.locked.len == 0
	t.board_kinds(true, ctx)!
	assert current_policy(r, ctx)!.registration != staged.registration
	assert items.read(ctx)!.rows.len == 0
	t.install_policy_locks([], ctx)!
	assert policy_board in menu.read(ctx)!.kinds
	assert items.read(ctx)!.rows.len == 2
}

fn wait_policy_once(r PolicySnapshots, opened chan bool, ctx context.Context) bool {
	answer := r.until(fn [opened] (v PolicyNow) bool {
		select {
			opened <- true {
			}
			else {
			}
		}
		return v.generation >= 2
	}, ctx) or { return false }
	return answer.generation == 2
}

fn test_registry_generation_cancellation_and_host_shutdown() ! {
	mut bg := context.background()
	ctx, finish := context.with_timeout(mut bg, 10 * time.second)
	defer { finish() }
	h := policy_fixture()!
	defer { h.close() or {} }
	r := h.policy_snapshots(ctx)!
	started := chan bool{cap: 1}
	one := spawn wait_policy_once(r, started, ctx)
	_ := <-started
	t := h.things_store(ctx)!
	_ := <-started
	t.bind_make_policy([MakeRestriction{ kind: policy_board, blocked: 'organization' }], ctx)!
	reached := one.wait()
	assert reached
	assert r.read(ctx)!.limits[policy_board].blocked == 'organization'
	urls := '{"kinds":{"test.board":{"allow":[{"url":"https://example.org/plan"}]}}}'
	t.install_make_urls(urls, ctx)!
	t.install_make_urls(urls, ctx)!
	assert r.read(ctx)!.generation == 3
	assert r.read(ctx)!.urls[policy_board].contains('example.org')
	h.reload_people(ctx)!
	end := chan bool{cap: 2}
	cancel_ctx, cancel := context.with_cancel(mut bg)
	w := spawn wait_policy_once(r, end, cancel_ctx)
	_ := <-end
	cancel()
	passed := w.wait()
	assert !passed
	stopping := spawn wait_policy_once(r, end, ctx)
	_ := <-end
	h.stop()!
	resumed := stopping.wait()
	assert !resumed
	if _ := r.read(ctx) {
		assert false
	}
}

fn test_binding_does_not_restart_the_timer_and_stale_reads_cannot_settle() ! {
	ctx := context.background()
	h := policy_fixture()!
	defer { h.close() or {} }
	t := h.things_store(ctx)!
	r := h.policy_snapshots(ctx)!
	seed := policy_item(t, ctx)!
	t.install_policy_locks([board_request('admin')], ctx)!
	first := current_policy(r, ctx)!
	t.step_policy_lock(first, PolicyStep{ action: .bind, seed: seed, values: '{"on":true}' }, ctx)!
	second := current_policy(r, ctx)!
	assert first.attempt == second.attempt && first.binding != second.binding
	assert !t.step_policy_lock(first, PolicyStep{ action: .read, values: '{"on":true}' }, ctx)!.taken
	assert t.step_policy_lock(first, PolicyStep{ action: .expire, why: 'timeout' }, ctx)!.changed
	blocked := current_policy(r, ctx)!
	assert blocked.state == 'heldClosed' && blocked.why == 'timeout'
	assert !t.step_policy_lock(blocked, PolicyStep{ action: .fail, why: 'timeout' }, ctx)!.changed
	assert blocked.fields['on'] == 'true' && first.fields['on'] == ''
	assert !t.step_policy_lock(second, PolicyStep{ action: .read, values: '{"on":true}' }, ctx)!.taken
	t.step_policy_lock(blocked, PolicyStep{ action: .bind, seed: seed }, ctx)!
	last := current_policy(r, ctx)!
	assert last.attempt != first.attempt && last.fields['on'] == ''
	assert !t.step_policy_lock(first, PolicyStep{ action: .expire, why: 'timeout' }, ctx)!.changed
	assert current_policy(r, ctx)! == last
}
