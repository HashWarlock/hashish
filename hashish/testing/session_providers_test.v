module testing

import hashish.internal.contracts
import json2
import time

struct CatalogInput {
	provider string
	depth int
	name string
	enabled bool
	face bool
	brand string
	models []ModelRow
	ready bool
	failed bool
}

struct CatalogFrame {
	step string
	inputs []CatalogInput
	complete bool
	expected []SessionProviderRow
	offered []string
}

struct CatalogAdmission {
	caller string
	agents string
	visible bool
	present bool
	role string
}

struct PinnedProviders {
	revision string
	trace []CatalogFrame
	grants []CatalogAdmission
}

fn no_session_handle(_ Actor) !ProviderHandle {
	assert false, 'reading a catalog must not open credentials'
	return error(unavailable)
}

struct CatalogFixture {
mut:
	frame CatalogFrame
	feeds map[string]ProviderRows
	session string
}

fn (f &CatalogFixture) accounts(actor Actor) ![]SessionProvider {
	assert actor.kind == 'worker' && actor.id == f.session && actor.sign_in == ''
	mut entries := []SessionProvider{}
	for input in f.frame.inputs {
		feed := f.feeds[input.provider] or { return error(unavailable) }
		deployment := ProviderDeployment{
			address: ProviderAddress{'billing', input.provider}
			models: if input.ready { ?ProviderRows(feed) } else { none }
			grant: fn [input, actor] (requested Actor) ProviderGrant {
				assert requested == actor
				return ProviderGrant{revision: 'first', read: true, use_key: input.enabled}
			}
			open: no_session_handle
		}
		entries << SessionProvider{deployment, input.depth, input.name, input.brand, input.face, input.failed}
	}
	return entries
}

fn test_session_provider_holding_matches_pi() ! {
	pin := json2.decode[PinnedProviders]($embed_file('testdata/pi-session-providers.json').to_string(),
		strict: true
	)!
	assert pin.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert pin.trace.len == 27 && pin.grants.len == 32
	for entry in pin.grants {
		role := contracts.session_provider_role(entry.caller == 'server', entry.agents == 'own',
			entry.caller == 'worker', entry.visible, entry.present)
		assert ['none','reader','worker'][role] == entry.role
		assert !contracts.session_provider_dispatch(role, true, true, true, true)
			|| entry.role == 'worker'
	}
	mut f := &CatalogFixture{}
	for input in pin.trace[0].inputs { f.feeds[input.provider] = provider_rows([]ModelRow{})! }
	defer { for _, feed in f.feeds { feed.close() or {} } }
	policy := SessionProviders{
		sources: fn [f] (actor Actor) ![]SessionProvider { return f.accounts(actor)! }
		access: fn [f] (actor Actor, session string) bool {
			return actor.kind == 'person' && actor.id == 'ann' && session == f.session
		}
	}
	s := test_server(Options{providers: policy, plugins: [test_model_provider()]})!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{})!
	f.session = h.session
	owner := 'Bearer ' + s.token('worker', h.session)!
	reader := 'Bearer ' + s.token('person', 'ann')!
	for denied in ['Bearer bad', 'Bearer ' + s.token('worker','wrong')!, 'Bearer ' + s.token('person','bob')!] {
		if _ := s.read_session_models(h, denied) { assert false }
	}
	mut clock := time.new_stopwatch()
	for frame in pin.trace {
		f.frame = frame
		for input in frame.inputs {
			feed := f.feeds[input.provider] or { return error(unavailable) }
			if input.failed { feed.fail()! } else { feed.publish(input.models)! }
		}
		view := h.session_models()!
		assert view.complete == frame.complete, frame.step
		assert view.rows == frame.expected, frame.step
		assert s.read_session_models(h, reader)! == view
		assert s.read_session_models(h, owner)! == view
		mut offered := []string{}
		for id in ['model', 'shared', 'another', 'missing'] {
			for row in view.rows {
				if row.provider == id && row.models.any(it.model == 'faux-1') { offered << id }
			}
		}
		assert offered == frame.offered
	}
	println('Session providers | 27 Pi snapshots with three readers and 32 admissions in ${clock.elapsed().microseconds()} us')
	h.close()!
	if _ := s.read_session_models(h, reader) { assert false }
}

struct CatalogControl {
mut:
	enabled bool = true
	revision int = 1
	visible bool = true
	deny_during_read bool
	replace_during_read bool
	calls int
	changes int
	duplicate bool
}

