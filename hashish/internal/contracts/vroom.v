module contracts

pub fn vroom_command(action string, argc int) bool
	ensures
		result == ((action == '' && argc == 0) || ((action == 'plugin-plan' || action == 'memory-store' || action == 'terminal' || action == 'tui') && (argc == 1 || argc == 2))
			|| (action == 'plugin-sources' && (argc == 2 || argc == 4))
			|| ((action == 'plugin-scan' || action == 'plugin-watch') && argc >= 2 && argc <= 4)
			|| ((action == 'list' || action == 'stats' || action == 'drain' || action == 'start' || action == 'restart' || action == 'status' || action == 'stop' || action == 'server' || action == 'apply' || action == 'config') && argc == 1)
			|| (action == 'worker' && argc >= 1 && argc <= 3)
			|| (action == 'supervise' && argc >= 1 && argc <= 3)
			|| (action == 'telemetry' && (argc == 1 || argc == 2))
			|| ((action == 'inspect-install' || action == 'show' || action == 'tools' || action == 'inspect-export' || action == 'inspect-store' || action == 'tasks' || action == 'entries' || action == 'search' || action == 'handoff' || action == 'generate' || action == 'write' || action == 'create') && argc == 2)
			|| ((action == 'plan-summary' || action == 'commit-store' || action == 'chord-store' || action == 'task-store') && argc == 4)
			|| ((action == 'watch' || action == 'export' || action == 'backup' || action == 'restore' || action == 'recover-store' || action == 'query-store' || action == 'live-store' || action == 'run' || action == 'link') && argc == 3)
			|| ((action == 'history' || action == 'file' || action == 'follow' || action == 'sqlite-store') && (argc == 3 || argc == 4))
			|| ((action == 'migrate' || action == 'context' || action == 'files' || action == 'checkout' || action == 'stage-store') && (argc == 2 || argc == 3)))
{
	if action == '' { return argc == 0 }
	if action == 'plugin-plan' || action == 'memory-store' || action == 'terminal' || action == 'tui' { return argc == 1 || argc == 2 }
	if action == 'plugin-sources' { return argc == 2 || argc == 4 }
	if action == 'plugin-scan' || action == 'plugin-watch' { return argc >= 2 && argc <= 4 }
	if action == 'worker' { return argc >= 1 && argc <= 3 }
	if action == 'supervise' { return argc >= 1 && argc <= 3 }
	if action == 'telemetry' { return argc == 1 || argc == 2 }
	if action == 'list' || action == 'stats' || action == 'drain' || action == 'start' || action == 'restart' || action == 'status' || action == 'stop' || action == 'server' || action == 'apply' || action == 'config' { return argc == 1 }
	if action == 'inspect-install' || action == 'show' || action == 'tools' || action == 'inspect-export' || action == 'inspect-store' || action == 'tasks' || action == 'entries' || action == 'search' || action == 'handoff' || action == 'generate' || action == 'write' || action == 'create' { return argc == 2 }
	if action == 'migrate' || action == 'context' || action == 'files' || action == 'checkout' || action == 'stage-store' { return argc == 2 || argc == 3 }
	if action == 'plan-summary' || action == 'commit-store' || action == 'chord-store' || action == 'task-store' { return argc == 4 }
	if action == 'history' || action == 'file' || action == 'follow' || action == 'sqlite-store' { return argc == 3 || argc == 4 }
	return argc == 3 && (action == 'watch' || action == 'export' || action == 'backup' || action == 'restore' || action == 'recover-store' || action == 'query-store' || action == 'live-store' || action == 'run' || action == 'link')
}

// A tool must itself be granted separately. Reading the product map and
// the room are prerequisites even for a writer. Work cannot escalate access.
pub fn vroom_granted(tool string, view bool, read bool, write bool, packet bool, build bool) bool
	ensures
		result == (view && read && (tool == 'vroom.read' || tool == 'vroom.stats'
			|| (tool == 'vroom.write' && write)
			|| ((tool == 'vroom.context' || tool == 'vroom.handoff') && packet && build)
			|| ((tool == 'vroom.run' || tool == 'vroom.generate') && write && packet && build)))
{
	if !view || !read { return false }
	if tool == 'vroom.read' || tool == 'vroom.stats' { return true }
	if tool == 'vroom.write' { return write }
	if !packet || !build { return false }
	return tool == 'vroom.context' || tool == 'vroom.handoff' || ((tool == 'vroom.run' || tool == 'vroom.generate') && write)
}

