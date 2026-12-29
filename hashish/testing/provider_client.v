module testing

import hashish.internal.model
import json2

// A transport failure is not evidence that an outsider was refused.
struct ProviderLinkError {
	Error
}

fn (_ ProviderLinkError) msg() string {
	return unavailable
}

pub struct ProviderClients {
pub:
	maker    string
	reader   string
	agent    string
	outsider string
}

fn (address ProviderAddress) params() json2.Any {
	return json2.Any({
		'workspace': json2.Any(address.workspace)
		'provider':  address.provider
	})
}

fn (object ClientObject) model_authorize(request ModelRequest) !AuthFields {
	mut body := map[string]json2.Any{}
	if request.model != '' { body['model'] = request.model }
	if request.revision != '' { body['revision'] = request.revision }
	result := object.call(1, body)!
	if result is string {
		kind := match result {
			'needs_model' { RefusalKind.needs_model }
			'stale' { RefusalKind.stale }
			'not_offered' { RefusalKind.not_offered }
			'invalid_request' { RefusalKind.invalid_request }
			else { return error(unavailable) }
		}
		return Refusal{ kind: kind }
	}
	return json2.decode[AuthFields](model.encode(result), strict: true) or { return error(unavailable) }
}

fn (object ClientObject) change_cache(change CachePatch) !CacheSettings {
	mut body := map[string]json2.Any{}
	if retention := change.retention { body['retention'] = retention }
	if warm := change.warm { body['warm'] = warm }
	result := object.call(4, body)!
	return json2.decode[CacheSettings](model.encode(result), strict: true) or { return error(unavailable) }
}

// Use a fresh client per hold. A released reference cannot be used to
// acquire another provider, and the release ping fences server cleanup.
pub fn (site Loopback) provider_handle(address ProviderAddress, kind string, id string) !ProviderHandle {
	client := site.client(kind, id) or { return ProviderLinkError{} }
	mut owned := false
	defer { if !owned { client.close() } }
	object := client.hold(provider_object_name, 2, provider_fingerprint(), address.params()) or {
		// A closed socket, bad session or lost server is a failed test.
		principal := client.principal() or { return ProviderLinkError{} }
		if principal.kind != kind || principal.id != id { return ProviderLinkError{} }
		return error(unavailable)
	}
	if 0 !in object.permissions || object.permissions.any(it < 0 || it > 4) {
		return ProviderLinkError{}
	}
	// Give the optional callbacks their types at the struct fields. This
	// keeps a missing grant distinct from a reference to a void callback.
	auth := fn [object] (request ModelRequest) !AuthFields {
		return object.model_authorize(request)!
	}
	sign_in := fn [object] (attempt string) ! { object.call(2, attempt)! }
	refresh := fn [object] () ! { object.call(3, json2.null)! }
	cache := fn [object] (change CachePatch) !CacheSettings { return object.change_cache(change)! }
	owned = true
	return ProviderHandle{
		observe:   fn [object] (event Observation) !ProviderState {
			row := object.call(0, event.str())!
			return json2.decode[ProviderState](model.encode(row), strict: true) or {
				return error(unavailable)
			}
		}
		authorize: if 1 in object.permissions { auth } else { none }
		sign_in:   if 2 in object.permissions { sign_in } else { none }
		refresh:   if 3 in object.permissions { refresh } else { none }
		set_cache: if 4 in object.permissions { cache } else { none }
		release:   fn [client, object] () ! {
			defer { client.close() }
			object.release()!
		}
	}
}

// Mount a fresh provider per contract case. Keep its identity table
// separate from the grant callback on the server. Cleanup runs even
// after a partial launch, and disposal errors fail the case.
pub fn deployed_provider(deployment ProviderDeployment, clients ProviderClients,
	request ?ModelRequest, cleanup Cleanup) !ModelProviderUnderTest {
	mut started := false
	defer {
		if !started { cleanup() or {} }
	}
	people := [clients.maker, clients.reader, clients.outsider]
	if people.any(!label(it)) || !label(clients.agent) || people[0] == people[1]
		|| people[1] == people[2] || people[0] == people[2] {
		return error(unavailable)
	}
	obj := deployment.object()!
	host := test_server(Options{})!
	site := host.loopback(ListenerOptions{ objects: [obj] }) or {
		host.close() or {}
		return error(unavailable)
	}
	address := deployment.address
	started = true
	return ModelProviderUnderTest{
		request: request
		hold:    fn [site, address, clients] (role ProviderRole) !ProviderHandle {
			person := match role {
				.maker { clients.maker }
				.reader { clients.reader }
				.outsider { clients.outsider }
				.agent { return site.provider_handle(address, 'worker', clients.agent)! }
			}
			return site.provider_handle(address, 'person', person)!
		}
		cleanup: fn [host, cleanup] () ! {
			mut clean := true
			host.close() or { clean = false }
			cleanup() or { clean = false }
			if !clean { return error(unavailable) }
		}
	}
}
