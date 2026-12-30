module contracts

// Pi destination.ts, links.ts and view-host.ts (MIT, docs/vroom/PI-LICENSE).
// 0 defaults, 1 source app, 2 its piece, 3 generic Settings, 4 explicit app,
// 5 explicit view, 6 Settings with the drawing app as origin.
pub fn page_destination_face(choice int, drawing bool, supports bool) int
	ensures
		result >= 0 && result <= 6
		(result == 1) == (choice == 0 && drawing)
		(result == 2) == (choice == 1 && drawing)
		(result == 3) == (choice == 2 && supports && !drawing)
		(result == 4) == (choice == 3)
		(result == 5) == (choice == 4)
		(result == 6) == (choice == 2 && supports && drawing)
		choice != 5 || result == 0
{
	if choice == 0 && drawing { return 1 }
	if choice == 1 && drawing { return 2 }
	if choice == 2 && supports { return if drawing { 6 } else { 3 } }
	if choice == 3 { return 4 }
	if choice == 4 { return 5 }
	return 0
}

pub fn page_link_direct(on_path bool, loaded bool, source_known bool, app_known bool) bool
	ensures
		result == (on_path && loaded && source_known && app_known)
{
	return on_path && loaded && source_known && app_known
}

// 0 refuse, 1 open within the nearest provider, 2 push, 3 replace.
// A move out of a sheet takes the entry already made for the sheet.
pub fn page_link_step(valid bool, provider bool, replace bool, sheet bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !valid
		(result == 1) == (valid && provider)
		(result == 2) == (valid && !provider && !replace && !sheet)
		(result == 3) == (valid && !provider && (replace || sheet))
{
	if !valid { return 0 }
	if provider { return 1 }
	if replace || sheet { return 3 }
	return 2
}

// The supplied origin and source belong to the actual host connection.
// A pathname prefix is accepted only at a segment boundary.
pub fn page_link_origin(web bool, own bool, framed bool, boundary bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (web && own)
		(result == 2) == (web && !own && framed && boundary)
{
	if !web { return 0 }
	if own { return 1 }
	if framed && boundary { return 2 }
	return 0
}

pub fn page_link_address(local bool, recognized bool, modal bool, same bool) bool
	ensures
		result == (local && (recognized || (modal && same)))
{
	return local && (recognized || (modal && same))
}

pub fn page_link_click(cancelable bool, prevented bool, primary bool, modified bool, anchor bool,
	download bool, own_window bool, editable bool, fragment bool) bool
	ensures
		result == (cancelable && !prevented && primary && !modified && anchor
			&& !download && own_window && !editable && !fragment)
{
	return cancelable && !prevented && primary && !modified && anchor
		&& !download && own_window && !editable && !fragment
}

pub fn page_link_reactivate(marked bool, plain bool, same bool, arrival bool, target bool,
	face bool, piece bool) bool
	ensures
		result == (marked && plain && (same || (arrival && target && face && piece)))
{
	return marked && plain && (same || (arrival && target && face && piece))
}

// No frame may use another identity's base or an earlier connection.
pub fn page_link_bound(ready bool, person bool, product bool, room bool, issued i64, current i64) bool
	ensures
		result == (ready && person && product && room && issued > 0 && issued == current)
{
	return ready && person && product && room && issued > 0 && issued == current
}
