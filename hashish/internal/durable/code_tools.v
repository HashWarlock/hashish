module durable

// Pi durable/src/harness/agent.ts and durable/src/codemode/codemode.ts.
// A trusted embedding application owns the registry and the principal.
// Code, tool arguments and approval receipts cannot grant capabilities.
import hashish.internal.contracts
import hashish.internal.model { digest, valid_digest, valid_principal }
import hashish.internal.roomfs
import json2
import strings

pub struct CodeHost {
pub:
	principal string
	product   string
	room      string
	authorize fn (string, string) bool @[required]
}

const code_discovery = 'pi.codemode.api'

// Internal connection readiness is distinct from approval. Only a
// catalog-bound script tool may request a durable first-connect wait.
struct CodeConnection {
	section string
	inspect fn () (int, string) @[required]
}

pub struct CodeTool {
	// Only a native code-mode adapter may bind the api() global.
	discovery bool
	connection ?CodeConnection
pub:
	name        string
	version     int
	model       bool
	script      bool
	gated       bool
	replay_safe bool
	// Optional live binding for broker-issued offers. The public manifest
	// stores its digest only. Recheck before returning even a cached result.
	binding string
	image_output bool
	available ?fn (string, string, string) bool
	accept      fn (json2.Any) bool               @[required]
	execute     fn (string, json2.Any) !json2.Any @[required]
}

struct CodeRegistry {
	host     CodeHost
	tools    []CodeTool
	manifest json2.Any
	scope    string
}

fn code_registry(host CodeHost, tools []CodeTool, name string, owner string) !CodeRegistry {
	if !valid_principal(host.principal) || !roomfs.valid_product(host.product)
		|| !roomfs.valid_room(host.room) || tools.len !in 1 .. 33 {
		return error(code_invalid)
	}
	mut names := map[string]bool{}
	mut definitions := []json2.Any{}
	for t in tools {
		if !task_label(t.name) || t.name in names || t.name == 'codemode'
			|| (t.name.starts_with('pi.codemode.') && !t.discovery)
			|| (t.discovery && (t.name != code_discovery || !t.script || t.model || t.binding == ''))
			|| t.version <= 0 || (!t.model && !t.script) {
			return error(code_invalid)
		}
		if t.connection != none && (tools.len != 1 || !t.script || t.model || t.gated
			|| t.replay_safe || t.discovery || t.binding == '') {
			return error(code_invalid)
		}
		names[t.name] = true
		// Replay safety is stored with each intent. A restarted host may
		// tighten it, but may never make a recorded unsafe intent safe.
		mut definition := {
			'name':    json2.Any(t.name)
			'version': t.version
			'model':   t.model
			'script':  t.script
			'gated':   t.gated
		}
		if t.available != none || t.binding != '' {
			if t.available == none || !valid_digest(t.binding) { return error(code_invalid) }
			definition['binding'] = t.binding
		}
		if t.connection != none { definition['connection'] = true }
		if t.image_output {
			if t.binding == '' || !t.script { return error(code_invalid) }
			definition['imageOutput'] = true
		}
		definitions << json2.Any(definition)
	}
	manifest := json2.Any({
		'id':         json2.Any(1)
		'vroomCode':  1
		'store':      name
		'storeOwner': owner
		'principal':  host.principal
		'product':    host.product
		'room':       host.room
		'tools':      definitions
	})
	return CodeRegistry{host, tools.clone(), manifest, digest(manifest)}
}

// See packages/codemode/src/names.ts. Never pick the first of two
// approximate matches. Direct model calls must use the exact name.
fn code_comparable(name string) string {
	return name.to_lower().bytes().filter(it.is_alnum()).bytestr()
}

fn code_identifier(name string) string {
	mut b := strings.new_builder(name.len)
	for i, ch in name {
		b.write_u8(if code_word(ch) && (i > 0 || !ch.is_digit()) { ch } else { u8(95) })
	}
	return b.str()
}

fn (r CodeRegistry) resolve(name string, nested bool) !int {
	mut found := -1
	wanted := code_comparable(name)
	for i, t in r.tools {
		if nested && !t.script { continue }
		if t.name == name { return i }
		if nested && !t.discovery && t.connection == none && name != code_discovery && wanted == code_comparable(t.name) {
			found = if found == -1 { i } else { -2 }
		}
	}
	if found < 0 { return error(code_invalid) }
	return found
}

struct CodeProgram {
	input   json2.Any
	request string
	name    string
	nested  bool
	plan    CodePlan
	tools   []int
	binding string
}

fn (r CodeRegistry) compile(request string, name string, args json2.Any) !CodeProgram {
	if !task_label(request) { return error(code_invalid) }
	plan := code_plan(name, args)!
	nested := name == 'codemode'
	mut selected := []int{}
	for call in plan.calls {
		i := r.resolve(call.name, nested)!
		t := r.tools[i]
		if !contracts.code_admit(nested, t.model, t.script, true, true) {
			return error(code_invalid)
		}
		selected << i
	}
	if plan.display > 0 && !r.tools[selected[plan.display - 1]].image_output {
		return error(code_invalid)
	}
	input := json2.Any({
		'scope':     json2.Any(r.scope)
		'request':   request
		'name':      name
		'arguments': tail_snapshot(args)
	})
	return CodeProgram{input, request, name, nested, plan, selected, digest(input)}
}

// The smaller task_value budget still applies to durable script records.
// The host may handle binary blocks outside of that journal.
pub fn bounded_code_payload(value json2.Any) bool {
	mut budget := JsonlBudget{bytes: 28 * 1024 * 1024, values: 65536}
	return budget.accepts(value, 0)
}

fn (r CodeRegistry) current(t CodeTool) bool {
	if check := t.available {
		return check(r.host.principal, r.host.product, r.host.room)
	}
	return t.binding == ''
}

fn (r CodeRegistry) allowed(p CodeProgram) bool {
	if !r.host.authorize('session', 'codemode') { return false }
	if p.request == '' { return true }
	offered := r.host.authorize('model', p.name)
	if !offered { return false }
	for i in p.tools {
		t := r.tools[i]
		grant := if p.nested { r.host.authorize('script', t.name) } else { offered }
		if !r.current(t) || !contracts.code_admit(p.nested, t.model, t.script, offered, grant) { return false }
	}
	return true
}

// A hint is visible only when both the script and its target are granted.
// Never reveal names from a disabled or unauthorized registry.
fn (r CodeRegistry) direct_error(name string) string {
	i := r.resolve(name, false) or { return code_invalid }
	t := r.tools[i]
	if t.discovery || t.model || !t.script || !r.host.authorize('session', 'codemode')
		|| !r.host.authorize('model', 'codemode') || !r.host.authorize('script', t.name) || !r.current(t) {
		return code_invalid
	}
	return 'Tool ' + t.name + ' is not available as a direct tool call: call it from a codemode script, as ' +
		'\x60await tools.' + code_identifier(t.name) + '(args)\x60'
}
