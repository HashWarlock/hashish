module contracts

fn sheet_picker_rotation(phone bool) bool
	ensures
		result
{
	first := sheet_form(true,false,phone,0)
	narrow := sheet_form(true,false,true,first)
	if !phone { return first == 3 && narrow == 0 }
	return first == 2 && narrow == 2 && sheet_form(true,false,false,narrow) == 1
		&& sheet_form(true,false,false,1) == 1 && sheet_form(true,false,true,1) == 2
}

fn sheet_escape_twice() bool
	ensures
		result
{
	first := sheet_dismiss(1,true,true,false,false)
	return first == 1 && sheet_dismiss(1,true,false,false,false) == 2
		&& sheet_dismiss(1,true,true,true,false) == 2
}

fn sheet_back_pending(ok bool, editing bool, deleting bool) bool
	ensures
		result
{
	back := sheet_dismiss(4,true,editing,false,true)
	reply := sheet_reply(true,true,back == 3,ok,editing,false,deleting)
	return back == 3 && reply == 0
}

fn sheet_busy(reason int, editing bool, only bool) bool
	ensures
		result
{
	if reason == 4 { return true }
	return sheet_dismiss(reason,true,editing,only,true) == 0 && !sheet_start(true,true,true)
}

fn sheet_save_once(valid bool, empty bool, same bool) bool
	ensures
		result
{
	first := sheet_save(true,true,false,valid,empty,same)
	again := sheet_save(true,true,true,valid,empty,same)
	return again == 0 && (first != 2 || (valid && !empty && !same))
}

fn sheet_no_stale_reply(ok bool, edit bool, only bool, delete_row bool) bool
	ensures
		result
{
	return sheet_reply(false,true,false,ok,edit,only,delete_row) == 0
		&& sheet_reply(true,false,false,ok,edit,only,delete_row) == 0
}

fn sheet_removed_source(current bool, parent_visible bool, aborted bool) bool
	ensures
		result
{
	next := sheet_reply(current,parent_visible,aborted,true,false,false,true)
	return (next == 4) == (current && parent_visible && !aborted)
}

fn sheet_focus_elsewhere(attached bool, disabled bool) bool
	ensures
		result
{
	return !sheet_return_focus(attached,disabled,true) && !sheet_return_focus(false,disabled,false)
}

fn sheet_modal_priority(layer int, top int) bool
	ensures
		result
{
	return !sheet_dispatch(false,layer,top) && (layer == top || !sheet_dispatch(true,layer,top))
}

fn sheet_management(here bool, fixed bool, kept bool, admitted bool, share bool) bool
	ensures
		result
{
	can := settings_change(here,fixed,kept,true,true,true,true)
	return (!settings_move(can,admitted,share) || (here && !fixed && !kept && admitted && share))
		&& !settings_rename(here,fixed,admitted,true,false)
		&& !settings_opener(here,fixed,admitted,true,false)
}
