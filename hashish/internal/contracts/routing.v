module contracts

// A switch scans in registry order. The first match (including an explicit
// final default) wins. Zero remains a rejection if no case matched.
pub fn route_pick(previous u32, candidate u32, matches bool) u32
	requires
		previous == 0 || (previous & (previous - 1)) == 0
		candidate != 0 && (candidate & (candidate - 1)) == 0
	ensures
		previous == 0 || result == previous
		previous != 0 || !matches || result == candidate
		previous != 0 || matches || result == 0
		result == 0 || (result & (result - 1)) == 0
{
	if previous != 0 || !matches {
		return previous
	}
	return candidate
}

// Only a reviewed worker may become a destination. A switch cannot make
// a mandatory gate optional or remove a worker from an unrelated group.
pub fn route_partition(workers u32, group u32, selected u32) (valid bool, inactive u32)
	ensures
		valid == (selected != 0 && (selected & (selected - 1)) == 0
			&& (group & selected) == selected && (group & workers) == group)
		!valid || (inactive | selected) == group
		(inactive & selected) == 0
		(inactive & ~workers) == 0
		valid || inactive == 0
{
	if selected == 0 || (selected & (selected - 1)) != 0 || (group & selected) != selected
		|| (group & ~workers) != 0 {
		return false, 0
	}
	return true, group & ~selected
}

// Only the output join can discharge a dependency on an unselected worker.
// The node itself must be fresh and active. Zero denotes an unknown node.
pub fn route_ready(node u32, needs u32, completed u32, inactive u32, output bool) bool
	ensures
		result == (node != 0 && (node & (node - 1)) == 0
			&& (node & (completed | inactive)) == 0
			&& ((needs & ~completed) == 0 || (output && (needs & ~(completed | inactive)) == 0)))
		!result || output || (needs & completed) == needs
		!result || (needs & ~inactive & ~completed) == 0
{
	if node == 0 || (node & (node - 1)) != 0 || (node & (completed | inactive)) != 0 {
		return false
	}
	missing := needs & ~completed
	return missing == 0 || (output && (missing & inactive) == missing)
}

// Every message needs a newly selected destination and an approved source.
// The engine checks the live broker grant and target argument schema as well.
pub fn route_delivery(target u32, selected u32, delivered u32, source_done bool, bound bool) bool
	ensures
		result == (source_done && bound && target != 0 && (target & (target - 1)) == 0
			&& (target & selected) == target && (target & delivered) == 0)
{
	return source_done && bound && target != 0 && (target & (target - 1)) == 0
		&& (target & selected) != 0 && (target & delivered) == 0
}

// Complete exactly the active plan. An inactive target cannot satisfy a
// delivery, appear in completed steps, or substitute for a mandatory node.
pub fn route_complete(planned u32, targets u32, selected u32, inactive u32, delivered u32,
	completed u32) bool
	ensures
		result == (planned != 0 && (targets & ~planned) == 0 && (targets == 0 || selected != 0)
			&& (selected | inactive) == targets && (selected & inactive) == 0
			&& delivered == selected && completed == (planned & ~inactive))
		!result || (completed & inactive) == 0
		!result || (completed & targets) == delivered
		!result || (completed & ~targets) == (planned & ~targets)
{
	if planned == 0 || (targets & planned) != targets || (targets != 0 && selected == 0)
		|| (selected | inactive) != targets
		|| (selected & inactive) != 0 {
		return false
	}
	return delivered == selected && completed == (planned & ~inactive)
}
