module contracts

pub fn workspace_revoke_step(at i64, until i64, version i64, use_machine bool, inside bool) bool
	ensures
		result
{
	first := workspace_admit(true,true,use_machine,inside,true,true,true,at,until)
	revoked := workspace_admit(true,true,use_machine,inside,true,false,true,at,until)
	expired := workspace_admit(true,true,use_machine,inside,true,true,true,until,until)
	return !workspace_release(first,revoked,true,version,version)
		&& !workspace_release(first,expired,true,version,version)
		&& !workspace_release(first,first,false,version,version)
}

pub fn workspace_downgrade_step(at i64, until i64, inside bool, version i64) bool
	ensures
		result == (at >= 0 && at < until && inside && version > 0)
{
	first := workspace_admit(true,false,true,false,false,false,false,at,until)
	next := workspace_admit(true,true,false,inside,false,false,false,at,until)
	return workspace_release(first,next,true,version,version)
}

pub fn workspace_image_step(size i64, vision bool, images int, text bool) bool
	ensures
		result
{
	can_send := workspace_dispatch(true,true,true,vision,images)
	mode := workspace_format(size,true,can_send,text)
	return mode != 1 && (mode != 2 || (vision && images > 0 && size <= 20971520))
		&& workspace_format(size,false,false,false) == 0
}

pub fn workspace_budget_step(bytes int, lines int, count int, images int) bool
	ensures
		result
{
	if !workspace_limits(count,bytes,lines,images) { return true }
	return !workspace_line(bytes,lines,bytes)
		&& !workspace_line(bytes,0,0)
		&& !workspace_dispatch(true,false,false,true,images)
}
