module contracts

pub fn pipeline_command(action string, count int) bool
	ensures
		result == (((action == 'run' || action == 'inventory' || action == 'delivery'
			|| action == 'show' || action == 'export') && count == 2)
			|| ((action == 'latest' || action == 'history') && count == 1))
{
	if count == 1 { return action == 'latest' || action == 'history' }
	if count != 2 { return false }
	return action == 'run' || action == 'inventory' || action == 'delivery'
		|| action == 'show' || action == 'export'
}

pub fn pipeline_status(action string, ready bool) int
	ensures
		result == 0 || result == 2
		(result == 2) == ((action == 'delivery' || action == 'run') && !ready)
{
	if ready || (action != 'delivery' && action != 'run') { return 0 }
	return 2
}

pub fn pipeline_snapshot(valid bool, matching bool, linked bool, ready bool, reported bool) bool
	ensures
		result == (valid && matching && linked && ready == reported)
{
	if !valid || !matching || !linked { return false }
	return ready == reported
}
