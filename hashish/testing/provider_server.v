module testing

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import json2

const provider_object_name = 'hashish.testing.model-provider'

fn provider_fingerprint() string {
	return model.sha('hashish.testing.model-provider/2;params:workspace,provider;observe;authorize:flags;sign-in;refresh;cache')[7..23]
}

pub struct ProviderAddress {
pub:
	workspace string
	provider  string
}

pub struct ProviderGrant {
pub:
	// An empty revision always denies access. Replace on removal,
	// role change, credential route change or regrant.
	revision string
	read     bool
	manage   bool
	use_key  bool
}

// Deploy one approved provider on the private test listener. open runs
// only for an authenticated principal and returns that principal's view.
// grant must be safe to re-read while callbacks are running.
pub struct ProviderDeployment {
pub:
	address ProviderAddress
	models  ?ProviderRows
	grant   fn (Actor) ProviderGrant  @[required]
	open    fn (Actor) !ProviderHandle @[required]
}

fn (grant ProviderGrant) role(actor Actor) int {
	return contracts.provider_member_role(grant.revision != '' && label(actor.id),
		actor.kind == 'person' && actor.sign_in != '', actor.kind == 'worker' && actor.sign_in == '',
		grant.read, grant.manage, grant.use_key)
}

fn (d ProviderDeployment) allowed(actor Actor, original ProviderGrant, method int) bool {
	current := d.grant(actor)
	return contracts.provider_member_call(original.role(actor), current.role(actor),
		original == current, method)
}

fn (d ProviderDeployment) admit(actor Actor, params json2.Any) !ObjectBinding {
	if params !is map[string]json2.Any || params.as_map().len != 2
		|| model.str_field(params.as_map(), 'workspace') != d.address.workspace
		|| model.str_field(params.as_map(), 'provider') != d.address.provider {
		return error(unavailable)
	}
	original := d.grant(actor)
	if original.role(actor) == 0 { return error(unavailable) }
	handle := d.open(actor) or { return error(unavailable) }
	mut methods := [0]
	if handle.authorize != none { methods << 1 }
	if handle.sign_in != none { methods << 2 }
	if handle.refresh != none { methods << 3 }
	if handle.set_cache != none { methods << 4 }
	// A bad deployment cannot publish a privileged member to the wrong
	// kind of caller. Refusing the entire hold makes the kit catch it.
	for operation in methods {
		if !d.allowed(actor, original, operation) {
			handle.release()!
			return error(unavailable)
		}
	}
	mut followed := map[int]chord.LiveSignal{}
	mut ordered := map[int]chord.RowOrder{}
	if models := d.models {
		followed[0] = models.signal
		ordered[0] = provider_order()
	}
	return ObjectBinding{
		followed:    followed
		ordered:     ordered
		methods:     methods
		permissions: methods.clone()
		live:        fn [d, actor, original] () bool {
			return d.allowed(actor, original, 0)
		}
		invoke:      fn [d, actor, original, handle] (method int, raw json2.Any) !json2.Any {
			if !d.allowed(actor, original, method) { return error(unavailable) }
			answer := handle.provider_invoke(method, raw)!
			if !d.allowed(actor, original, method) { return error(unavailable) }
			return answer
		}
		close:       handle.release
	}
}

pub fn (d ProviderDeployment) object() !TestObject {
	if !label(d.address.workspace) || !label(d.address.provider) { return error(unavailable) }
	return TestObject{
		name:        provider_object_name
		version:     2
		fingerprint: provider_fingerprint()
		admit:       fn [d] (actor Actor, params json2.Any) !ObjectBinding { return d.admit(actor, params)! }
	}
}

fn provider_patch(raw json2.Any) !CachePatch {
	if raw !is map[string]json2.Any { return error(unavailable) }
	mut retention := ?string(none)
	mut warm := ?bool(none)
	for key, value in raw.as_map() {
		if key == 'retention' && value is string && value in ['short', 'long'] {
			retention = value
		} else if key == 'warm' && value is bool {
			warm = value
		} else {
			return error(unavailable)
		}
	}
	return CachePatch{retention, warm}
}

fn wire_request(raw json2.Any) !ModelRequest {
	if raw !is map[string]json2.Any { return error(unavailable) }
	fields := raw.as_map()
	for key, value in fields {
		if key !in ['model','revision'] || value !is string || value.str() == '' {
			return error(unavailable)
		}
	}
	request := ModelRequest{model.str_field(fields,'model'), model.str_field(fields,'revision')}
	if !request_valid(request) { return error(unavailable) }
	return request
}

fn (h ProviderHandle) provider_invoke(method int, raw json2.Any) !json2.Any {
	match method {
		0 {
			if raw !is string { return error(unavailable) }
			event := match raw.str() {
				'current' { Observation.current }
				'refreshed' { Observation.refreshed }
				'warming_off' { Observation.warming_off }
				else { return error(unavailable) }
			}
			value := h.observe(event)!
			return model.parse_json(json2.encode(value))!
		}
		1 {
			auth := h.authorize or { return error(unavailable) }
			request := wire_request(raw)!
			if !request_complete(request) { return json2.Any('invalid_request') }
			fields := auth(request) or {
				if err is Refusal && err.kind in [.needs_model, .stale, .not_offered, .invalid_request] {
					return json2.Any(err.kind.str())
				}
				return error(unavailable)
			}
			return model.parse_json(json2.encode(fields))!
		}
		2 {
			if raw !is string || !label(raw.str()) { return error(unavailable) }
			sign_in := h.sign_in or { return error(unavailable) }
			sign_in(raw.str())!
		}
		3 {
			if raw !is json2.Null { return error(unavailable) }
			refresh := h.refresh or { return error(unavailable) }
			refresh()!
		}
		4 {
			change := h.set_cache or { return error(unavailable) }
			return model.parse_json(json2.encode(change(provider_patch(raw)!)!))!
		}
		else { return error(unavailable) }
	}
	return json2.Any(json2.null)
}
