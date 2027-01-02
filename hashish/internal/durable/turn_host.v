module durable

// Native, private Durable turn host. The caller binds one authorized
// principal to a validated product root. The wire never supplies code.
import hashish.internal.contracts
import hashish.internal.model { field, str_field, valid_digest }
import json2

const turn_invalid = 'Private turn unavailable'

// authorize is a short, non-reentrant permission check. It can run under
// the session lock or concurrently on several workers. Model, tool and
// hook callbacks run outside the lock and must tolerate replay.
pub struct TurnHost {
pub:
	model          string
	version        int
	steering       string = 'one-at-a-time'
	follow_up      string = 'one-at-a-time'
	sequential     bool
	telemetry      bool // private, bounded recording for this lease only
	authorize      fn (string, string) bool @[required]
	generate       fn (json2.Any) !json2.Any @[required]
	compaction     ?TurnCompaction
	after_tools    ?fn (json2.Any) !json2.Any
	finish_hook    ?fn (json2.Any) !bool
}

pub struct TurnTool {
pub:
	// Optional private identity for a host-managed resource. Availability is
	// live and is never consulted while replaying committed events.
	binding     string
	available   ?fn () bool
	name        string
	version     int
	replay_safe bool
	sequential  bool
	handoff     bool
	terminate   bool
	accept      fn (json2.Any) bool @[required]
	execute     fn (string, json2.Any) !json2.Any @[required]
}

fn (tool TurnTool) visible() bool {
	if available := tool.available { return available() }
	return true
}

struct TurnBindings {
	reply    ?SubReply
	host     TurnHost
	tools    map[string]TurnTool
	manifest json2.Any
}

fn turn_bind(host TurnHost, tools []TurnTool) !TurnBindings {
	if !task_label(host.model) || host.version < 1 || tools.len > 32
		|| (host.after_tools == none) != (host.finish_hook == none) { return error(turn_invalid) }
	boundary := InboxBoundary{at: 'final', steering_mode: host.steering, follow_up_mode: host.follow_up}
	boundary.validate_inbox_boundary()!
	mut indexed := map[string]TurnTool{}
	mut definitions := []json2.Any{}
	for tool in tools {
		if !task_label(tool.name) || tool.name in indexed || !tool.replay_safe || tool.version < 1 {
			return error(turn_invalid)
		}
		indexed[tool.name] = tool
		mut definition := {
			'name': json2.Any(tool.name)
			'version': tool.version
			'sequential': tool.sequential
			'handoff': tool.handoff
			'terminate': tool.terminate
		}
		if tool.binding != '' {
			if !valid_digest(tool.binding) || tool.available == none { return error(turn_invalid) }
			definition['binding'] = tool.binding
		}
		definitions << json2.Any(definition)
	}
	mut manifest := {
		'id': json2.Any(1)
		'turnSession': 1
		'model': host.model
		'version': host.version
		'sequential': host.sequential
		'steeringMode': host.steering
		'followUpMode': host.follow_up
		'afterTools': host.after_tools != none
		'tools': definitions
	}
	if cfg := host.compaction {
		manifest['compaction'] = cfg.manifest()!
		bound := TurnCompaction{...cfg, before: cfg.before.clone()}
		return TurnBindings{host: TurnHost{...host,compaction:bound}, tools: indexed, manifest: json2.Any(manifest)}
	}
	return TurnBindings{host: host, tools: indexed, manifest: json2.Any(manifest)}
}

fn turn_text(value json2.Any) bool {
	return value is string && value.str().trim_space() != '' && task_value(value)
}

struct TurnCall {
	id   string
	name string
	args json2.Any
}

fn (b TurnBindings) calls(value json2.Any) ![]TurnCall {
	if value !is []json2.Any || value.as_array().len !in 1 .. 9 { return error(turn_invalid) }
	mut calls := []TurnCall{}
	mut seen := map[string]bool{}
	for raw in value.as_array() {
		if raw !is map[string]json2.Any { return error(turn_invalid) }
		row := raw.as_map()
		query_keys(row, ['id','name','arguments'])!
		id := str_field(row,'id')
		name := str_field(row,'name')
		args := field(row,'arguments')
		if !task_label(id) || id in seen || name !in b.tools || args !is map[string]json2.Any
			|| !task_value(args) { return error(turn_invalid) }
		seen[id] = true
		calls << TurnCall{id, name, tail_snapshot(args)}
	}
	return calls
}

fn (c TurnCall) block() json2.Any {
	return {'type': json2.Any('toolCall'), 'id': c.id, 'name': c.name, 'arguments': c.args}
}

fn check_tool_answer(raw json2.Any, handoff bool, terminate bool) ! {
	if raw !is map[string]json2.Any || !task_value(raw) { return error(turn_invalid) }
	value := raw.as_map()
	query_keys(value, ['text','handoff','terminate'])!
	if !turn_text(field(value,'text'))
		|| ('handoff' in value && (!handoff || !turn_text(field(value,'handoff'))))
		|| ('terminate' in value && (!terminate || field(value,'terminate') !is bool)) {
		return error(turn_invalid)
	}
}

fn (tool TurnTool) result(id string, raw json2.Any) !json2.Any {
	check_tool_answer(raw, tool.handoff, tool.terminate)!
	return {'id': json2.Any(id), 'result': tail_snapshot(raw)}
}

// Isolated test workers have neither handoff nor termination rights.
pub fn valid_tool_answer(value json2.Any) bool {
	check_tool_answer(value, false, false) or { return false }
	return true
}

struct TurnReply {
	value json2.Any = json2.null
}

fn (b TurnBindings) invoke(call TurnCall, replies chan TurnReply) {
	value := b.execute(call) or {
		replies <- TurnReply{}
		return
	}
	replies <- TurnReply{value}
}

fn (b TurnBindings) execute(call TurnCall) !json2.Any {
	tool := b.tools[call.name]!
	if !b.host.authorize('tool',call.name) || !tool.visible() { return error(turn_invalid) }
	value := tool.execute(call.id, tail_snapshot(call.args)) or { return error(turn_invalid) }
	return tool.result(call.id, value)!
}

// A bad argument anywhere invalidates the entire proposal. Check it
// before saving the model reply and again before dispatch after recovery.
fn (b TurnBindings) preflight(calls []TurnCall) !int {
	mut serial := false
	mut offered := true
	for call in calls {
		tool := b.tools[call.name]!
		serial = serial || tool.sequential
		if !b.host.authorize('tool',call.name) || !tool.visible() || !tool.accept(tail_snapshot(call.args)) {
			offered = false
			break
		}
	}
	mode := contracts.turn_parallel(calls.len, offered, b.host.sequential, serial)
	if mode == 0 { return error(turn_invalid) }
	return mode
}

// Join every dispatched callback, even on partial failure or revocation.
fn (b TurnBindings) round(calls []TurnCall) !json2.Any {
	mode := b.preflight(calls)!
	mut results := []json2.Any{}
	if mode == 1 {
		for call in calls { results << b.execute(call)! }
	} else {
		replies := chan TurnReply{cap: calls.len}
		for call in calls { spawn b.invoke(call, replies) }
		for _ in 0 .. calls.len { results << (<-replies).value }
		if results.any(it is json2.Null) { return error(turn_invalid) }
	}
	return json2.Any(results)
}
