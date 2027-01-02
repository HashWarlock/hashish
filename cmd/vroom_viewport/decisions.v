module main

// Pi Chrome's restore and entry records (MIT, docs/vroom/PI-LICENSE).
// The WASM compiler consumes the same bodies that scripts/verify.sh proves.
// Stop (0), keep the current deadline (1), renew it (2), retry at expiry (3).
pub fn viewport_step(live bool, user bool, reached bool, expiry bool, growth bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		(result == 0) == (!live || user || reached || (expiry && !growth))
// verify 		(result == 1) == (live && !user && !reached && !expiry && !growth)
// verify 		(result == 2) == (live && !user && !reached && !expiry && growth)
// verify 		(result == 3) == (live && !user && !reached && expiry && growth)
{
	if !live || user || reached { return 0 }
	if expiry {
		if growth { return 3 }
		return 0
	}
	if growth { return 2 }
	return 1
}

pub fn viewport_quiet_ms() int
// verify 	ensures
// verify 		result == 500
{
	return 500
}

pub fn viewport_arrived(final_position bool, vertical bool, horizontal bool) bool
// verify 	ensures
// verify 		result == (final_position && vertical && horizontal)
{
	return final_position && vertical && horizontal
}

// 0 follow the end, 1 preserve momentum without starting a restore,
// 2 restore the saved reading position while the layout settles.
pub fn viewport_redraw(saved bool, follow bool, moving bool) int
// verify 	ensures
// verify 		(result == 0) == (!saved || (follow && !moving))
// verify 		(result == 1) == (saved && moving)
// verify 		(result == 2) == (saved && !follow && !moving)
{
	if !saved { return 0 }
	if moving { return 1 }
	if follow { return 0 }
	return 2
}

pub fn viewport_evict(entries int) bool
// verify 	ensures
// verify 		result == (entries > 100)
{
	return entries > 100
}

pub fn viewport_value(array bool, finite_top bool, finite_left bool) bool
// verify 	ensures
// verify 		result == (array && finite_top && finite_left)
{
	return array && finite_top && finite_left
}

pub fn viewport_pane(fields int, path bool, position bool, end_flag bool, anchors bool) bool
// verify 	ensures
// verify 		result == (fields == 5 && path && position && end_flag && anchors)
{
	return fields == 5 && path && position && end_flag && anchors
}

pub fn viewport_segment(fields int, tag bool, classes bool, index bool) bool
// verify 	ensures
// verify 		result == (fields == 3 && tag && classes && index)
{
	return fields == 3 && tag && classes && index
}

pub fn viewport_anchor(fields int, key bool, offset bool) bool
// verify 	ensures
// verify 		result == (fields == 2 && key && offset)
{
	return fields == 2 && key && offset
}
