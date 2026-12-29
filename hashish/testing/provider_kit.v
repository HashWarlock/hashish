module testing

import encoding.utf16
import hashish.internal.contracts

pub enum ProviderRole {
	maker
	reader
	agent
	outsider
}

pub struct ModelRequest {
pub:
	model    string
	revision string
}

// Presence only. Keep actual credentials on the provider side.
pub struct AuthFields {
pub:
	api_key  bool
	headers  bool
	base_url bool
	env      bool
}

pub struct ModelRow {
pub:
	model           string
	name            string
	thinking_levels []string
}

pub struct CacheSettings {
pub:
	retention string
	warm      bool
}

pub struct CachePatch {
pub:
	retention ?string
	warm      ?bool
}

pub enum CatalogTime {
	absent
	pending
	refreshed
}

pub struct ProviderState {
pub:
	provider_type string
	provider_name string
	status        string
	catalog       string
	more_after    bool
	rows          []ModelRow
	refreshed_at  CatalogTime
	cache         CacheSettings
}

// An asynchronous adapter waits for the corresponding observation,
// bounded by its own test case. The kit checks the observed value.
pub enum Observation {
	current
	refreshed
	warming_off
}

pub struct ProviderHandle {
pub:
	observe   fn (Observation) !ProviderState @[required]
	authorize ?fn (ModelRequest) !AuthFields
	sign_in   ?fn (string) !
	refresh   ?fn () !
	set_cache ?fn (CachePatch) !CacheSettings
	release   Cleanup = no_cleanup
}

// The adapter maps the roles to four test principals holding the same
// provider in one workspace. A missing request means provider-wide auth.
pub struct ModelProviderUnderTest {
pub:
	hold    fn (ProviderRole) !ProviderHandle @[required]
	request ?ModelRequest
	cleanup Cleanup = no_cleanup
}

pub fn model_provider_cases(name string, setup fn () !ModelProviderUnderTest) !CaseReport {
	return run_cases[ModelProviderUnderTest](name, ['catalog', 'auth', 'sign-in', 'visibility',
		'management', 'refresh', 'defaults', 'cache', 'revision'], setup, provider_case)
}

// The role's reference, including any watches, ends with the inspection.
// An operation failure must not bypass release or mask a release failure.
fn (p ModelProviderUnderTest) inspect(role ProviderRole, action fn (ProviderHandle) !bool) !bool {
	h := p.hold(role)!
	ok := action(h) or { false }
	h.release()!
	return ok
}

fn (p ModelProviderUnderTest) state(role ProviderRole, event Observation) !ProviderState {
	h := p.hold(role)!
	value := h.observe(event) or {
		h.release()!
		return err
	}
	h.release()!
	return value
}

fn (p ModelProviderUnderTest) outsider_held() !bool {
	h := p.hold(.outsider) or {
		if err is ProviderLinkError { return err }
		return false
	}
	h.release()!
	return true
}

fn before(left string, right string) bool {
	a := utf16.encode(left)
	b := utf16.encode(right)
	for i in 0 .. a.len {
		if i >= b.len { return false }
		if a[i] != b[i] { return a[i] < b[i] }
	}
	return a.len < b.len
}

fn listed(info ProviderState) bool {
	if info.provider_type == '' || info.provider_name == '' || info.status != 'signedIn'
		|| info.catalog != 'listed' || info.more_after {
		return false
	}
	mut seen := map[string]bool{}
	levels := ['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max']
	for i, row in info.rows {
		if row.model in seen { return false }
		seen[row.model] = true
		if i > 0 {
			prev := info.rows[i - 1]
			if before(row.name, prev.name)
				|| (row.name == prev.name && before(row.model, prev.model)) {
				return false
			}
		}
		mut last := -1
		for level in row.thinking_levels {
			index := levels.index(level)
			if !contracts.kit_level(last, index) { return false }
			last = index
		}
	}
	return true
}

