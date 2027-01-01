module durable

// Pi's first-connect wait for an explicit, approved tool. A host holds
// the catalog, runs refresh and wakes the session after it settles.
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field }
import json2

struct McpPending {
	host      CodeHost
	catalog   McpCatalog
	server    string
	raw       string
	name      string
	namespace string
}

fn (p McpPending) granted(who string, product string, room string) bool {
	c := p.catalog.owner
	same := who == c.principal && who == p.host.principal && product == p.host.product
		&& room == p.host.room
	session := same && p.host.authorize('session', 'codemode')
	offered := session && p.host.authorize('model', 'codemode')
	script := offered && p.host.authorize('script', p.name)
	server := script && c.authorize(who, p.server, '')
	tool := server && c.authorize(who, p.server, p.raw)
	c.gate.lock()
	defer { c.gate.unlock() }
	return contracts.mcp_script_visible(!c.closed, same, session, offered, script, server, tool)
}

// Never wait after a failed negotiation. A listing may resolve a wait
// only for the same server and raw name, including after a collision.
fn (p McpPending) snapshot() (int, McpIndex) {
	c := p.catalog.owner
	c.gate.lock()
	defer { c.gate.unlock() }
	if c.closed || c.invalidated { return 0, McpIndex{} }
	if !c.settled { return 1, McpIndex{} }
	if c.busy || c.index.revision == '' { return 0, McpIndex{} }
	item := c.index.tools[p.name] or { return 0, McpIndex{} }
	if item.server != p.server || item.raw != p.raw || 'mcp__' + item.part != p.namespace {
		return 0, McpIndex{}
	}
	return 2, c.index
}

fn (p McpPending) accepts(input json2.Any) bool {
	state, index := p.snapshot()
	if state != 2 { return false }
	mcp_arguments(index.tools[p.name], encode(input)) or { return false }
	return true
}

fn (p McpPending) dispatch(binding string, input json2.Any) !json2.Any {
	if !p.granted(p.host.principal, p.host.product, p.host.room) { return error(mcp_unavailable) }
	state, index := p.snapshot()
	if state != 2 || binding != index.fingerprint { return error(mcp_unavailable) }
	result := p.catalog.checked_call(index.revision, p.name, encode(input), fn [p] () bool {
		return p.granted(p.host.principal, p.host.product, p.host.room)
	})!
	return field(result.as_map(), 'structuredOutput')
}

// Host-only reservation. Never use a model-supplied raw name or endpoint.
// No scripts can query arbitrary tools during initial connection.
pub fn open_connecting_mcp_code(root string, store string, mode string, owner string, host CodeHost,
	catalog McpCatalog, server string, raw string) !CodeSession {
	c := catalog.owner
	if c.principal != host.principal || !host.authorize('session', 'codemode')
		|| !host.authorize('model', 'codemode') || !text_ok(raw, 512, false) {
		return error(mcp_unavailable)
	}
	mut held := []McpServer{}
	mut at := -1
	for peer in c.servers {
		if !c.authorize(c.principal, peer.id, '') { continue }
		if peer.id == server { at = held.len }
		held << peer
	}
	if at < 0 { return error(mcp_unavailable) }
	part := mcp_parts(held)![at]
	ns := 'mcp__' + part
	name := mcp_name(part, raw, false)
	p := McpPending{host, catalog, server, raw, name, ns}
	if !p.granted(host.principal, host.product, host.room) { return error(mcp_unavailable) }
	label := mcp_comment(held[at].name)
	section := 'Namespaces of tools scripts can call; a namespace is not a tool, api("<namespace>") shows its tools:\n- ' +
		ns + ' (connecting: its tools are not listed yet; a call to one by name waits for it): The MCP server "' +
		label + '".'
	tool := CodeTool{
		name:       name
		version:    1
		script:     true
		binding:    digest(json2.Any([json2.Any(server), raw, ns, label]))
		connection: CodeConnection{
			section: section
			inspect: fn [p] () (int, string) {
				state, index := p.snapshot()
				return state, index.fingerprint
			}
		}
		available:  fn [p] (who string, product string, room string) bool {
			return p.granted(who, product, room)
		}
		accept:     fn [p] (value json2.Any) bool {
			return p.accepts(value)
		}
		execute:    fn [p] (binding string, value json2.Any) !json2.Any {
			return p.dispatch(binding, value)
		}
	}
	return open_code_session(root, store, mode, owner, host, [tool])!
}

// Return the connecting line only during the first connection, while
// the script and MCP grants still hold. No tool or network I/O occurs.
pub fn (session CodeSession) connecting_section() !string {
	mut r := session.runner
	r.enter()!
	mut section := ''
	if r.registry.tools.len == 1 && r.allowed(r.state.program) && r.state.phase in [0, 1] {
		tool := r.registry.tools[0]
		if connection := tool.connection {
			if r.registry.current(tool) {
				state, _ := connection.inspect()
				if state == 1 { section = connection.section }
			}
		}
	}
	if !r.leave() || section == '' { return error(code_invalid) }
	return section
}
