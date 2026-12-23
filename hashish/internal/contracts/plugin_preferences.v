module contracts

// Private preferences follow the launcher-selected product and user. A request
// supplies neither a storage path nor a principal, actor, or authorization.
pub fn plugin_preference_route(tool string, fields int, object bool, product bool) bool
	ensures
		result == (fields == 3 && object && product
			&& (tool == 'plugins.read' || tool == 'plugins.preview' || tool == 'plugins.save'))
{
	if fields != 3 || !object || !product { return false }
	return tool == 'plugins.read' || tool == 'plugins.preview' || tool == 'plugins.save'
}

pub fn plugin_revision(current int, expected int) bool
	ensures
		result == (current >= 0 && current < 2147483647 && current == expected)
{
	return current >= 0 && current < 2147483647 && expected == current
}

// Context previews use search. A saved switch cannot leave the dependency off.
pub fn plugin_preference_pair(search bool, context bool) bool
	ensures
		result == (!context || search)
{
	return !context || search
}

// A proposal never authorizes its own companions. Commit only a complete
// group after rechecking against the current revision.
pub fn plugin_commit(save bool, current bool, valid bool, companions int) bool
	ensures
		result == (save && current && valid && companions == 0)
{
	return save && current && valid && companions == 0
}

// Preferences can suppress a feature, never grant access.
pub fn plugin_feature(granted bool, enabled bool) bool
	ensures
		result == (granted && enabled)
{
	return granted && enabled
}
