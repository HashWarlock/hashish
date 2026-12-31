module contracts

// Pi McpSignIns and McpSignInSources (MIT, docs/vroom/PI-LICENSE).
// A source owns a server for its entire life. A role label is never a grant.
pub fn mcp_source_make(create bool, delegated bool, registered bool, maker bool, http bool, same bool, version i64) bool
	ensures
		result == (create && delegated && registered && maker && http && same && version > 0)
		!result || (maker && http && same)
{
	return create && delegated && registered && maker && http && same && version > 0
}

// 0 gone, 1 deferred, 2 source missing, 3 no address, 4 current,
// 5 refused by policy or registry, 6 move. An archived thing may wake
// later, but a replacement must never consume the old request.
pub fn mcp_source_plan(phase int, same_life bool, live bool, owner bool, address bool, same bool, allowed bool) int
	ensures
		result >= 0 && result <= 6
		(result == 0) == (!same_life || phase < 1 || phase > 3)
		(result == 1) == (same_life && phase >= 1 && phase <= 3 && (phase != 3 || !live))
		(result == 2) == (phase == 3 && same_life && live && !owner)
		(result == 3) == (phase == 3 && same_life && live && owner && !address)
		(result == 4) == (phase == 3 && same_life && live && owner && address && same)
		(result == 5) == (phase == 3 && same_life && live && owner && address && !same && !allowed)
		(result == 6) == (phase == 3 && same_life && live && owner && address && !same && allowed)
{
	if !same_life || phase < 1 || phase > 3 { return 0 }
	if phase != 3 || !live { return 1 }
	if !owner { return 2 }
	if !address { return 3 }
	if same { return 4 }
	return if allowed { 6 } else { 5 }
}

// A regular edit must never convert a managed server or the converse.
pub fn mcp_source_write(managed bool, source bool, owner bool, http bool, same bool, request i64, version i64) bool
	ensures
		result == ((!managed && !source) || (managed && source && owner && http && same
			&& request > 0 && version == request))
		!result || managed == source
		!result || !managed || (version > 0 && owner && same)
{
	if !managed { return !source }
	return source && owner && http && same && request > 0 && version == request
}

pub fn mcp_source_session(owner bool, live bool, http bool, address bool, signed bool, version i64, selected i64) bool
	ensures
		result == (owner && live && http && address && signed && version > 0 && selected == version)
		!result || (address && owner && signed && selected > 0)
{
	return owner && live && http && address && signed && version > 0 && selected == version
}

// Deletion closes the server durably before its owner is notified.
// Only an acknowledged deletion can clear that exact closed revision.
pub fn mcp_source_delete(phase int, same bool, bound bool, finish bool) int
	ensures
		result == -1 || result == 0 || result == 4
		(result == 4) == (bound && same && !finish && phase >= 1 && phase <= 3)
		(result == 0) == (bound && same && finish && phase == 4)
		result == -1 || (bound && same)
{
	if !bound || !same { return -1 }
	if !finish && phase >= 1 && phase <= 3 { return 4 }
	if finish && phase == 4 { return 0 }
	return -1
}

// The vault may be swept only under the exclusive account writer. Hold
// live, prepared and moving selections until the epoch actually changes.
pub fn mcp_slot_collect(same_life bool, same_epoch bool, same_slot bool, phase int) bool
	ensures
		result == (!same_life || !same_epoch || !same_slot || phase == 0 || phase == 4)
		!result || !same_life || !same_epoch || !same_slot || phase == 0 || phase == 4
{
	return !same_life || !same_epoch || !same_slot || phase == 0 || phase == 4
}
