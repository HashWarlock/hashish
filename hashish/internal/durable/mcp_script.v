module durable

// Script tools of one authorized MCP catalog. See Pi's mcp/worker.ts and
// harness/agent-tools.ts. The catalog remains owned by the caller.
import hashish.internal.contracts
import hashish.internal.model { digest, encode, field, str_field }
import json2

const mcp_things = 'pi__things__workspace__things'

struct McpScript {
	catalog McpCatalog
	host    CodeHost
	index   McpIndex
	names   []string
}

fn (catalog McpCatalog) script_index(revision string) !McpIndex {
	c := catalog.owner
	c.gate.lock()
	defer { c.gate.unlock() }
	if c.closed || c.invalidated || c.busy || revision == '' || c.index.revision != revision {
		return error(mcp_unavailable)
	}
	return c.index
}

// Both script gates and both MCP grants apply to discovery. The session
// runner also checks the grant for api() or the Things list itself.
fn (s McpScript) permits(name string) bool {
	item := s.index.tools[name] or { return false }
	c := s.catalog.owner
	same := s.host.principal == c.principal
	session := same && s.host.authorize('session', 'codemode')
	offered := session && s.host.authorize('model', 'codemode')
	script := offered && s.host.authorize('script', name)
	server := script && c.authorize(c.principal, item.server, '')
	tool := server && c.authorize(c.principal, item.server, item.raw)
	live := if _ := s.catalog.script_index(s.index.revision) { true } else { false }
	return contracts.mcp_script_visible(live, same, session, offered, script, server, tool)
}

fn (s McpScript) available(name string, principal string, product string, room string) bool {
	if principal != s.host.principal || product != s.host.product || room != s.host.room {
		return false
	}
	if name !in [code_discovery, mcp_things] { return s.permits(name) }
	for offered in s.names {
		if !s.permits(offered) { return false }
	}
	return s.names.len > 0
}

fn (s McpScript) accepts(name string, args json2.Any) bool {
	if args !is map[string]json2.Any { return false }
	if name == mcp_things { return args.len == 0 }
	if name == code_discovery {
		namespace := str_field(args, 'namespace')
		if args.len != 1 || !task_label(namespace) { return false }
		for visible in s.names {
			if 'mcp__' + s.index.tools[visible].part == namespace { return true }
		}
		return false
	}
	tool := s.index.tools[name] or { return false }
	mcp_arguments(tool, encode(args)) or { return false }
	return true
}

fn (s McpScript) invoke(name string, args json2.Any) !json2.Any {
	if !s.accepts(name, args) || !s.available(name, s.host.principal, s.host.product, s.host.room) {
		return error(mcp_unavailable)
	}
	if name !in [code_discovery, mcp_things] {
		host := s.host
		reply := s.catalog.checked_call(s.index.revision, name, encode(args), fn [host, name] () bool {
			return host.authorize('session', 'codemode') && host.authorize('model', 'codemode')
				&& host.authorize('script', name)
		})!
		return field(reply.as_map(), 'structuredOutput')
	}
	// Re-list over the bound transport so an unannounced rename or policy
	// change cannot turn an old script's discovery into a new grant.
	mut c := s.catalog.owner
	previous := c.begin(true, s.index.revision)!
	mut ok := false
	defer { c.finish(ok) }
	index := c.scan(previous, true)!
	mut result := json2.Any(json2.null)
	if name == code_discovery {
		result = s.describe(str_field(args.as_map(), 'namespace'))!
	} else {
		result = s.things()
	}
	ok = c.granted(index) && c.current() && task_value(result)
	if !ok { return error(mcp_unavailable) }
	return result
}

// Resolve ownership by immutable id, never by a display name. The order
// is the host's hold order, including duplicate labels. Only servers with
// at least one script-visible tool have a row here.
fn (s McpScript) things() json2.Any {
	mut by_server := map[string]string{}
	for name in s.names {
		tool := s.index.tools[name]
		by_server[tool.server] = 'mcp__' + tool.part
	}
	mut rows := []json2.Any{}
	for peer in s.catalog.owner.servers {
		namespace := by_server[peer.id] or { continue }
		rows << json2.Any({
			'name':    json2.Any(peer.name)
			'toolsIn': namespace
		})
	}
	return rows
}

// Pin the host-filtered declarations, private routing and approval scope
// in the durable manifest. A fresh process can restore identical bindings
// after negotiating a new revision. No revision is taken from the model.
pub fn open_mcp_code_session(root string, store string, mode string, owner string, host CodeHost,
	catalog McpCatalog, revision string) !CodeSession {
	if host.principal != catalog.owner.principal || !host.authorize('session', 'codemode')
		|| !host.authorize('model', 'codemode') {
		return error(mcp_unavailable)
	}
	index := catalog.script_index(revision)!
	view := McpScript{ catalog: catalog, host: host, index: index }
	mut names := []string{}
	for row in index.rows {
		name := str_field(row.as_map(), 'name')
		if view.permits(name) { names << name }
	}
	if names.len == 0 || names.len > 30 { return error(mcp_unavailable) }
	scope := McpScript{ ...view, names: names.clone() }
	binding := digest(json2.Any({
		'catalog': json2.Any(index.fingerprint)
		'grants':  names.map(json2.Any(it))
	}))
	mut tools := []CodeTool{}
	names << code_discovery
	names << mcp_things
	for name in names {
		tools << CodeTool{
			name:        name
			version:     1
			script:      true
			discovery:   name == code_discovery
			replay_safe: name in [code_discovery, mcp_things]
			binding:     binding
			available:   fn [scope, name] (principal string, product string, room string) bool {
				return scope.available(name, principal, product, room)
			}
			accept:      fn [scope, name] (value json2.Any) bool {
				return scope.accepts(name, value)
			}
			execute:     fn [scope, name] (_ string, value json2.Any) !json2.Any {
				return scope.invoke(name, value)
			}
		}
	}
	catalog.script_index(revision)!
	return open_code_session(root, store, mode, owner, host, tools)!
}
