module testing

import hashish.internal.contracts
import hashish.internal.model

// Only a host may produce these facts. Scope identifies the current
// route, account and authorization generation, never a credential.
// A missing model has no revision. Scope must change on regrant.
pub struct ProviderBinding {
pub:
	scope      string
	configured bool
	offered    bool
	revision   string
}

fn provider_mode(request ModelRequest, current ProviderBinding) int {
	return contracts.provider_request_mode(request.model != '', request.revision != '',
		current.configured, current.offered, request.revision == current.revision)
}

fn request_refusal(code int) IError {
	return match code {
		1 { Refusal{ kind: .needs_model } }
		2 { Refusal{ kind: .stale } }
		3 { Refusal{ kind: .not_offered } }
		else { error(unavailable) }
	}
}

fn request_valid(request ModelRequest) bool {
	return (request.model == '' || model.valid_model_id(request.model))
		&& request.revision.len <= 64 && !request.revision.bytes().any(it < 33 || it > 126)
}

fn request_complete(request ModelRequest) bool {
	// An empty binding suffices for the shape check. Neither a route
	// lookup nor a host-supplied callback may see a partial request.
	return provider_mode(request, ProviderBinding{}) != 0
}

// Check the definition twice, on the server. A provider-wide request
// can become invalid while its credential is loading. Return presence
// bits only and discard all resolver errors and private source details.
pub fn authorize_model(request ModelRequest, current fn (string) !ProviderBinding,
	resolve fn (ModelRequest) !AuthFields) !AuthFields {
	if !request_valid(request) || !request_complete(request) {
		return Refusal{ kind: .invalid_request }
	}
	initial := current(request.model) or { return error(unavailable) }
	if initial.scope == '' { return error(unavailable) }
	mode := provider_mode(request, initial)
	if mode < 4 { return request_refusal(mode) }
	fields := resolve(request) or { return error(unavailable) }
	now := current(request.model) or { return error(unavailable) }
	code := contracts.provider_request_finish(mode, provider_mode(request, now),
		initial.scope == now.scope, fields.api_key || fields.headers || fields.base_url || fields.env)
	if code < 4 { return request_refusal(code) }
	return fields
}

// Apply while holding the provider's write lock. Invalid input leaves
// both settings unchanged. The caller owns the commit.
pub fn (settings CacheSettings) changed(patch CachePatch) !CacheSettings {
	retention := patch.retention or { settings.retention }
	if settings.retention !in ['short', 'long'] || retention !in ['short', 'long'] {
		return error(unavailable)
	}
	warm := patch.warm or { settings.warm }
	long := contracts.provider_patch_field(settings.retention == 'long', patch.retention != none,
		retention == 'long')
	return CacheSettings{
		retention: if long { 'long' } else { 'short' }
		warm:      contracts.provider_patch_field(settings.warm, patch.warm != none, warm)
	}
}