fn (p ModelProviderUnderTest) auth_case() !bool {
	request := p.request or { ModelRequest{} }
	reader := p.inspect(.reader, fn (h ProviderHandle) !bool { return h.authorize != none })!
	return p.inspect(.agent, fn [request, reader] (h ProviderHandle) !bool {
		auth := h.authorize or { return false }
		fields := auth(request)!
		return contracts.kit_auth(true, reader, fields.api_key, fields.headers, fields.base_url,
			fields.env)
	})
}

fn sign_in_case(h ProviderHandle) !bool {
	sign_in := h.sign_in or { return false }
	sign_in('no-such-attempt') or { return h.observe(.current)!.status == 'signedIn' }
	return false
}

fn refresh_case(h ProviderHandle) !bool {
	refresh := h.refresh or { return false }
	initial := h.observe(.current)!.refreshed_at
	mut ok := true
	refresh() or { ok = false }
	event := if ok && initial != .absent { Observation.refreshed } else { Observation.current }
	end := h.observe(event)!.refreshed_at
	return contracts.kit_refresh(int(initial), ok, int(end))
}

const default_cache = CacheSettings{'short', true}
const updated_cache = CacheSettings{'long', false}

fn cache_changes(h ProviderHandle) ![3]CacheSettings {
	change := h.set_cache or { return error(unavailable) }
	initial := h.observe(.current)!.cache
	long := change(CachePatch{ retention: 'long' })!
	cold := change(CachePatch{ warm: false })!
	return [initial, long, cold]!
}

fn (p ModelProviderUnderTest) cache_case() !bool {
	for role in [ProviderRole.reader, .agent] {
		if !p.inspect(role, fn (h ProviderHandle) !bool { return h.set_cache == none })! {
			return false
		}
	}
	h := p.hold(.maker)!
	values := cache_changes(h) or {
		h.release()!
		return false
	}
	h.release()!
	visible := values[2] == updated_cache && p.state(.reader, .warming_off)!.cache == updated_cache
	return contracts.kit_cache(values[0] == default_cache, values[1] == CacheSettings{'long', true},
		values[2] == updated_cache, visible)
}

fn rejects(auth fn (ModelRequest) !AuthFields, request ModelRequest, kind RefusalKind) bool {
	auth(request) or { return err is Refusal && err.kind == kind }
	return false
}

fn (p ModelProviderUnderTest) bound_case(req ModelRequest) !bool {
	return p.inspect(.agent, fn [req] (h ProviderHandle) !bool {
		auth := h.authorize or { return false }
		missing := rejects(auth, ModelRequest{}, .needs_model)
		stale := rejects(auth, ModelRequest{req.model, req.revision + '-old'}, .stale)
		mut ok := true
		auth(req) or { ok = false }
		return contracts.kit_bound(missing, stale, ok)
	})
}

fn provider_case(p ModelProviderUnderTest, id string) !Verdict {
	match id {
		'catalog' { return verdict(listed(p.state(.reader, .current)!)) }
		'auth' { return verdict(p.auth_case()!) }
		'sign-in' {
			limited := p.inspect(.reader, fn (h ProviderHandle) !bool { return h.sign_in == none })!
			return verdict(limited && p.inspect(.maker, sign_in_case)!)
		}
		'visibility' {
			live := p.state(.maker, .current)!.refreshed_at != .absent
			for role in [ProviderRole.reader, .agent] {
				if (p.state(role, .current)!.refreshed_at != .absent) != live { return .failed }
			}
			return .passed
		}
		'management' {
			has := fn (h ProviderHandle) !bool { return h.refresh != none }
			return verdict(contracts.kit_manage(p.inspect(.maker, has)!, p.inspect(.reader, has)!,
				p.inspect(.agent, has)!, p.outsider_held()!))
		}
		'refresh' { return verdict(p.inspect(.maker, refresh_case)!) }
		'defaults' {
			for role in [ProviderRole.maker, .reader, .agent] {
				if p.state(role, .current)!.cache != default_cache { return .failed }
			}
			return .passed
		}
		'cache' { return verdict(p.cache_case()!) }
		'revision' {
			req := p.request or { return .skipped }
			return verdict(p.bound_case(req)!)
		}
		else { return .failed }
	}
}
