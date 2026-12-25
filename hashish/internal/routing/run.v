module routing

import hashish.internal.contracts
import hashish.internal.model { field }
import hashish.internal.schema { schema_type }
import hashish.internal.security { outcome_integer, outcome_matches }
import json2
import math.bits as bitops

fn (c Condition) matches(data map[string]json2.Any) !bool {
	if c.key == '' { return true }
	value := field(data, c.key)
	if !schema_type(value, c.kind) || (c.kind == 'integer' && !outcome_integer(value)) {
		return error('Missing or invalid route condition field')
	}
	if c.kind == 'integer' {
		return contracts.exit_integer_passes(c.op, value.i64(), c.expected.i64())
	}
	return outcome_matches(c.op, c.expected, value)
}

fn (g Group) choose(bits map[string]u32, data json2.Any) !Edge {
	if data !is map[string]json2.Any { return error('Invalid edge source result') }
	mut chosen := u32(0)
	mut index := -1
	for i, edge in g.edges {
		// Do not evaluate later predicates after a successful case.
		matched := chosen == 0 && edge.condition.matches(data.as_map())!
		next := contracts.route_pick(chosen, bits[edge.target], matched)
		if next != chosen { index = i }
		chosen = next
	}
	if index < 0 { return error('No matching workflow edge') }
	return g.edges[index]
}

// Per-invocation state, never stored on the reviewed plan. A bit in inactive
// is distinct from a completed node and has no result or success event.
pub struct Run {
	table Table
mut:
	chosen    map[string]Edge
	selected  u32
	inactive  u32
	delivered u32
	completed u32
}

pub fn (t Table) start() Run {
	return Run{ table: t }
}

pub fn (r Run) skipped(id string) bool {
	return (r.table.bits[id] & r.inactive) != 0
}

pub fn (r Run) ready(id string, needs []string, output bool) bool {
	bit := r.table.bits[id]
	mut required := u32(0)
	for dep in needs {
		dependency := r.table.bits[dep] or { return false }
		required |= dependency
	}
	return contracts.route_ready(bit, required, r.completed, r.inactive, output)
		&& ((bit & r.table.targets) == 0 || id in r.chosen)
}

pub fn (r Run) incoming(id string) ?Edge {
	return r.chosen[id] or { none }
}

pub fn (mut r Run) accept(edge Edge, id string, agent string, skill string) ! {
	bit := r.table.bits[id]
	source_done := (r.completed & r.table.bits[edge.source]) != 0
	bound := id == edge.target && agent == edge.agent && skill == edge.skill
		&& id in r.chosen && r.chosen[id].id == edge.id
	if !contracts.route_delivery(bit, r.selected, r.delivered, source_done, bound) {
		return error('Unauthorized or repeated edge delivery')
	}
	r.delivered |= bit
}

// Call only after the security agent has approved the outcome and the node
// success event is durable. A failed selection terminates the workflow.
pub fn (mut r Run) record(id string, data json2.Any) !Edge {
	bit := r.table.bits[id]
	fresh, next := contracts.route_record(bit, r.table.all, r.table.targets, r.inactive,
		r.delivered, r.completed)
	if !fresh {
		return error('Invalid routed workflow completion')
	}
	if group := r.table.groups[id] {
		edge := group.choose(r.table.bits, data)!
		selected := r.table.bits[edge.target]
		valid, inactive := contracts.route_partition(r.table.workers, group.targets, selected)
		if !valid || (group.targets & (r.selected | r.inactive)) != 0 {
			return error('Invalid workflow switch')
		}
		r.selected |= selected
		r.inactive |= inactive
		r.chosen[edge.target] = edge
		r.completed = next
		return edge
	}
	r.completed = next
	return Edge{}
}

fn (r Run) groups_valid() bool {
	for _, group in r.table.groups {
		valid, inactive := contracts.route_partition(r.table.workers, group.targets,
			r.selected & group.targets)
		if !valid || inactive != (r.inactive & group.targets) { return false }
	}
	return true
}

pub fn (r Run) receipt() contracts.RouteReceipt {
	return contracts.RouteReceipt{
		groups_valid: r.groups_valid()
		recorded:     bitops.ones_count_32(r.completed)
		planned:      r.table.all
		workers:      r.table.workers
		targets:      r.table.targets
		selected:     r.selected
		inactive:     r.inactive
		delivered:    r.delivered
		completed:    r.completed
	}
}

pub fn (r Run) complete() bool {
	return contracts.route_reviewed(r.receipt())
}
