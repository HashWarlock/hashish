module contracts

// Each validated node gets one bit. The policy limit includes bit 31.
pub fn graph_node_bit(index int) u32
	requires
		index >= 0 && index < 32
	ensures
		result != 0
		(result & (result - 1)) == 0
		(result >> index) == 1
{
	return u32(1) << index
}

// Fold a dependency and its transitive predecessors into this node's closure.
// A join preserves both branches and cannot introduce an unrelated ancestor.
pub fn graph_join(ancestors u32, dependency u32, inherited u32) u32
	ensures
		(result & ancestors) == ancestors
		(result & dependency) == dependency
		(result & inherited) == inherited
		(result & ~(ancestors | dependency | inherited)) == 0
{
	return ancestors | dependency | inherited
}

// A binding must point to exactly one ancestor. Input fields have known
// types. Traversal beyond an input field requires a container.
pub fn graph_binding(ancestors u32, source u32, input u32, depth int, kind string,
	type_matches bool) (upstream bool, allowed bool)
	ensures
		upstream == (source != 0 && (source & (source - 1)) == 0 && (ancestors & source) == source)
		allowed == (upstream && depth > 0 && (source != input
			|| (depth <= 2 && kind != '' && type_matches)
			|| (depth > 2 && (kind == 'object' || kind == 'array'))))
{
	if source == 0 || (source & (source - 1)) != 0 || (ancestors & source) == 0 {
		return false, false
	}
	if depth < 1 {
		return true, false
	}
	if source != input {
		return true, true
	}
	if depth > 2 {
		return true, kind == 'array' || kind == 'object'
	}
	return true, kind != '' && type_matches
}

pub struct PlanGates {
pub:
	input    u32
	context  u32
	security u32
	workers  u32
	output   u32
}

// A step can add exactly one fresh node after all its ancestors. A cycle or
// repeat makes no progress. A ready node that bypasses a gate fails review.
pub fn graph_advance(g PlanGates, kind string, placed u32, node u32, ancestors u32) (next u32, bypass bool)
	requires
		node != 0 && (node & (node - 1)) == 0
	ensures
		(next & placed) == placed
		next == placed || (next ^ placed) == node
		next == placed || (ancestors & placed) == ancestors
		next == placed || (node & ancestors) == 0
		!bypass || next == placed
		(next == placed && !bypass) == ((placed & node) != 0 || (ancestors & ~placed) != 0)
		(next != placed) == ((placed & node) == 0 && (ancestors & ~placed) == 0
			&& ((kind == 'input' && ancestors == 0)
				|| (kind == 'context' && g.input != 0 && (ancestors & g.input) == g.input)
				|| (kind == 'security' && g.context != 0 && (ancestors & g.context) == g.context)
				|| (kind == 'agent' && g.security != 0 && (ancestors & g.security) == g.security)
				|| (kind == 'output' && g.workers != 0 && (ancestors & g.workers) == g.workers)
				|| (kind == 'exit' && g.output != 0 && (ancestors & g.output) == g.output)))
{
	if (placed & node) != 0 || (placed & ancestors) != ancestors {
		return placed, false
	}
	mut needed := u32(0)
	if kind == 'context' {
		needed = g.input
	} else if kind == 'security' {
		needed = g.context
	} else if kind == 'agent' {
		needed = g.security
	} else if kind == 'output' {
		needed = g.workers
	} else if kind == 'exit' {
		needed = g.output
	}
	valid := (kind == 'input' && ancestors == 0)
		|| (needed != 0 && (needed & ~ancestors) == 0)
	if !valid {
		return placed, true
	}
	return placed | node, false
}

pub struct PlanWorker {
pub:
	registered bool
	master     bool
	security   bool
	granted    bool
	known      bool
	steps      int
	writes     bool
}

pub const worker_allowed = 0
pub const worker_unavailable = 1
pub const worker_unknown_skill = 2
pub const worker_invalid_steps = 3
pub const worker_invalid_context = 4

// The broker rechecks live denials before each invocation. Planning also
// requires a dedicated, explicitly granted worker and a read-only skill.
pub fn graph_worker_decision(worker PlanWorker, kind string, first string) int
	ensures
		(result == 0) == (worker.registered && !worker.master && !worker.security
			&& worker.granted && worker.known && worker.steps >= 1 && worker.steps <= 2
			&& !worker.writes && (kind == 'agent'
			|| (kind == 'context' && worker.steps == 1 && first == 'context.build')))
{
	if worker.master || worker.security || !worker.registered || !worker.granted {
		return worker_unavailable
	}
	if !worker.known {
		return worker_unknown_skill
	}
	if worker.steps < 1 || worker.steps > 2 || worker.writes {
		return worker_invalid_steps
	}
	if kind != 'agent' && (kind != 'context' || worker.steps != 1 || first != 'context.build') {
		return worker_invalid_context
	}
	return worker_allowed
}