fn live_account(feed ProviderRows, id string, mut controls CatalogControl) SessionProvider {
	d := ProviderDeployment{
		address: ProviderAddress{'billing', id}
		models: feed
		open: no_session_handle
		grant: fn [id, mut controls] (actor Actor) ProviderGrant {
			assert actor.kind == 'worker'
			if id != 'model' { return ProviderGrant{revision: 'other', use_key: true} }
			controls.calls++
			if controls.deny_during_read { controls.visible = false }
			if controls.replace_during_read && controls.calls == 4 {
				controls.revision++
				controls.changes++
			}
			return ProviderGrant{revision: controls.revision.str(), read: true, use_key: controls.enabled}
		}
	}
	return SessionProvider{deployment: d, brand: 'Faux'}
}

fn test_session_provider_dispatch_uses_the_same_grant_until_commit() ! {
	mut controls := &CatalogControl{}
	rows := [ModelRow{model: 'faux-1', name:'Chat'}]
	feed := provider_rows(rows)!
	fallback := provider_rows(rows)!
	defer {
		feed.close() or {}
		fallback.close() or {}
	}
	one := live_account(feed, 'model', mut controls)
	two := live_account(fallback, 'backup', mut controls)
	policy := SessionProviders{
		sources: fn [one,two,mut controls] (_ Actor) ![]SessionProvider {
			if controls.duplicate { return [one,one] }
			return [one,two]
		}
		access: fn [mut controls] (actor Actor, _ string) bool {
			return actor.kind == 'person' && controls.visible
		}
	}
	s := test_server(Options{plugins: [test_model_provider()], providers: policy})!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{})!
	defer { h.close() or {} }
	reader := 'Bearer ' + s.token('person', 'ann')!
	controls.deny_during_read = true
	if _ := s.read_session_models(h, reader) { assert false }
	controls.deny_during_read = false
	controls.duplicate = true
	if _ := h.session_models() { assert false }
	controls.duplicate = false
	h.respond(['Approved'])!
	h.submit('review', 'Check')!
	feed.fail()!
	assert h.session_models()!.rows.map(it.provider) == ['backup']
	if _ := h.step() { assert false }
	feed.publish([]ModelRow{})!
	assert h.session_models()!.rows.len == 2
	if _ := h.step() { assert false }
	feed.publish(rows)!
	controls.enabled = false
	if _ := h.step() { assert false }
	if _ := h.submit('other', 'Another review') { assert false }
	assert h.session_models()!.rows.map(it.provider) == ['backup']
	h.restart()!
	controls.enabled = true
	controls.revision++
	controls.calls = 0
	controls.replace_during_read = true
	if _ := h.step() { assert false }
	assert controls.changes == 1
	controls.replace_during_read = false
	assert h.settle('review')! == 'Approved'
	h.respond(['Restored'])!
	assert h.ask('Check again')! == 'Restored'
	println('Dispatch | no fallback on failure, empty rows or revocation. Pending work recovered after restart and regrant.')
}

fn test_session_provider_rotation_after_execution_does_not_commit_and_parallel_checks_serialize() ! {
	mut controls := &CatalogControl{}
	feed := provider_rows([ModelRow{model: 'faux-1', name: 'Chat'}])!
	defer { feed.close() or {} }
	account := live_account(feed, 'model', mut controls)
	policy := SessionProviders{
		sources: fn [account] (_ Actor) ![]SessionProvider { return [account] }
	}
	calls := chan string{cap: 8}
	rotate := Tool{
		name: 'inspect'
		replay_safe: true
		sequential: true
		accept: fn (_ json2.Any) bool { return true }
		execute: fn [calls, mut controls] (id string, _ json2.Any) !json2.Any {
			if calls.len == 0 { controls.revision++ }
			calls <- id
			return {'text': json2.Any('Checked')}
		}
	}
	parallel := Tool{
		name: 'read'
		replay_safe: true
		accept: fn (_ json2.Any) bool { return true }
		execute: fn [calls] (id string, _ json2.Any) !json2.Any {
			calls <- id
			return {'text': json2.Any('Read')}
		}
	}
	s := test_server(Options{plugins: [test_model_provider(), Plugin{name: 'review', tools: [rotate, parallel]}],
		providers: policy})!
	defer { s.close() or {} }
	h := test_harness(s, HarnessOptions{plugins: ['review']})!
	defer { h.close() or {} }
	args := json2.Any(map[string]json2.Any{})
	h.respond([call_answer('inspect', args)!, 'Complete'])!
	h.submit('audit', 'Review')!
	h.step()!
	before := json2.encode(h.view()!)
	if _ := h.step() { assert false }
	assert calls.len == 1
	assert json2.encode(h.view()!) == before
	h.restart()!
	assert h.settle('audit')! == 'Complete'
	assert calls.len == 2
	first := <-calls
	second := <-calls
	assert first == second && first != ''
	pair := calls_answer([Call{'read', args}, Call{'read', args}])!
	h.respond([pair, 'Pair'])!
	assert h.ask('Compare')! == 'Pair'
	assert calls.len == 2
	println('Publication | rejected changed grant after execution, replayed the same safe call ID, joined parallel tools')
}
