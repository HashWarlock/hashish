module durable

import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, parse_json, str_field, valid_principal }
import hashish.internal.toolsearch
import json2
import rand
import sync

const mcp_unavailable = 'Private MCP catalog unavailable'

// The host pins an authenticated, bounded transport to an immutable id.
// Each exchange takes one JSON-RPC message and returns the matching reply,
// or an empty string for notifications. Never accept endpoints from a tool.
pub struct McpServer {
pub:
	id       string
	name     string
	alias    string
	exchange fn (string) !string @[required]
	release  fn () = fn () {}
}

@[noinit]
pub struct McpCatalog {
	owner &McpClient
}

struct McpIndex {
	revision    string
	fingerprint string
	tools       map[string]McpTool
	rows        []json2.Any
}

struct McpClient {
	principal string
	servers   []McpServer
	authorize fn (string, string, string) bool @[required]
mut:
	gate        &sync.Mutex = sync.new_mutex()
	closed      bool
	busy        bool
	invalidated bool
	settled     bool // first attempt finished, including a failed negotiation
	index       McpIndex
	// Only the current operation writes negotiated peer state.
	peers []McpPeer
}

// The last registered authorized server wins a shared plain name.
// authorize receives the principal digest, server id and raw tool name.
// An empty tool checks the server-level Use grant.
pub fn open_mcp_catalog(principal string, servers []McpServer, authorize fn (string, string, string) bool) !McpCatalog {
	if !valid_principal(principal) || servers.len !in 1 .. 17 { return error(mcp_unavailable) }
	mut seen := map[string]bool{}
	for server in servers {
		if !task_label(server.id) || server.id in seen || !text_ok(server.name, 128, false)
			|| (server.alias != '' && !text_ok(server.alias, 128, false)) {
			return error(mcp_unavailable)
		}
		seen[server.id] = true
	}
	return McpCatalog{
		owner: &McpClient{
			principal: principal
			servers:   servers.clone()
			authorize: authorize
			peers:     []McpPeer{len: servers.len}
		}
	}
}

// No user callbacks run under the mutex. Even a reentrant transport may
// invalidate a listing or close the handle, but cannot dispatch twice.
fn (mut c McpClient) begin(reading bool, revision string) !McpIndex {
	c.gate.lock()
	defer { c.gate.unlock() }
	if !contracts.mcp_acquire(c.closed, c.busy, reading, c.index.revision != '', c.index.revision == revision) {
		return error(mcp_unavailable)
	}
	c.busy = true
	c.invalidated = false
	return c.index
}

fn (mut c McpClient) current() bool {
	c.gate.lock()
	defer { c.gate.unlock() }
	return c.busy && !c.closed && !c.invalidated
}

// Checked by a managed peer after host callbacks, just before I/O.
// A callback may have closed the catalog or invalidated the operation.
pub fn (catalog McpCatalog) operation_active() bool {
	mut c := catalog.owner
	return c.current()
}

fn (mut c McpClient) finish(success bool) {
	c.settle(false, success)
}

// A callback may close this catalog. In that case release the transports
// from the operation's deferred finish, after the last read has returned.
fn (mut c McpClient) settle(closing bool, success bool) {
	c.gate.lock()
	release := contracts.mcp_release_peer(c.closed, c.busy, closing)
	if closing {
		c.closed = true
	} else {
		c.busy = false
		c.settled = true
	}
	if closing || !success { c.index = McpIndex{} }
	c.gate.unlock()
	if release {
		for server in c.servers { server.release() }
	}
}

pub fn (catalog McpCatalog) close() {
	mut c := catalog.owner
	c.settle(true, false)
}

// The host identifies the sender, never a field in the notification.
// Eager invalidation supplements the mandatory relist on every use.
pub fn (catalog McpCatalog) notify(server string, wire string) ! {
	mut c := catalog.owner
	obj := mcp_object(wire) or { return error(mcp_unavailable) }
	if str_field(obj, 'jsonrpc') != '2.0' || str_field(obj, 'method') != 'notifications/tools/list_changed'
		|| 'id' in obj || 'result' in obj || 'error' in obj
		|| ('params' in obj && field(obj, 'params') !is map[string]json2.Any)
		|| !c.servers.any(it.id == server) || !c.authorize(c.principal, server, '') {
		return error(mcp_unavailable)
	}
	c.gate.lock()
	defer { c.gate.unlock() }
	if c.closed { return error(mcp_unavailable) }
	c.invalidated = true
	c.index = McpIndex{}
}

fn (c &McpClient) permits(item McpTool) bool {
	return c.authorize(c.principal, item.server, '') && c.authorize(c.principal, item.server, item.raw)
}

fn (c &McpClient) granted(index McpIndex) bool {
	for _, item in index.tools {
		if !c.permits(item) { return false }
	}
	return true
}

