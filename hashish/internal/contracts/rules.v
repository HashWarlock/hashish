module contracts

pub const max_rules_for_node = 128

// Packs are mandatory for workflows and otherwise have no execution target.
pub fn security_pack_count_valid(active bool, count int) bool
	ensures
		result == ((!active && count == 0) || (active && count >= 1 && count <= 16))
{
	if !active {
		return count == 0
	}
	return count > 0 && count <= 16
}

// Start at zero. Only the next passing check can extend the accepted prefix.
// A failed, duplicated or skipped check leaves a permanent rejection (-1).
pub fn checks_advance(required int, approved int, index int, passed bool) (next int, complete bool)
	ensures
		next == -1 || (next >= 1 && next <= required)
		next == -1 || (passed && index == approved && next - 1 == approved)
		next != -1 || !passed || approved < 0 || approved >= required || index != approved
		complete == (next > 0 && next == required)
{
	if !passed || approved < 0 || approved >= required || index != approved {
		return -1, false
	}
	count := approved + 1
	return count, count == required
}

// A compiled rule list must cover exactly the reviewed node and its security agent.
pub fn ruleset_bound(expected int, available int, same_agent bool, same_target bool, same_outcome bool) bool
	ensures
		!result || (same_agent && same_target && same_outcome)
		!result || (available >= 1 && available <= 128 && available == expected)
		result || !same_agent || !same_target || !same_outcome || expected < 1 || expected > 128 || expected != available
{
	return same_agent && same_target && same_outcome && expected > 0 && expected <= max_rules_for_node
		&& available == expected
}

// The private compilation digest must match both the declaration and the
// current canonical manifest. Hashing and string equality are adapter facts.
pub fn ruleset_committed(pinned string, declared_matches bool, content_matches bool) bool
	ensures
		result == (pinned != '' && declared_matches && content_matches)
{
	return pinned != '' && declared_matches && content_matches
}

// Equality with the reviewed identifier and canonical predicate is measured
// at this position by the adapter. Every valid check has op, path and at
// most one value. Only a bound slot can advance the accepted prefix.
pub fn reviewed_rule_slot(required int, approved int, index int, id string, same_id bool,
	properties int, same_predicate bool) int
	ensures
		result == -1 || (result == index && index == approved && index >= 0 && index < required)
		result == -1 || (required >= 1 && required <= 128)
		result == -1 || (id != '' && same_id)
		result == -1 || ((properties == 2 || properties == 3) && same_predicate)
		result != -1 || required < 1 || required > 128 || approved < 0 || approved >= required
			|| index != approved || id == '' || !same_id || properties < 2 || properties > 3
			|| !same_predicate
{
	if required > max_rules_for_node || approved < 0 || approved >= required || index != approved {
		return -1
	}
	if id == '' || !same_id || properties < 2 || properties > 3 || !same_predicate {
		return -1
	}
	return index
}

// Reconcile the final check with both counts. An early completion flag,
// a rejected prefix and a vacuous ruleset all fail closed.
pub fn ruleset_complete(required int, available int, approved int, complete bool) bool
	ensures
		result == (complete && required >= 1 && required <= 128 && required == available
			&& approved == required)
{
	return complete && approved == required && available == required && required > 0
		&& required <= max_rules_for_node
}

// Checks that consume workflow state can only target a complete record or exit.
pub fn contextual_check_allowed(op string, kind string, path string, props int) bool
	ensures
		result == (path == '$' && props == 2 && ((op == 'recordedSteps' && kind == 'exit')
			|| (op == 'pageMatch' && kind == 'output')
			|| (op == 'evidenceMatch' && (kind == 'agent' || kind == 'output'))))
{
	if props != 2 || path != '$' {
		return false
	}
	if op == 'recordedSteps' {
		return kind == 'exit'
	}
	if op == 'pageMatch' {
		return kind == 'output'
	}
	return op == 'evidenceMatch' && (kind == 'agent' || kind == 'output')
}

// Keep the validated JSON integer wide until the threshold comparison.
pub fn outcome_limit_valid(op string, limit i64) bool
	ensures
		result == (limit >= 1 && ((op == 'maxBytes' && limit <= 16777216)
			|| (op == 'minItems' && limit <= 65536)))
{
	if limit <= 0 {
		return false
	}
	if op == 'maxBytes' {
		return limit <= 16777216
	}
	return op == 'minItems' && limit <= 65536
}

pub fn measured_outcome_matches(op string, limit i64, actual int) bool
	ensures
		result == (actual >= 0 && limit >= 1
			&& ((op == 'maxBytes' && actual <= limit && limit <= 16777216)
				|| (op == 'minItems' && actual >= limit && limit <= 65536)))
{
	if !outcome_limit_valid(op, limit) || actual < 0 {
		return false
	}
	if op == 'maxBytes' {
		return actual <= limit
	}
	return actual >= limit
}
