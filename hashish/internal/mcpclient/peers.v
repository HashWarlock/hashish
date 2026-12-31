module mcpclient

import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.keystore
import hashish.internal.model { digest, field, parse_json, plan_id, str_field, valid_digest, valid_principal }
import hashish.internal.nativeprocess
import hashish.internal.roomfs
import json2
import time

const refused = 'Private MCP connection unavailable'

// Trusted registration only. A worker names one installed extension.
// Model messages and product content never supply addresses or commands.
pub struct Peer {
pub:
	id             string
	name           string
	alias          string
	url            string
	allow_loopback bool
	worker         string
	worker_digest  string
	timeout_ms     int = 5000
}

fn (p Peer) kind() !int {
	if !plan_id(p.id) || p.timeout_ms < 1 || p.timeout_ms > 30000 { return error(refused) }
	web := p.url != ''
	local := p.worker != '' || p.worker_digest != ''
	tls := p.url.starts_with('https://')
	loopback := p.url.starts_with('http://127.0.0.1:')
	if web && !endpoint(p.url, tls, loopback) { return error(refused) }
	installed := p.worker.starts_with('ext.') && plan_id(p.worker[4..])
	kind := contracts.mcp_peer_kind(web, local, tls, loopback, p.allow_loopback, installed, valid_digest(p.worker_digest))
	if kind == 0 { return error(refused) }
	return kind
}

// This opaque identifier binds the reviewed registration to one principal
// and product. A changed endpoint or executable needs its own approval.
pub fn binding(principal string, product string, peer Peer) !string {
	if !valid_principal(principal) || !roomfs.valid_product(product) { return error(refused) }
	kind := peer.kind()!
	return digest({
		'version':   json2.Any(1)
		'principal': principal
		'product':   product
		'id':        peer.id
		'kind':      kind
		'url':       peer.url
		'worker':    peer.worker
		'pin':       peer.worker_digest
	})
}

// Only the native sign-in owner can supply or remove credentials.
// There is intentionally no public API to retrieve a bearer.
pub fn store_bearer(principal string, product string, peer Peer, token string) ! {
	if peer.kind()! != 1 { return error(refused) }
	scope := binding(principal, product, peer)!
	keystore.store_mcp(scope[7..], token) or { return error(refused) }
}

pub fn forget_bearer(principal string, product string, peer Peer) ! {
	if peer.kind()! != 1 { return error(refused) }
	scope := binding(principal, product, peer)!
	keystore.erase_mcp(scope[7..]) or { return error(refused) }
}

struct Claim {
	principal string
	product   string
	server    string
	binding   string
	expiry    fn (string, string, string, string, string) i64 @[required]
}

fn (claim Claim) current(tool string) bool {
	server := claim.expiry(claim.principal, claim.product, claim.server, claim.binding, '')
	mut expires := i64(0)
	if tool != '' && server > 0 {
		expires = claim.expiry(claim.principal, claim.product, claim.server, claim.binding, tool)
	}
	return contracts.mcp_live_grant(time.now().unix(), server, expires, tool != '')
}

// Each connection is private to one catalog lease. Nothing in this state
// enters the published declaration, a model message or a durable checkpoint.
struct Channel {
	credential string
	peer  Peer
	claim Claim
	kind  int
mut:
	login      ?FileLogin
	active     fn () bool = fn () bool { return false }
	retired    bool
	protocol   string
	session    string
	generation string
	child      ?&nativeprocess.RoomProcess
}

fn (mut ch Channel) retire() {
	if ch.retired { return }
	ch.retired = true
	ch.active = fn () bool { return false }
	ch.session = ''
	ch.generation = ''
	if mut child := ch.child {
		child.close()
		ch.child = none
	}
}

fn (ch &Channel) admitted(tool string, material bool, same bool, first bool) bool {
	live := ch.claim.current(tool)
	return contracts.mcp_bound_peer(ch.kind, live, ch.retired || !ch.active(), material, same, first)
}

