module contracts

// A portfolio read or layout edit never accepts a browser-selected scope.
// Other operations target exactly one source. Paths, principals, policy
// digests and skill names stay host-side.
pub fn map_operation(tool string, fields int, has_args bool, has_product bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (has_args && fields == 2 && tool == 'map.view')
		(result == 4) == (has_args && fields == 2 && tool == 'map.layout')
		(result == 2) == (has_args && fields == 3 && has_product
			&& (tool == 'context.build' || tool == 'context.get' || tool == 'vroom.stats' || tool == 'vroom.read' || tool == 'vroom.context' || tool == 'vroom.handoff'))
		(result == 3) == (has_args && fields == 3 && has_product
			&& (tool == 'vroom.write' || tool == 'vroom.generate' || tool == 'vroom.run' || tool == 'map.comment' || tool == 'map.review' || tool == 'case.open'
				|| tool == 'case.message' || tool == 'case.decide' || tool == 'case.close'
				|| tool == 'memory.record'))
{
	if !has_args { return 0 }
	if fields == 2 && tool == 'map.view' { return 1 }
	if fields == 2 && tool == 'map.layout' { return 4 }
	if fields != 3 || !has_product { return 0 }
	if tool == 'context.build' || tool == 'context.get' || tool == 'vroom.stats' || tool == 'vroom.read' || tool == 'vroom.context' || tool == 'vroom.handoff' { return 2 }
	if tool == 'vroom.write' || tool == 'vroom.generate' || tool == 'vroom.run' || tool == 'map.comment' || tool == 'map.review' || tool == 'case.open'
		|| tool == 'case.message' || tool == 'case.decide' || tool == 'case.close'
		|| tool == 'memory.record' {
		return 3
	}
	return 0
}

pub fn map_admission(workflow_only bool, view bool, granted bool, lifecycle bool, case_read bool) bool
	ensures
		result == (!workflow_only && view && granted && (!lifecycle || case_read))
{
	if workflow_only || !view || !granted { return false }
	return !lifecycle || case_read
}
