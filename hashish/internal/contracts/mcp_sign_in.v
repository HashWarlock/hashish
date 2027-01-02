module contracts

// Pi MCP sign-in-request, sign-in-form and agent-tools (MIT, docs/vroom/PI-LICENSE).
pub fn mcp_ask_sign_in(readable bool, sourced bool, challenged bool, length int) bool
	ensures
		result == (readable && !sourced && challenged && length >= 1 && length <= 4000)
		!result || (readable && !sourced && challenged)
{
	return readable && !sourced && challenged && length >= 1 && length <= 4000
}

// A settled, unanswerable or withdrawn request never opens the server.
// A refresh can preserve an existing attempt, but cannot issue a control.
pub fn mcp_form_hold(generation i64, open bool, refreshing bool, pending bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!open || generation <= 0)
		(result == 1) == (open && generation > 0 && (refreshing || pending))
		(result == 2) == (open && generation > 0 && !refreshing && !pending)
{
	if !open || generation <= 0 { return 0 }
	return if refreshing || pending { 1 } else { 2 }
}

pub fn mcp_form_server(edit i64, machine i64, same bool, http bool, sourced bool) bool
	ensures
		result == (edit > 0 && machine > 0 && same && http && !sourced)
		!result || (same && edit > 0 && machine > 0)
{
	return edit > 0 && machine > 0 && same && http && !sourced
}

// An authenticated person may decline without permission to edit the
// server. The other controls require both independent grants.
pub fn mcp_form_post(person bool, origin bool, once bool, held int, same bool, decline bool, editor bool) bool
	ensures
		result == (person && origin && once && held == 2 && same && (decline || editor))
		!result || (person && origin && once && same && held == 2)
		!result || decline || editor
{
	if !person || !origin || !once || !same || held != 2 { return false }
	return decline || editor
}

// Bind to the particular challenge object via its positive generation.
// A new challenge with an identical message is a distinct attempt.
pub fn mcp_form_challenge(original i64, current i64, same bool, asked bool) bool
	ensures
		result == (same && asked && original > 0 && original == current)
		!result || (current > 0 && original == current)
{
	return same && asked && original > 0 && original == current
}

// 0 drop, 1 retain, 2 consume and submit one empty acknowledgement.
pub fn mcp_form_progress(kept bool, same bool, challenge bool, connecting bool, connected bool, refreshing bool, answer bool, pending bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (kept && same && (challenge || connecting || (connected && refreshing)))
		(result == 2) == (kept && same && !challenge && !connecting && connected && !refreshing && answer && !pending)
		result != 2 || (same && connected && !refreshing && answer && !pending)
		result == 0 || (kept && same)
{
	if !kept || !same { return 0 }
	if challenge || connecting || (connected && refreshing) { return 1 }
	return if connected && answer && !pending { 2 } else { 0 }
}

// Preserve editor/admin levels for both the original electorate and
// the live writer. A participant never counts as a session editor.
pub fn mcp_request_rank(rank int) int
	ensures
		(result == 0) == (rank < 3 || rank > 4)
		result == 0 || result == rank
		result == 0 || result == 3 || result == 4
{
	return if rank >= 3 && rank <= 4 { rank } else { 0 }
}