fn (mut ch Channel) exchange(wire string) !string {
	if ch.retired { return error(refused) }
	msg := parse_json(wire)!.as_map()
	method := str_field(msg, 'method')
	id := str_field(msg, 'id')
	tool := if method == 'tools/call' {
		str_field(field(msg, 'params').as_map(), 'name')
	} else {
		''
	}
	first := method == 'initialize'
	notification := method == 'notifications/initialized'
	if (first != (ch.protocol == '')) || (id == '') != notification
		|| (method == 'tools/call' && tool == '') || !ch.claim.current(tool) || !ch.active() {
		return error(refused)
	}
	mut success := false
	defer { if !success { ch.retire() } }
	clock := time.new_stopwatch()
	reply := if ch.kind == 1 {
		ch.post(wire, tool, first, id)!
	} else {
		line := ch.line(wire, tool, first, notification)!
		ch.accept(line, id, first, '')!
	}
	if !ch.claim.current(tool) || !ch.active() || clock.elapsed().milliseconds() >= ch.peer.timeout_ms {
		return error(refused)
	}
	success = true
	return reply
}

// Enforce the catalog's byte, nesting, duplicate-member and ID checks
// before walking untrusted fields or accepting a negotiated version.
fn (mut ch Channel) accept(reply string, id string, first bool, token string) !string {
	if id == '' {
		if reply != '' { return error(refused) }
		return ''
	}
	result := durable.mcp_response(reply, id)!
	if token != '' && reflects_private_data(json2.Any(result), token, ch.session) {
		return error(refused)
	}
	if first {
		protocol := str_field(result, 'protocolVersion')
		if !durable.mcp_version_supported(protocol) { return error(refused) }
		ch.protocol = protocol
	}
	return reply
}

// expiry receives the authenticated principal, product, server id, binding
// and exact raw tool name (empty for server Use). Return the exclusive Unix
// expiry in seconds, or zero when denied. No connection opens at registration.
pub fn open(principal string, product string, peers []Peer, expiry fn (string, string, string, string, string) i64) !durable.McpCatalog {
	return open_channels(principal, product, peers, map[string]FileLogin{}, expiry)!
}

fn open_channels(principal string, product string, peers []Peer, accounts map[string]FileLogin,
	expiry fn (string, string, string, string, string) i64) !durable.McpCatalog {
	return scoped_channels(principal, product, peers, accounts, '', expiry)!
}

// A settings selection may override the OS account for one peer without
// changing the reviewed, user-specific binding sent to the Use broker.
fn scoped_channels(principal string, product string, peers []Peer, accounts map[string]FileLogin,
	credential string, expiry fn (string, string, string, string, string) i64) !durable.McpCatalog {
	if credential != '' && peers.len != 1 { return error(refused) }
	if peers.len !in 1 .. 17 { return error(refused) }
	mut servers := []durable.McpServer{}
	mut channels := []&Channel{}
	mut claims := map[string]Claim{}
	for peer in peers {
		if peer.id in claims { return error(refused) }
		claim := Claim{principal, product, peer.id, binding(principal, product, peer)!, expiry}
		claims[peer.id] = claim
		mut channel := &Channel{ credential: credential, peer: peer, claim: claim, kind: peer.kind()! }
		if link := accounts[peer.id] { channel.login = link }
		channels << channel
		servers << channel.server()
	}
	catalog := durable.open_mcp_catalog(principal, servers, fn [claims] (who string, id string, raw string) bool {
		claim := claims[id] or { return false }
		return who == claim.principal && claim.current(raw)
	})!
	for mut channel in channels {
		channel.active = fn [catalog] () bool { return catalog.operation_active() }
	}
	return catalog
}

fn (mut channel Channel) server() durable.McpServer {
	return durable.McpServer{
		id:       channel.peer.id
		name:     channel.peer.name
		alias:    channel.peer.alias
		exchange: fn [mut channel] (wire string) !string { return channel.exchange(wire)! }
		release:  fn [mut channel] () { channel.retire() }
	}
}