// A reset can itself carry the first user message. A fork can inherit
// that marker from its frozen parent only until its own first reset.
pub fn vroom_message(action string, has_text bool, inherited bool, reset int, revision int) bool
	ensures
		result == (has_text && revision > 0 && reset >= 0 &&
			(((action == 'message' || action == 'generate' || action == 'respond')
				&& (reset == 0 || (!inherited && revision > reset)))
			|| (action == 'reset' && ((inherited && reset == 0) || (!inherited && revision == reset)))))
{
	if !has_text || revision <= 0 || reset < 0 { return false }
	if action == 'reset' {
		if inherited { return reset == 0 }
		return revision == reset
	}
	if action != 'message' && action != 'generate' && action != 'respond' { return false }
	return reset == 0 || (!inherited && revision > reset)
}

// No other ordinal can point to the reset, and a newer message cannot
// replace a continuation at ordinal one.
pub fn vroom_message_index(ordinal int, revision int, reset int, continuation bool) bool
	ensures
		result == (ordinal > 0 && reset >= 0 && (!continuation || reset > 0) &&
			((continuation && ordinal == 1 && revision == reset)
				|| ((!continuation || ordinal > 1) && revision > reset)))
{
	if ordinal <= 0 || reset < 0 || (continuation && reset == 0) { return false }
	if continuation && ordinal == 1 { return revision == reset }
	return revision > reset
}

pub fn vroom_anchor(found bool, matching bool, product bool, pinned bool) bool
	ensures
		result == (found && ((pinned && matching) || (!pinned && product)))
{
	if !found { return false }
	if pinned { return matching }
	return product
}

// Only a reviewed, single-step model tool with the exact Vroom interface
// may receive a prompt. All other application workers are ineligible.
pub fn vroom_provider(authorized bool, single bool, kind string, model_name bool, signature bool) bool
	ensures
		result == (authorized && single && kind == 'tool' && model_name && signature)
{
	return authorized && single && kind == 'tool' && model_name && signature
}

// A reply can be shared only while its input, policy and author still match.
pub fn vroom_publish(same_user bool, same_agent bool, authorized bool, policy_matches bool,
	context_matches bool, product_matches bool) bool
	ensures
		result == (same_user && same_agent && authorized && policy_matches && context_matches && product_matches)
{
	if !same_user || !same_agent || !authorized { return false }
	return policy_matches && context_matches && product_matches
}

// Take a page at either end of the inclusive query range. Return ordinals
// in display order so a reverse scan never reverses a conversation.
pub fn transcript_range(total int, minimum int, maximum int, limit int, ascending bool) (first int, last int, more bool)
	requires
		total >= 0 && total <= 2147483647
		minimum > 0 && minimum <= 2147483647
		maximum > 0 && maximum <= 2147483647
		limit >= 1 && limit <= 100
	ensures
		(first == 0) == (total < minimum || maximum < minimum)
		(first == 0) == (last == 0)
		first >= 0 && first <= last
		last <= total
		last <= maximum
		first == 0 || (minimum <= first && last - first < limit)
		first == 0 || !ascending || first == minimum
		first == 0 || ascending || last == total || last == maximum
		!ascending || (more == (first > 0 && last < total && last < maximum))
		ascending || (more == (first > minimum))
		!more || last - first == limit - 1
{
	if total < minimum || maximum < minimum { return 0, 0, false }
	if maximum < total {
		if minimum > maximum - limit { return minimum, maximum, false }
		if ascending { return minimum, minimum + (limit - 1), true }
		return maximum - (limit - 1), maximum, true
	}
	if minimum > total - limit { return minimum, total, false }
	if ascending { return minimum, minimum + (limit - 1), true }
	return total - (limit - 1), total, true
}

// Only a user who can submit and run a prompt may choose the shared
// default. Clearing requires the same grants but no longer needs the
// previous provider to be available.
pub fn provider_setting(read bool, write bool, generate bool, run bool, clear bool, offered bool) bool
	ensures
		result == (read && write && generate && run && (clear || offered))
{
	if !read || !write || !generate || !run { return false }
	return clear || offered
}

// Legacy workers accept no model selector. A worker with an explicit
// registry requires the caller to name an exact approved ID even if only
// one choice is available.
pub fn model_grant(registered int, supplied bool, matched bool) bool
	ensures
		result == ((registered == 0 && !supplied && !matched)
			|| (registered >= 1 && registered <= 32 && supplied && matched))
{
	if registered == 0 { return !supplied && !matched }
	if registered < 1 || registered > 32 { return false }
	return supplied && matched
}
