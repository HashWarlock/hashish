module mcpclient

// Reviewed native registrations for the Pi file sign-in flow. The
// registration is trusted product configuration. No URL from a file,
// 401, discovery document, form or script is used as a new destination.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2
import net.http
import time

pub struct OAuthProvider {
pub:
	metadata      string
	issuer        string
	authorization string
	registration  string
	token         string
	scope         string
}

fn origin_of(url string) string {
	return url.all_before('://') + '://' + url.all_after('://').all_before('/')
}

fn (p OAuthProvider) issuer_document() string {
	origin := origin_of(p.issuer)
	return origin + '/.well-known/oauth-authorization-server' + p.issuer[origin.len..]
}

fn (p OAuthProvider) accepts(hint BearerChallenge) bool {
	return (hint.metadata == '' || hint.metadata == p.metadata) && (hint.scope == '' || hint.scope == p.scope)
}

fn (p OAuthProvider) allowed(resource string, url string, loopback bool) bool {
	approved := url in [resource, p.metadata, p.issuer_document(), p.authorization, p.registration, p.token]
	tls := url.starts_with('https://')
	local := loopback && url.starts_with('http://127.0.0.1:')
	return contracts.mcp_oauth_destination(approved, endpoint(url, tls, local), tls,
		local, origin_of(resource) == origin_of(url))
}

fn (p OAuthProvider) check(peer Peer) ! {
	if peer.kind()! != 1 || (!p.issuer.starts_with('https://') && !p.issuer.starts_with('http://127.0.0.1:'))
		|| p.issuer.ends_with('/') || p.scope.len > 512
		|| p.scope != p.scope.trim_space() || p.scope.contains('  ')
		|| !p.scope.bytes().all(it >= 32 && it < 127 && it !in [34, 92]) { return error(refused) }
	routes := [peer.url, p.metadata, p.issuer_document(), p.authorization, p.registration, p.token]
	for i, route in routes {
		canonical_oauth_host(route.all_after('://').all_before('/').all_before(':'))!
		if route in routes[..i] || !p.allowed(peer.url, route, peer.allow_loopback) { return error(refused) }
	}
}

fn (p OAuthProvider) scope_id() string {
	return model.sha([p.metadata, p.issuer, p.authorization, p.registration, p.token, p.scope].join('\x00'))
}

// A change to any approved OAuth endpoint or scope needs a new machine
// grant. The worker's ordinary server and tool grants stay independent.
fn (p OAuthProvider) approval(peer_binding string) string {
	return model.sha(['mcp-oauth-approval-v1', peer_binding, p.scope_id()].join('\x00'))
}

pub fn oauth_approval(principal string, product string, peer Peer, provider OAuthProvider) !string {
	provider.check(peer)!
	return provider.approval(binding(principal, product, peer)!)
}

// One host owns the last 64 server challenges of this workspace. Reopen
// on an effective record change. No token material is held in the cache.
@[noinit]
pub struct OAuthHost {
	workspace durable.McpFileWorkspace
	files     string
	cache     &ChallengeList
}

pub fn oauth_host(w durable.McpFileWorkspace) !OAuthHost {
	view := w.account_scope() or { return error(refused) }
	return OAuthHost{w, view.files, &ChallengeList{}}
}

struct ManagedGrant {
	provider OAuthProvider
	cache    &ChallengeList
	key      string
	timeout  int
	loopback bool
}

pub fn (h OAuthHost) login(peer Peer, machine string, provider OAuthProvider,
	use fn (string, string, string, string, string) i64) !FileLogin {
	provider.check(peer)!
	view := h.workspace.account_scope() or { return error(refused) }
	if view.files != h.files { return error(refused) }
	key := file_server_key(peer.name, peer.url, machine)!
	account := ManagedGrant{provider, h.cache, model.sha([key, provider.scope_id()].join('\x00')),
		peer.timeout_ms, peer.allow_loopback}
	link := new_file_login(h.workspace, peer, machine, use,
		fn (_ string, _ string, _ string) !FileTokens { return error(refused) }, account)!
	if link.files != h.files { return error(refused) }
	return link
}

