module contracts

// Model context may describe only existing deterministic local read skills.
// Even a trusted extension cannot opt itself in with an annotation.
pub fn deferred_read(step string, authorized bool, single bool, native bool, available bool) bool
	ensures
		result == (authorized && single && native && available
			&& (step == 'context.query' || step == 'context.get' || step == 'context.build'
				|| step == 'map.view' || step == 'catalog.compare' || step == 'case.get'
				|| step == 'vroom.read' || step == 'vroom.context' || step == 'vroom.stats'
				|| step == 'vroom.handoff'))
{
	if !authorized || !single || !native || !available { return false }
	return step == 'context.query' || step == 'context.get' || step == 'context.build'
		|| step == 'map.view' || step == 'catalog.compare' || step == 'case.get'
		|| step == 'vroom.read' || step == 'vroom.context' || step == 'vroom.stats'
		|| step == 'vroom.handoff'
}

pub fn tool_selection_access(read bool, write bool, context bool, generate bool) bool
	ensures
		result == (read && write && context && generate)
{
	return read && write && context && generate
}
