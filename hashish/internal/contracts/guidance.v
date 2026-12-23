module contracts

pub fn guidance_search(query_bytes int, limit int) bool
	ensures
		result == (query_bytes >= 0 && query_bytes <= 256 && limit >= 1 && limit <= 100)
{
	if query_bytes < 0 || query_bytes > 256 { return false }
	return limit > 0 && limit <= 100
}

pub fn guidance_inputs(stage string, kind string, outcome_bytes int, facts int) bool
	ensures
		result == ((stage == 'plan' || stage == 'design' || stage == 'build' || stage == 'verify'
			|| stage == 'release' || stage == 'operate' || stage == 'respond' || stage == 'retire')
			&& (kind == 'input' || kind == 'context' || kind == 'security' || kind == 'agent'
			|| kind == 'output' || kind == 'exit' || kind == 'handoff')
			&& outcome_bytes >= 1 && outcome_bytes <= 4096 && facts >= 0 && facts <= 64)
{
	if facts < 0 || facts > 64 || outcome_bytes <= 0 || outcome_bytes > 4096 { return false }
	known_stage := stage == 'plan' || stage == 'design' || stage == 'build' || stage == 'verify'
		|| stage == 'release' || stage == 'operate' || stage == 'respond' || stage == 'retire'
	return known_stage && (kind == 'input' || kind == 'context' || kind == 'security'
		|| kind == 'agent' || kind == 'output' || kind == 'exit' || kind == 'handoff')
}

// -1 rejects an invalid or exhausted pass, 0 denotes convergence and 1
// requests another pass. Only a growing set can re-enter the loop.
pub fn guidance_step(before int, after int, round int) int
	ensures
		result >= -1 && result <= 1
		(result == 0) == (before >= 0 && after == before && round >= 1 && round <= 8)
		(result == 1) == (before >= 0 && after > before && round >= 1 && round < 8)
{
	if before < 0 || after < before || round <= 0 || round > 8 { return -1 }
	if before == after { return 0 }
	if round == 8 { return -1 }
	return 1
}

// Stage and node anchors survive a flood of extra topics. A conditional
// control needs a matching signal even at a relevant lifecycle stage.
pub fn guidance_priority(anchor bool, stage bool, direct bool, inferred bool) int
	ensures
		result >= 0 && result <= 4
		(result == 4) == anchor
		(result == 3) == (!anchor && stage && (direct || inferred))
		(result == 2) == (!anchor && !stage && direct)
		(result == 1) == (!anchor && !stage && !direct && inferred)
		(result == 0) == (!anchor && !direct && !inferred)
{
	if anchor { return 4 }
	if !direct && !inferred { return 0 }
	if stage { return 3 }
	if direct { return 2 }
	return 1
}

// Within a priority, an explicit objective comes before a citation from
// reference text. Neither can outrank the stage or node responsibilities.
pub fn guidance_citation(priority int, objective bool, fact bool) (level int, order int)
	ensures
		level >= 0 && level <= 4 && order >= 0 && order <= 2
		(level == 4) == (priority == 4)
		(priority >= 0 && priority < 4 && (objective || fact)) == (level == 3 && order > 0)
		(order == 2) == (priority >= 0 && priority < 4 && objective)
		(order == 1) == (priority >= 0 && priority < 4 && !objective && fact)
		priority < 0 || priority > 4 || objective || fact || level == priority
{
	if priority < 0 || priority > 4 { return 0, 0 }
	if priority == 4 { return 4, 0 }
	if objective { return 3, 2 }
	if fact { return 3, 1 }
	return priority, 0
}

pub fn guidance_take(priority int, already_selected bool, count int) bool
	ensures
		result == (priority > 0 && priority <= 4 && !already_selected && count >= 0 && count < 8)
		!result || (count + 1 > 0 && count + 1 <= 8)
{
	if already_selected || priority <= 0 || priority > 4 { return false }
	return count >= 0 && count < 8
}
