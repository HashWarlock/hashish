module contracts

pub fn vroom_command(action string, argc int) bool
	ensures
		result == ((action == '' && argc == 0) || (action == 'plugin-plan' && (argc == 1 || argc == 2))
			|| ((action == 'plugin-scan' || action == 'plugin-watch') && argc >= 2 && argc <= 4)
			|| ((action == 'list' || action == 'stats' || action == 'drain') && argc == 1)
			|| (action == 'worker' && argc >= 1 && argc <= 3)
			|| (action == 'supervise' && (argc == 1 || argc == 2))
			|| ((action == 'show' || action == 'search' || action == 'handoff' || action == 'generate' || action == 'write' || action == 'create') && argc == 2)
			|| ((action == 'watch' || action == 'context' || action == 'run' || action == 'link') && argc == 3)
			|| ((action == 'history' || action == 'file') && (argc == 3 || argc == 4))
			|| ((action == 'files' || action == 'checkout') && (argc == 2 || argc == 3)))
{
	if action == '' { return argc == 0 }
	if action == 'plugin-plan' { return argc == 1 || argc == 2 }
	if action == 'plugin-scan' || action == 'plugin-watch' { return argc >= 2 && argc <= 4 }
	if action == 'worker' { return argc >= 1 && argc <= 3 }
	if action == 'supervise' { return argc == 1 || argc == 2 }
	if action == 'list' || action == 'stats' || action == 'drain' { return argc == 1 }
	if action == 'show' || action == 'search' || action == 'handoff' || action == 'generate' || action == 'write' || action == 'create' { return argc == 2 }
	if action == 'files' || action == 'checkout' { return argc == 2 || argc == 3 }
	if action == 'history' || action == 'file' { return argc == 3 || argc == 4 }
	return argc == 3 && (action == 'watch' || action == 'context' || action == 'run' || action == 'link')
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

pub fn vroom_message(action string, inherited bool, reset int, revision int) bool
	ensures
		result == ((action == 'message' || action == 'generate' || action == 'respond') && revision > 0 && reset >= 0 &&
			(reset == 0 || (!inherited && revision > reset)))
{
	if (action != 'message' && action != 'generate' && action != 'respond') || revision <= 0 || reset < 0 { return false }
	return reset == 0 || (!inherited && revision > reset)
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
