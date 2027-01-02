module contracts

fn target_commands_readonly(workspace bool, thing bool, root bool, ready bool) bool
	ensures
		result
{
	view := target_command(2,true,workspace,thing,root,ready,false)
	invite := target_command(3,true,workspace,thing,root,ready,false)
	return !invite && view == (thing || (workspace && !root))
}

fn target_commands_wait_for_base(named bool, safe bool, frame bool, share bool) bool
	ensures
		result
{
	pending := target_copy_origin(false,named,safe,frame)
	ready := target_copy_origin(true,named,safe,frame)
	return !target_command(1,true,true,false,false,pending != 0,share)
		&& (!frame || ready == 3 || ready == 0) && (!named || ready != 1)
}

fn target_commands_independent(copying bool, inviting bool, writing bool) bool
	ensures
		result
{
	return target_command_begin(1,false,copying,true,writing) == !copying
		&& target_command_begin(2,false,true,inviting,writing) == !inviting
		&& !target_command_begin(1,true,copying,inviting,writing)
		&& !target_command_begin(2,true,copying,inviting,writing)
}

fn target_commands_invalidate(issued i64, current i64, expires i64, now i64, share bool) bool
	ensures
		result
{
	live := target_command_live(true,true,issued,current,expires,now)
	role := target_invite_default(target_command(3,live,true,false,false,true,share),3)
	return (issued == current && now < expires && share) || target_invite_lifetime(role) == 0
}

fn target_commands_link_duration(allowed bool, role int) bool
	ensures
		result
{
	defaults := target_invite_default(allowed,role)
	lifetime := target_invite_lifetime(defaults)
	return (role != 3 || defaults != 2) && (lifetime > 0) == (allowed && role >= 0 && role < 4)
}

fn target_commands_hide_used(expires i64, now i64, unlimited bool, used i64, uses i64) bool
	ensures
		result
{
	active := target_invite_open(expires,now,unlimited,used,uses)
	row := target_invite_row(true,true,true,active)
	return (row == 2 || (expires > now && (unlimited || used < uses)))
		&& target_invite_row(false,true,true,active) == 0
}

fn target_commands_never_guess(count int, people bool, current bool) bool
	ensures
		result
{
	no := target_revoke(true,true,true,current,false,count,people)
	pending := target_revoke(true,true,false,current,true,count,people)
	changed := target_revoke(true,true,true,false,true,count,people)
	return no == 0 && pending == 0 && changed == 0
		&& target_revoke(true,true,true,true,true,0,true) == 1
}

fn target_commands_late_group(assigned bool) bool
	ensures
		result
{
	gone := target_group_result(false,true,assigned)
	refused := target_group_result(true,true,false)
	return gone == 0 && refused == 2 && target_group_result(true,true,assigned) != 1
}

fn target_commands_up_when_gone(same bool, settings bool, source bool, present bool) bool
	ensures
		result
{
	return target_settings_up(same,settings,source,false,present) != 1
		&& target_settings_up(false,settings,source,true,false) == 0
}

fn target_commands_concurrent_redemption(confirmed i64, stored i64, signed bool) bool
	ensures
		result
{
	allowed := target_revoke_write(true,signed,confirmed,stored)
	return (!allowed || (confirmed > 0 && signed && confirmed == stored))
		&& !target_revoke_write(true,false,confirmed,stored)
		&& !target_revoke_write(true,true,0,stored)
}

fn target_commands_once(live bool, pending bool, assigned bool) bool
	ensures
		result
{
	answered := target_group_result(live,true,assigned)
	return answered != 1 && !target_group_submit(live,pending,true)
		&& !target_group_submit(live,true,false)
}
