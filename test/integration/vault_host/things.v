module main

import crypto.sha256
import hashish.internal.keystore
import hashish.internal.roomsecrets
import hashish.testing

fn record_grant(_ string, _ string) i64 { return 1 }

// Drive a real record store and native keychain from the same isolated
// server. No synthetic secrets are copied into a worker or its logs.
fn linked_fixture() !string {
	h := testing.test_server(testing.Options{
		plugins: [testing.Plugin{ name: 'pi.things' }, testing.Plugin{ name: 'pi.secrets' },
			testing.Plugin{ name: 'demo.app' }]
	})!
	defer { h.close() or {} }
	v := h.thing_secrets(record_grant)!
	a := v.initialize()!
	scope := roomsecrets.scope_for('pi.things.fixture', 'sha256:' + sha256.hexhash('pi.secrets'))!
	custody := keystore.system_vault(h.runtime.dirs.data, scope)!
	fp := custody.provision(a.primary)!
	mut cleanup := true
	defer { if cleanup { custody.retire(a.primary, fp) or {} } }
	records := h.thing_jobs()!.records()!
	if _ := v.put('workspace', [u8(1)]) { return error('Missing item accepted') }
	records.set_phase('app', .making)!
	token := v.put('app', [u8(21)])!
	records.set_phase('app', .live)!
	key := testing.ThingRecord{'pi.secrets', 'app', token}
	if !records.is_bound(key)! { return error('Commit failed') }
	other := v.put('app', [u8(34)])!
	v.keep_only('app', [token])!
	if records.is_bound(testing.ThingRecord{'pi.secrets', 'app', other})! {
		return error('Reference retained')
	}
	// Lose the removal reply between the Chord and vault commits.
	records.set_phase('gone', .live)!
	removed := v.put('gone', [u8(5)])!
	records.remove(testing.ThingRecord{'pi.secrets', 'gone', removed})!
	v.with_secret('gone', removed, fn (_ []u8) ! { panic('Detached record read') }) or {
		if err.msg() != 'pi.secrets.access-denied' { return error('Wrong refusal') }
	}
	h.crash()!
	next := h.restart()!
	defer { next.close() or {} }
	current := next.thing_secrets(record_grant)!
	if current.saved_things()! != ['app'] { return error('Unexpected inventory') }
	current.with_secret('app', token, fn (bytes []u8) ! {
		if bytes != [u8(21)] { return error('Unexpected data') }
	})!
	jobs := next.thing_jobs()!
	store := jobs.records()!
	deleted := testing.thing_hook('service', fn [store, key] (task testing.ThingTask) ! {
		if !store.is_bound(key)! { return error('Premature cleanup') }
		store.set_phase(task.thing, .absent)!
	})!
	jobs.reload('demo.app', 0, fn [deleted] () ![]testing.ThingHook { return [deleted] })!
	jobs.retire('demo.app', 'service', 'app')!
	if !jobs.step()! || jobs.step()! { return error('Retirement did not wait') }
	handler := testing.secret_cleanup(current)
	jobs.reload('pi.secrets', 0, fn [handler] () ![]testing.ThingHook { return [handler] })!
	for _ in 0 .. 4 {
		if !jobs.step()! { break }
	}
	if jobs.runs()! != 0 || store.is_bound(key)! || current.saved_things()!.len != 0 {
		return error('Retirement failed')
	}
	custody.retire(a.primary, fp)!
	cleanup = false
	return 'ok'
}
