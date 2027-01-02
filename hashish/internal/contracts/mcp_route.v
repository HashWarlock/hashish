module contracts

// Pi MCP store, pending-settles and device policy (MIT, docs/vroom/PI-LICENSE).
// Phases: 0 absent, 1 creation pending, 2 changing, 3 live.
// Plans: 0 gone, 1 unchanged, 2 mark first, 3 denied before marking.
pub fn mcp_route_plan(phase int, same_life bool, same_route bool, same_fact bool, allowed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!same_life || (phase != 2 && phase != 3))
		(result == 1) == (same_life && phase == 3 && same_route && same_fact)
		result != 2 || (allowed && same_life && (phase == 2 || phase == 3))
		result != 3 || !allowed
{
	if !same_life || (phase != 2 && phase != 3) { return 0 }
	if phase == 3 && same_route && same_fact { return 1 }
	return if allowed { 2 } else { 3 }
}

// The caller, the named file keeper and the source have separate rights.
// 1 human editor, 2 keeper, 3 managed source.
pub fn mcp_route_writer(kind int, editor bool, inherited bool, managed bool, kept bool, delegated bool) bool
	ensures
		result == (!inherited && ((kind == 1 && editor && !kept && !managed)
			|| (kind == 2 && kept && !managed && delegated) || (kind == 3 && managed && !kept && delegated)))
		!result || !inherited
		!result || kind == 1 || delegated
{
	if inherited { return false }
	if kind == 1 { return editor && !kept && !managed }
	if kind == 2 { return kept && !managed && delegated }
	return kind == 3 && managed && !kept && delegated
}

pub fn mcp_route_commit(phase int, current bool, allowed bool, keeper bool, captured i64, file i64) bool
	ensures
		result == (phase == 2 && current && allowed && (!keeper || (captured > 0 && captured == file)))
		!result || (current && allowed && phase == 2)
		!result || !keeper || (captured == file && file > 0)
{
	return phase == 2 && current && allowed && (!keeper || (captured > 0 && captured == file))
}

// Recovery cannot turn a pending creation into a visible server.
// 0 settled or gone, 1 wait for creation, 2 settle from durable state.
pub fn mcp_route_recovery(phase int, agrees bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (phase == 0 || (phase == 3 && agrees))
		(result == 2) == (phase == 2 || (phase == 3 && !agrees))
		result != 1 || (phase != 0 && phase != 2 && phase != 3)
{
	if phase == 0 || (phase == 3 && agrees) { return 0 }
	if phase == 2 || phase == 3 { return 2 }
	return 1
}

pub fn mcp_route_active(phase int, agrees bool, generation i64, requested i64, allowed bool) bool
	ensures
		result == (phase == 3 && agrees && generation > 0 && generation == requested && allowed)
		!result || (phase == 3 && agrees && allowed)
		!result || (generation == requested && requested > 0)
{
	return phase == 3 && agrees && generation > 0 && generation == requested && allowed
}

// Identical HTTP addresses keep the credential slot. A program never does.
pub fn mcp_route_keep(was_web bool, web bool, same_url bool) bool
	ensures
		result == (was_web && web && same_url)
{
	return was_web && web && same_url
}

pub fn mcp_route_signin(live bool, editor bool, web bool, same_request bool, denied bool) bool
	ensures
		result == (live && editor && web && same_request && !denied)
		!result || (live && same_request && !denied)
{
	return live && editor && web && same_request && !denied
}

// Operations: 1 make, 2 prepare, 3 activate, 4 alias, 5 mark,
// 6 commit, 7 settle, 8 delete. A stale writer has no transition.
pub fn mcp_route_step(phase int, op int, same bool) int
	ensures
		result >= -1 && result <= 3
		result == -1 || same
		(result == 0) == (same && op == 8 && phase >= 1 && phase <= 3)
		(result == 1) == (same && op == 2 && phase == 0)
		(result == 2) == (same && ((op == 5 && (phase == 2 || phase == 3)) || (op == 6 && phase == 2)))
		(result == 3) == (same && ((op == 1 && phase == 0) || (op == 3 && phase == 1)
			|| (op == 4 && phase == 3) || (op == 7 && phase == 2)))
{
	if !same { return -1 }
	if op == 8 && phase >= 1 && phase <= 3 { return 0 }
	if phase == 0 && op == 2 { return 1 }
	if op == 5 && (phase == 2 || phase == 3) { return 2 }
	if phase == 2 && op == 6 { return 2 }
	if (op == 1 && phase == 0) || (op == 3 && phase == 1)
		|| (op == 4 && phase == 3) || (op == 7 && phase == 2) { return 3 }
	return -1
}

// A delayed requeue cannot overwrite work received during this batch.
pub fn mcp_requeue(failed bool, arrived bool, stopped bool) bool
	ensures
		result == (failed && !arrived && !stopped)
{
	return failed && !arrived && !stopped
}

// A committed handoff wins a simultaneous cancellation. A cancelled
// waiter still in the queue is removed without disturbing its successor.
pub fn mcp_line_start(handed bool, cancelled bool, waiting bool) bool
	ensures
		result == (handed && !waiting && !cancelled)
{
	return handed && !waiting && !cancelled
}
