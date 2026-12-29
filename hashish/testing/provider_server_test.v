module testing

import json2
import os
import sync
import time

struct ReferenceAuthorization {
	configured bool
	action     string
	outcome    string
	resolved   int
}

struct ReferencePatch {
	retention string
	warm      bool
	keep      string
	heat      string
	next      CacheSettings
}

struct ProviderReference {
	revision string
	profiles []json2.Any
	checks   []ReferenceAuthorization
	patches  []ReferencePatch
}

fn provider_reference() !ProviderReference {
	data := $embed_file('@VMODROOT/hashish/testing/testdata/pi-provider-server.json').to_string()
	ref := json2.decode[ProviderReference](data, strict: true)!
	assert ref.revision == '24110871cb139a4a4cfb77fcec32cc6ceb147708'
	assert ref.profiles.len == 3 && ref.checks.len == 14 && ref.patches.len == 36
	return ref
}

@[heap]
struct ProbeAccount {
	configured bool
	action     string
	gate       &sync.Mutex = sync.new_mutex()
mut:
	epoch    string = 'one'
	revision string = 'v1'
	enabled  bool = true
	opened   int
	closed   int
	resolved int
}

fn (a &ProbeAccount) grant(actor Actor) ProviderGrant {
	a.gate.lock()
	defer { a.gate.unlock() }
	if actor.id != 'review' { return ProviderGrant{} }
	return ProviderGrant{revision: a.epoch, read: true, use_key: true}
}

fn (a &ProbeAccount) binding(id string) !ProviderBinding {
	a.gate.lock()
	defer { a.gate.unlock() }
	return ProviderBinding{
		scope:      if a.action == 'route' && a.resolved > 0 { 'other' } else { 'route' }
		configured: a.configured || (a.action == 'configure' && a.resolved > 0)
		offered:    a.enabled && id == 'fast'
		revision:   a.revision
	}
}

fn (mut a ProbeAccount) answer(request ModelRequest) !AuthFields {
	return authorize_model(request, fn [a] (id string) !ProviderBinding {
		return a.binding(id)!
	}, fn [mut a] (_ ModelRequest) !AuthFields {
		a.gate.lock()
		defer { a.gate.unlock() }
		a.resolved++
		match a.action {
			'changed' { a.revision = 'v2' }
			'removed' { a.enabled = false }
			'regrant' { a.epoch = 'two' }
			'revoked' { a.epoch = '' }
			'failed' { return error('private provider details') }
			'empty-key' { return AuthFields{} }
			else {}
		}
		return AuthFields{ headers: true }
	})!
}

fn (mut a ProbeAccount) deployment() ProviderDeployment {
	return ProviderDeployment{
		address: ProviderAddress{'billing', 'account'}
		grant:   fn [a] (actor Actor) ProviderGrant { return a.grant(actor) }
		open:    fn [mut a] (actor Actor) !ProviderHandle {
			a.gate.lock()
			a.opened++
			a.gate.unlock()
			auth := fn [mut a] (request ModelRequest) !AuthFields { return a.answer(request)! }
			return ProviderHandle{
				observe:   fn (_ Observation) !ProviderState { return ProviderState{status:'signedIn'} }
				authorize: if actor.kind == 'worker' || a.action == 'overgrant' { auth } else { none }
				release:   fn [mut a] () ! {
					a.gate.lock()
					a.closed++
					a.gate.unlock()
				}
			}
		}
	}
}

fn test_provider_requests_compare_after_real_binary_holds() ! {
	ref := provider_reference()!
	extra := [
		ReferenceAuthorization{false,'configure','needs-model',1},
		ReferenceAuthorization{true,'route','unavailable',1},
		ReferenceAuthorization{true,'regrant','unavailable',1},
		ReferenceAuthorization{true,'revoked','unavailable',1},
		ReferenceAuthorization{true,'failed','unavailable',1},
		ReferenceAuthorization{true,'empty-key','unavailable',1},
	]
	mut checks := ref.checks.clone()
	checks << extra
	for check in checks {
		mut account := &ProbeAccount{configured: check.configured, action: check.action}
		deployment := account.deployment()
		host := test_server(Options{})!
		site := host.loopback(ListenerOptions{objects:[deployment.object()!]})!
		handle := site.provider_handle(deployment.address,'worker','review')!
		auth := handle.authorize or { return error('Missing method') }
		request := match check.action {
			'empty', 'configure' { ModelRequest{} }
			'model' { ModelRequest{model:'fast'} }
			'revision' { ModelRequest{revision:'v1'} }
			'stale' { ModelRequest{'fast','old'} }
			else { ModelRequest{'fast','v1'} }
		}
		mut outcome := 'ok'
		fields := auth(request) or {
			if err is Refusal {
				outcome = match err.kind {
					.needs_model { 'needs-model' }
					.invalid_request { 'invalid' }
					.stale { 'stale' }
					.not_offered { 'not-offered' }
					else { 'unexpected' }
				}
			} else {
				assert err.msg() == unavailable
				outcome = 'unavailable'
			}
			AuthFields{}
		}
		handle.release()!
		host.close()!
		assert outcome == check.outcome, check.action
		assert fields.headers == (outcome == 'ok')
		assert account.resolved == check.resolved
		assert account.opened == 1 && account.closed == 1
	}
	println('Matched 14 Pi authorization outcomes and 6 additional credential and grant changes over Chord.')
}