fn mcp_index(entries []McpTool) !McpIndex {
	mut counts := map[string]int{}
	for tool in entries { counts[mcp_name(tool.part, tool.raw, false)]++ }
	mut tools := map[string]McpTool{}
	for tool in entries {
		plain := mcp_name(tool.part, tool.raw, false)
		name := if counts[plain] > 1 { mcp_name(tool.part, tool.raw, true) } else { plain }
		if name in tools { return error(mcp_unavailable) }
		tools[name] = tool
	}
	mut names := tools.keys()
	names.sort()
	mut rows := []json2.Any{}
	mut bindings := []json2.Any{}
	mut bytes := 0
	for name in names {
		item := tools[name]
		row := item.declaration(name)!
		bytes += encode(row).len
		if bytes > 4 * 1024 * 1024 { return error(mcp_unavailable) }
		rows << row
		// Include private routing even when a replacement tool has the
		// exact same public declaration, including the sanitized name.
		// A missing output schema and an explicit {} also look alike.
		bindings << json2.Any({
			'server':      json2.Any(item.server)
			'raw':         item.raw
			'output':      item.output
			'declaration': row
		})
	}
	return McpIndex{ fingerprint: digest(bindings), tools: tools, rows: rows }
}

fn (mut c McpClient) scan(previous McpIndex, reading bool) !McpIndex {
	mut servers := []McpServer{}
	mut indexes := []int{}
	for i, server in c.servers {
		if c.authorize(c.principal, server.id, '') {
			servers << server
			indexes << i
		}
	}
	parts := mcp_parts(servers)!
	mut listing := McpListing{}
	for i, index in indexes {
		c.list(index, parts[i], mut listing)!
	}
	next := mcp_index(listing.entries)!
	grants := c.granted(next)
	c.gate.lock()
	defer { c.gate.unlock() }
	action := contracts.mcp_publish(!c.closed && !c.invalidated, grants, previous.revision != '',
		previous.fingerprint == next.fingerprint)
	if action == 0 || (reading && action != 1) { return error(mcp_unavailable) }
	c.index = McpIndex{ ...next, revision: if action == 1 {
		previous.revision
	} else {
		rand.uuid_v4()
	} }
	return c.index
}

pub fn (catalog McpCatalog) refresh() !json2.Any {
	mut c := catalog.owner
	previous := c.begin(false, '')!
	mut ok := false
	defer { c.finish(ok) }
	index := c.scan(previous, false) or { return error(mcp_unavailable) }
	// Detach all maps and nested arrays from the private routing table.
	reply := parse_json(encode({
		'revision': json2.Any(index.revision)
		'tools':    index.rows
	})) or {
		return error(mcp_unavailable)
	}
	ok = c.granted(index) && c.current()
	if !ok { return error(mcp_unavailable) }
	return reply
}

pub fn (catalog McpCatalog) search(revision string, query string, limit int) !json2.Any {
	mut c := catalog.owner
	previous := c.begin(true, revision)!
	mut ok := false
	defer { c.finish(ok) }
	index := c.scan(previous, true) or { return error(mcp_unavailable) }
	mut tools := []toolsearch.Tool{}
	for row in index.rows {
		name := str_field(row.as_map(), 'name')
		item := index.tools[name]
		tools << toolsearch.Tool{ name: name, description: item.description, parameters: item.input, deferred: true }
	}
	reply := toolsearch.search(tools, query, limit) or { return error(mcp_unavailable) }
	ok = c.granted(index) && c.current()
	if !ok { return error(mcp_unavailable) }
	return reply
}

pub fn (catalog McpCatalog) call(revision string, name string, arguments string) !json2.Any {
	return catalog.checked_call(revision, name, arguments, fn () bool { return true })!
}

// A script can lose its separate grant during the mandatory re-list.
// Check it at the wire boundary as well as on entry and publication.
fn (catalog McpCatalog) checked_call(revision string, name string, arguments string,
	script fn () bool) !json2.Any {
	mut c := catalog.owner
	previous := c.begin(true, revision)!
	mut ok := false
	defer { c.finish(ok) }
	item := previous.tools[name] or { return error(mcp_unavailable) }
	if !c.permits(item) { return error(mcp_unavailable) }
	args := mcp_arguments(item, arguments) or { return error(mcp_unavailable) }
	index := c.scan(previous, true) or { return error(mcp_unavailable) }
	server := c.authorize(c.principal, item.server, '')
	tool := c.authorize(c.principal, item.server, item.raw)
	if !contracts.mcp_dispatch(c.current(), index.revision == revision, name in index.tools, server, tool,
		index.tools[name].server == item.server && index.tools[name].raw == item.raw) {
		return error(mcp_unavailable)
	}
	reply := c.invoke(item, args, script) or { return error(mcp_unavailable) }
	ok = c.permits(item) && c.current()
	if !ok { return error(mcp_unavailable) }
	return reply
}
