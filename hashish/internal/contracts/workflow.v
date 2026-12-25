module contracts

// A missing evidence array is represented by -1, including when the minimum is 0.
pub const gate_approved = 0
pub const gate_agent = 1
pub const gate_evidence = 2
pub const gate_requirements = 3

pub fn security_decision(assigned bool, evidence int, minimum int, require_clean bool, dirty_catalog bool,
	missing_controls bool) int
	ensures
		(result == 1) == !assigned
		(result == 2) == (assigned && (minimum < 0 || minimum > 50 || evidence < minimum))
		(result == 3) == (assigned && minimum >= 0 && minimum <= 50
			&& evidence >= minimum && require_clean && (dirty_catalog || missing_controls))
		result >= 0 && result <= 3
		(result == 0) == (assigned && minimum >= 0 && minimum <= 50
			&& evidence >= minimum && (!require_clean || (!dirty_catalog && !missing_controls)))
{
	if !assigned {
		return gate_agent
	}
	if minimum < 0 || minimum > 50 || evidence < minimum {
		return gate_evidence
	}
	if require_clean && (dirty_catalog || missing_controls) {
		return gate_requirements
	}
	return gate_approved
}

// Use the same admission decision for discovery and execution. The master
// and security agent must be distinct registered actors.
pub fn workflow_admission(registered bool, master bool, dedicated bool, total int) bool
	ensures
		result == (registered && master && dedicated && total >= 6 && total <= 32)
{
	if total < 6 || total > 32 {
		return false
	}
	return registered && master && dedicated
}

// A validated plan admits one input, context and security gate, one or more
// workers, then a projection and an exit. Count only results that passed their
// rules and whose success was recorded. Peers may run in either order.
pub fn workflow_slot(kind string, completed int, total int) bool
	ensures
		result == (total >= 6 && total <= 32 && ((kind == 'input' && completed == 0)
			|| (kind == 'context' && completed == 1)
			|| (kind == 'security' && completed == 2)
			|| (kind == 'agent' && completed >= 3 && completed < total - 2)
			|| (kind == 'output' && completed == total - 2)
			|| (kind == 'exit' && completed == total - 1)))
{
	if total < 6 || total > 32 || completed < 0 || completed >= total {
		return false
	}
	if completed == 0 {
		return kind == 'input'
	}
	if completed == 1 {
		return kind == 'context'
	}
	if completed == 2 {
		return kind == 'security'
	}
	if completed == total - 1 {
		return kind == 'exit'
	}
	if completed == total - 2 {
		return kind == 'output'
	}
	return kind == 'agent'
}

// At review and at execution the operator must fit the declared or observed
// type. Nonempty has no operand. The other operators require a typed value.
pub fn exit_type_allowed(op string, kind string, matching_operand bool) bool
	ensures
		result == ((op == 'nonempty' && (kind == 'string' || kind == 'object' || kind == 'array'))
			|| (op == 'atLeast' && kind == 'integer' && matching_operand)
			|| (op == 'equals' && matching_operand
				&& (kind == 'integer' || kind == 'boolean' || kind == 'string' || kind == 'object' || kind == 'array')))
{
	sized := kind == 'string' || kind == 'array' || kind == 'object'
	if op == 'nonempty' {
		return sized
	}
	if !matching_operand {
		return false
	}
	if op == 'equals' {
		return sized || kind == 'integer' || kind == 'boolean'
	}
	return op == 'atLeast' && kind == 'integer'
}

// Both planning and execution supply a resolved field and operator. Only
// comparisons have a value. Unknown properties cannot stand in for one.
pub fn exit_criterion_valid(op string, kind string, properties int, has_value bool,
	matching_operand bool) bool
	ensures
		result == ((op == 'nonempty' && properties == 2 && !has_value
			&& (kind == 'string' || kind == 'object' || kind == 'array'))
			|| (properties == 3 && has_value && matching_operand
				&& ((op == 'atLeast' && kind == 'integer')
					|| (op == 'equals' && (kind == 'integer' || kind == 'boolean'
						|| kind == 'string' || kind == 'object' || kind == 'array')))))
		!result || has_value == (op != 'nonempty')
{
	if op == 'nonempty' {
		if properties != 2 || has_value { return false }
	} else if properties != 3 || !has_value {
		return false
	}
	return exit_type_allowed(op, kind, matching_operand)
}

// The inbox, routed graph, projected output and exit verdict must agree.
pub fn workflow_can_release(total int, completed int, fields int, exit_approved bool,
	pending int, r RouteReceipt) bool
	ensures
		result == (total >= 6 && total <= 32 && completed == total && r.recorded == total && fields > 0
			&& exit_approved && pending == 0 && r.groups_valid && r.planned != 0
			&& (r.workers & ~r.planned) == 0 && (r.targets & ~r.workers) == 0
			&& (r.targets == 0 || r.selected != 0) && (r.selected | r.inactive) == r.targets
			&& (r.selected & r.inactive) == 0 && r.delivered == r.selected
			&& r.completed == (r.planned & ~r.inactive))
		!result || (r.completed & ~r.workers) == (r.planned & ~r.workers)
		!result || (r.completed & r.targets) == r.delivered
		!result || (pending == 0 && exit_approved && fields > 0 && completed == total
			&& completed == r.recorded)
{
	if pending != 0 || completed != total || completed != r.recorded || fields <= 0 || !exit_approved {
		return false
	}
	return completed >= 6 && completed <= 32 && route_reviewed(r)
}

// The JSON adapter rejects non-integers and unsafe conversions first. Keep
// comparisons on exact integers, including negative thresholds and zero.
pub fn exit_integer_passes(op string, actual i64, expected i64) bool
	ensures
		result == ((op == 'atLeast' && actual >= expected) || (op == 'equals' && actual == expected))
{
	if op == 'equals' {
		return actual == expected
	}
	return op == 'atLeast' && actual >= expected
}
