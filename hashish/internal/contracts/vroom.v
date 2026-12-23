module contracts

pub fn vroom_command(action string, argc int) bool
	ensures
		result == ((action == '' && argc == 0) || ((action == 'list' || action == 'stats') && argc == 1)
			|| ((action == 'show' || action == 'write' || action == 'create') && argc == 2)
			|| ((action == 'watch' || action == 'context' || action == 'run') && argc == 3))
{
	if action == '' { return argc == 0 }
	if action == 'list' || action == 'stats' { return argc == 1 }
	if action == 'show' || action == 'write' || action == 'create' { return argc == 2 }
	return argc == 3 && (action == 'watch' || action == 'context' || action == 'run')
}

// A tool must itself be granted separately. Reading the product map and
// the room are prerequisites even for a writer. Work cannot escalate access.
pub fn vroom_granted(tool string, view bool, read bool, write bool, packet bool, build bool) bool
	ensures
		result == (view && read && (tool == 'vroom.read' || tool == 'vroom.stats'
			|| (tool == 'vroom.write' && write)
			|| (tool == 'vroom.context' && packet && build)
			|| (tool == 'vroom.run' && write && packet && build)))
{
	if !view || !read { return false }
	if tool == 'vroom.read' || tool == 'vroom.stats' { return true }
	if tool == 'vroom.write' { return write }
	if !packet || !build { return false }
	return tool == 'vroom.context' || (tool == 'vroom.run' && write)
}

pub fn vroom_message(action string, inherited bool, reset int, revision int) bool
	ensures
		result == (action == 'message' && revision > 0 && reset >= 0 &&
			(reset == 0 || (!inherited && revision > reset)))
{
	if action != 'message' || revision <= 0 || reset < 0 { return false }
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
