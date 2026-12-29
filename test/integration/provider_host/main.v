module main

// The authenticated browser/worker test clients see only provider info,
// capabilities and credential presence. No request goes to a vendor.
import crypto.sha256
import crypto.subtle
import hashish.internal.keystore
import hashish.testing
import json2
import os
import rand
import sync
import time

const clients = testing.ProviderClients{'ann', 'bob', 'review', 'carl'}

@[heap]
struct Counts {
mut:
	started   int
	cleaned   int
	opened    int
	released  int
	resolved  int
	refreshed int
}

@[heap]
struct Account {
	name       string
	bound      bool
	vault      keystore.SystemVault
	fp         string
	gate       &sync.Mutex = sync.new_mutex()
mut:
	counts     &Counts
	time       testing.CatalogTime
	cache      testing.CacheSettings = testing.CacheSettings{'short', true}
}

fn grant(actor testing.Actor) testing.ProviderGrant {
	if actor.kind == 'person' && actor.id == clients.maker {
		return testing.ProviderGrant{ revision: 'admin-1', manage: true }
	}
	if actor.kind == 'person' && actor.id == clients.reader {
		return testing.ProviderGrant{ revision: 'reader-1', read: true }
	}
	if actor.kind == 'worker' && actor.id == clients.agent {
		return testing.ProviderGrant{ revision: 'agent-1', use_key: true }
	}
	return testing.ProviderGrant{}
}

fn (a &Account) observe(event testing.Observation) !testing.ProviderState {
	a.gate.lock()
	defer { a.gate.unlock() }
	if (event == .warming_off && a.cache.warm) || (event == .refreshed && a.time != .refreshed) {
		return error('Observation failed')
	}
	return testing.ProviderState{
		provider_type: a.name
		provider_name: a.name
		status:        'signedIn'
		catalog:       'listed'
		rows:          [
			testing.ModelRow{'fast', 'Alpha', ['off', 'low', 'high']},
			testing.ModelRow{'standard', 'Alpha', ['high']},
			testing.ModelRow{'vision', 'Vision', []},
		]
		refreshed_at:  a.time
		cache:         a.cache
	}
}

fn (mut a Account) resolve() !testing.AuthFields {
	mut key := a.vault.load('api-key', a.fp)!
	defer { subtle.secure_zero(mut key) }
	if key.len != 32 { return error('Invalid test key') }
	a.gate.lock()
	a.counts.resolved++
	a.gate.unlock()
	return testing.AuthFields{api_key: true}
}

fn (mut a Account) open(actor testing.Actor) !testing.ProviderHandle {
	view := grant(actor)
	if view.revision == '' { return error('Unknown principal') }
	a.gate.lock()
	a.counts.opened++
	a.gate.unlock()
	authorize := fn [mut a] (request testing.ModelRequest) !testing.AuthFields {
		return testing.authorize_model(request, fn [a] (id string) !testing.ProviderBinding {
			return testing.ProviderBinding{'review-route', a.bound, id == 'fast', 'v2'}
		}, fn [mut a] (_ testing.ModelRequest) !testing.AuthFields {
			return a.resolve()!
		})!
	}
	login := fn (_ string) ! {
		// The synthetic account has no completed sign-in attempt.
		return error('Unfinished sign-in')
	}
	refresh := fn [mut a] () ! {
		a.gate.lock()
		defer { a.gate.unlock() }
		if a.time == .absent { return error('Static catalog') }
		a.time = .refreshed
		a.counts.refreshed++
	}
	change := fn [mut a] (patch testing.CachePatch) !testing.CacheSettings {
		a.gate.lock()
		defer { a.gate.unlock() }
		a.cache = a.cache.changed(patch)!
		return a.cache
	}
	return testing.ProviderHandle{
		observe:   fn [a] (event testing.Observation) !testing.ProviderState { return a.observe(event)! }
		authorize: if view.use_key { authorize } else { none }
		sign_in:   if view.manage { login } else { none }
		refresh:   if view.manage { refresh } else { none }
		set_cache: if view.manage { change } else { none }
		release:   fn [mut a] () ! {
			a.gate.lock()
			a.counts.released++
			a.gate.unlock()
		}
	}
}

fn serve(name string, live bool, bound bool, mut counts Counts) !testing.ModelProviderUnderTest {
	vault := keystore.system_vault(os.args[1], sha256.hexhash(rand.uuid_v4()))!
	fp := vault.provision('api-key')!
	counts.started++
	mut account := &Account{
		name:   name
		vault:  vault
		fp:     fp
		counts: counts
		bound:  bound
		time:   if live { .pending } else { .absent }
	}
	endpoint := testing.ProviderDeployment{
		address: testing.ProviderAddress{'review', 'account'}
		grant:   grant
		open:    fn [mut account] (who testing.Actor) !testing.ProviderHandle {
			return account.open(who)!
		}
	}
	mut request := ?testing.ModelRequest(none)
	if bound { request = testing.ModelRequest{'fast', 'v2'} }
	return testing.deployed_provider(endpoint, clients, request, fn [mut account] () ! {
		account.vault.retire('api-key', account.fp)!
		account.counts.cleaned++
		if account.counts.released != account.counts.opened { return error('Leaked reference') }
	})!
}

struct Result {
	name       string
	passed     []string
	skipped    []string
	resolved   int
	refreshes  int
	cases      int
	references int
	duration_ms i64
}

fn profile(name string, live bool, bound bool) !Result {
	mut counts := &Counts{}
	timer := time.new_stopwatch()
	report := testing.model_provider_cases(name, fn [name, live, bound, mut counts] () !testing.ModelProviderUnderTest {
		return serve(name, live, bound, mut counts)!
	}) or {
		// Report only a fixed stage and case IDs, never native errors.
		if err is testing.CaseFailure {
			stage := if counts.started != 9 {
				'custody'
			} else if counts.cleaned != 9 || counts.opened != counts.released {
				'cleanup'
			} else {
				'contract'
			}
			eprintln(stage + ' ' + err.report.failed.join(','))
		}
		return err
	}
	if counts.started != 9 || counts.cleaned != 9 || counts.opened == 0
		|| counts.released != counts.opened || report.failed.len != 0 {
		return error('Incomplete kit')
	}
	return Result{name, report.passed, report.skipped, counts.resolved, counts.refreshed,
		counts.started, counts.released, timer.elapsed().milliseconds()}
}

fn run() ![]Result {
	if os.args.len != 2 || os.getenv('HASHISH_TEST_KEYSTORE') != '1'
		|| os.file_name(os.args[1]) != 'Vault fixture' { return error('Test only') }
	mut rows := []Result{}
	rows << profile('pi.providers.anthropic', true, false)!
	rows << profile('pi.providers.openai', false, false)!
	rows << profile('pi.providers.anthropic, configured', false, true)!
	return rows
}

fn main() {
	results := run() or {
		eprintln('Provider fixture failed')
		exit(1)
	}
	println(json2.encode(results))
}