fn test_partial_request_cannot_invoke_an_unchecked_resolver() ! {
	handle := ProviderHandle{
		observe: fn (_ Observation) !ProviderState { return ProviderState{} }
		authorize: fn (_ ModelRequest) !AuthFields { return AuthFields{api_key: true} }
	}
	for body in [{'model': json2.Any('fast')}, {'revision': json2.Any('v1')}] {
		assert handle.provider_invoke(1, body)!.str() == 'invalid_request'
	}
}

fn test_provider_held_calls_are_bounded_by_server_authority() ! {
	mut a := &ProbeAccount{}
	d := a.deployment()
	host := test_server(Options{})!
	site := host.loopback(ListenerOptions{objects:[d.object()!]})!
	reader := site.client('person','review')!
	agent := site.client('worker','review')!
	for bad in [json2.Any({'workspace':json2.Any('other'),'provider':'account'}),
		json2.Any({'workspace':json2.Any('billing'),'provider':'missing'}),
		json2.Any({'workspace':json2.Any('billing'),'provider':'account','actor':'maker'})] {
		if _ := reader.hold(provider_object_name,2,provider_fingerprint(),bad) { assert false }
	}
	person := reader.hold(provider_object_name,2,provider_fingerprint(),d.address.params())!
	worker := agent.hold(provider_object_name,2,provider_fingerprint(),d.address.params())!
	assert person.permissions == [0]
	assert worker.permissions == [0,1]
	for action in 1 .. 5 {
		if _ := person.call(action, map[string]json2.Any{}) { assert false }
		if action > 1 {
			if _ := worker.call(action, json2.null) { assert false }
		}
	}
	for raw in [json2.Any({'model':json2.Any('fast'),'revision':'v1','headers':'payload'}),
		json2.Any({'model':json2.Any(false)}), json2.Any({'revision':json2.Any('')}),
		json2.Any({'model':json2.Any('bad\nid')}), json2.Any({'revision':json2.Any('a'.repeat(65))}),
		json2.Any(json2.null)] {
		if _ := worker.call(1,raw) { assert false }
	}
	assert worker.call(0,'current')!.as_map()['status']!.str() == 'signedIn'
	person.release()!
	worker.release()!
	if _ := worker.call(1,map[string]json2.Any{}) { assert false }
	reader.close()
	agent.close()
	host.close()!
	assert a.opened == 2 && a.closed == 2 && a.resolved == 0
}

fn test_provider_rejects_wrong_role_and_dead_connection() ! {
	mut a := &ProbeAccount{action:'overgrant'}
	d := a.deployment()
	host := test_server(Options{})!
	site := host.loopback(ListenerOptions{objects:[d.object()!]})!
	if _ := site.provider_handle(d.address,'person','review') { assert false }
	host.close()!
	assert a.opened == 1 && a.closed == 1
	p := ModelProviderUnderTest{hold:fn [site,d] (_ ProviderRole) !ProviderHandle {
		return site.provider_handle(d.address,'person','other')!
	}}
	if _ := p.outsider_held() { assert false } else { assert err is ProviderLinkError }
}

fn test_provider_cache_changes_against_pi() ! {
	ref := provider_reference()!
	mut samples := []i64{}
	rounds := if os.getenv('HASHISH_TEST_PROVIDER_BENCH') == '1' { 33 } else { 1 }
	for round in 0 .. rounds {
		timer := time.new_stopwatch()
		for row in ref.patches {
			mut fields := map[string]json2.Any{}
			if row.keep != '' { fields['retention'] = row.keep }
			if row.heat != '' { fields['warm'] = row.heat == 'yes' }
			patch := provider_patch(fields)!
			prior := CacheSettings{row.retention,row.warm}
			assert prior.changed(patch)! == row.next
		}
		if round >= 3 { samples << timer.elapsed().nanoseconds() }
	}
	for invalid in [json2.Any({'warm':json2.Any('false')}),json2.Any({'retention':json2.Any('bad')}),
		json2.Any({'extra':json2.Any(true)}),json2.Any(json2.null)] {
		if _ := provider_patch(invalid) { assert false }
	}
	if _ := default_cache.changed(CachePatch{retention:'none'}) { assert false }
	if samples.len > 0 { println(json2.encode({'provider_patches_ns':samples})) }
}