struct OAuthReply {
	status int
	data   map[string]json2.Any
}

fn (_ OAuthReply) str() string { return '[private MCP OAuth reply]' }

// This native adapter runs on the approved machine. Every hop gets
// another authority check. No redirects, body logging or implicit retries.
fn (g ManagedGrant) fetch(resource string, destination string, media string, body string,
	live fn () bool) !http.Response {
	if !g.provider.allowed(resource, destination, g.loopback) || !live() { return error(refused) }
	mut headers := http.new_header(key: .accept, value: 'application/json')
	if media != '' { headers.add(.content_type, media) }
	if media == '' && destination != resource {
		headers.add_custom('MCP-Protocol-Version', '2025-11-25') or { return error(refused) }
	}
	timeout := g.timeout
	deadline := time.new_stopwatch()
	request := http.Request{
		method: if media == '' { http.Method.get } else { http.Method.post }
		url: destination
		header: headers
		data: body
		validate: true
		allow_redirect: false
		max_retries: 0
		disable_connection_reuse: true
		write_timeout: i64(timeout) * time.millisecond
		read_timeout: i64(timeout) * time.millisecond
		on_progress: fn [deadline, timeout] (_ &http.Request, _ []u8, received u64) ! {
			if received > 98304 || deadline.elapsed().milliseconds() >= timeout { return error(refused) }
		}
		stop_receiving_limit: 98305
		stop_copying_limit: 65537
		max_total_decompressed_bytes: 65536
	}
	result := request.do() or { return error(refused) }
	if !live() || result.body.len > 65536 { return error(refused) }
	return result
}

fn (g ManagedGrant) document(resource string, url string, media string, body string,
	live fn () bool) !OAuthReply {
	response := g.fetch(resource, url, media, body, live)!
	if media_kind(response.header.values(.content_type)) != 1 { return error(refused) }
	data := durable.mcp_file_object(response.body) or { return error(refused) }
	return OAuthReply{response.status_code, data}
}

fn listed(data map[string]json2.Any, key string, expected string) bool {
	values := model.field(data, key)
	if values !is []json2.Any || values.as_array().len > 128 { return false }
	mut found := false
	for item in values.as_array() {
		if item !is string { return false }
		if item == expected { found = true }
	}
	return found
}

fn (g ManagedGrant) discover(resource string, live fn () bool) !bool {
	p := g.provider
	mut cache := g.cache
	hint := cache.get(g.key) or {
		probe := g.fetch(resource, resource, '', '', live)!
		if probe.status_code !in [401, 405] { return error(refused) }
		challenge := bearer_challenge(probe.header.values(.www_authenticate))!
		if !p.accepts(challenge) { return error(refused) }
		cache.remember(g.key, challenge)
		challenge
	}
	if !p.accepts(hint) { return error(refused) }
	metadata := g.document(resource, p.metadata, '', '', live)!
	matches := metadata.status == 200 && model.str_field(metadata.data, 'resource') == resource
		&& listed(metadata.data, 'authorization_servers', p.issuer)
	if !matches { return error(refused) }
	issuer := g.document(resource, p.issuer_document(), '', '', live)!
	d := issuer.data
	identity := issuer.status == 200 && model.str_field(d, 'issuer') == p.issuer
	routes := model.str_field(d, 'authorization_endpoint') == p.authorization
		&& model.str_field(d, 'registration_endpoint') == p.registration
		&& model.str_field(d, 'token_endpoint') == p.token
	if !contracts.mcp_oauth_discovery(matches, identity, routes,
		listed(d, 'response_types_supported', 'code'),
		listed(d, 'code_challenge_methods_supported', 'S256'),
		listed(d, 'token_endpoint_auth_methods_supported', 'none')) { return error(refused) }
	if 'authorization_response_iss_parameter_supported' !in d { return false }
	required := d['authorization_response_iss_parameter_supported'] or { return error(refused) }
	if required !is bool { return error(refused) }
	return required
}
