module contracts

fn place_root_boundaries(share bool, move bool) bool
	ensures
		result
{
	return !place_parent_action(false,move,true,share)
		&& !place_parent_action(false,move,false,share)
		&& !place_owner(true,true,false,true)
		&& !place_owner(true,true,true,false)
}

fn place_parent_split(move bool) bool
	ensures
		result
{
	change := place_parent_action(true,move,false,false)
	return change == move && !place_parent_action(true,move,true,false)
		&& place_parent_action(true,move,true,true) == change
}

fn place_actions_need_both(ready bool, can bool) bool
	ensures
		result
{
	return !place_manage(ready,false,true,can) && !place_manage(ready,true,false,can)
		&& !place_manage(false,true,true,can) && place_manage(true,true,true,can) == can
}

fn place_known_choices(views int, listed bool) bool
	ensures
		result
{
	return !place_choice(true,views,true,listed,true)
		&& !place_choice(true,1,false,true,false)
		&& place_choice(true,2,false,false,false)
		&& place_choice(false,views,true,false,true)
		&& !place_choice(false,views,true,false,false)
}

fn place_nearest(above bool, here bool) bool
	ensures
		result
{
	local := place_applies(here,false)
	inherited := place_applies(above,false) && !local
	return (place_row(false,true,false,true,local) == 2) == !here
		&& (place_row(false,false,false,true,inherited) == 1) == (above && !here)
		&& !place_applies(above,true)
}

fn place_omit_wins(hidden bool, single bool, applies bool) bool
	ensures
		result
{
	return place_row(true,true,hidden,single,applies) == 0
		&& place_row(true,false,hidden,single,applies) == 0
		&& place_row(false,false,true,single,applies) == 3
		&& !place_row_override(false,true,single,true)
}

fn place_no_empty_menu(direct bool, admitted bool) bool
	ensures
		result
{
	return !place_row_more(true,direct,admitted,false)
		&& !place_row_more(false,false,false,false)
		&& place_row_more(false,direct,admitted,true)
}

fn place_manager_without_read(share bool) bool
	ensures
		result
{
	return !place_row_rename(true,false,true) && !place_row_open(false,true,true)
		&& !place_row_change(true,false,false,true,true,true,false,share)
		&& place_row_change(true,false,false,true,true,false,false,share)
}

fn place_protected_rows(moving bool, share bool) bool
	ensures
		result
{
	return !place_row_change(true,true,false,true,true,moving,true,share)
		&& !place_row_change(true,false,true,true,true,moving,true,share)
		&& !place_row_change(true,false,false,false,true,moving,true,share)
		&& !place_row_hide(false,true,true,false,false)
		&& !place_row_hide(false,true,true,true,true)
}

fn place_pending_action(ok bool, live bool) bool
	ensures
		result
{
	return !place_start(live,true,true,true,false)
		&& place_start(true,true,true,true,true)
		&& place_finish(false,live,false,ok,false,true) == 0
		&& place_finish(true,live,true,ok,true,true) == 0
}

fn place_delete_reply(parent bool) bool
	ensures
		result
{
	return (place_finish(true,true,false,true,true,parent) == 3) == parent
		&& place_finish(true,false,false,true,true,parent) == 0
		&& place_finish(true,true,false,false,true,parent) == 1
}
