module contracts

// Session layout decisions from Pi coding/area-grid.ts (MIT, docs/vroom/PI-LICENSE).
// Placement 0 means beside, 1 below, 2 grouped. Destinations are the
// picked group, its right neighbour, matching entry, last landing group,
// first non-transcript group, new right split and new lower split.
pub fn area_destination(placement int, picked bool, transcript bool, right bool,
	matching bool, last bool, other bool) int
	ensures
		result >= 0 && result <= 7
		(result == 0) == (placement < 0 || placement > 2)
		(result == 1) == (placement >= 0 && placement <= 2 && picked && (!transcript || placement == 2))
		(result == 2) == (picked && transcript && placement == 0 && right)
		(result == 3) == (!picked && placement == 2 && matching)
		(result == 4) == (!picked && placement == 0 && last)
		(result == 5) == (!picked && placement == 0 && !last && other)
		(result == 7) == (placement == 1 && (!picked || transcript))
{
	if placement < 0 || placement > 2 { return 0 }
	if picked {
		if !transcript || placement == 2 { return 1 }
		if placement == 1 { return 7 }
		if right { return 2 }
		return 6
	}
	if placement == 1 { return 7 }
	if placement == 2 {
		if matching { return 3 }
		return 6
	}
	if last { return 4 }
	if other { return 5 }
	return 6
}

// 0 ordinary tab, 1 mark the newly split group, 2 replace a preview.
// A group picked from the menu always gets a kept tab.
pub fn area_preview(existing bool, picked bool, pending bool, destination int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!existing && !picked && pending && (destination == 6 || destination == 7))
		(result == 2) == (!existing && !picked && pending && destination >= 3 && destination <= 5)
{
	if existing || picked || !pending { return 0 }
	if destination == 6 || destination == 7 { return 1 }
	if destination >= 3 && destination <= 5 { return 2 }
	return 0
}

pub fn area_activate(existing bool, focus bool, focused_group bool) bool
	ensures
		result == (focus || (!existing && !focused_group))
{
	return focus || (!existing && !focused_group)
}

pub fn area_landing(move_or_split bool, transcript bool, found bool, moved bool) bool
	ensures
		result == (move_or_split && !transcript && found && moved)
{
	return move_or_split && !transcript && found && moved
}

// Keep the current focus, else use the active tab of the group, recent
// pane, neighbour or transcript, in that order.
pub fn area_fallback(closed bool, active bool, recent bool, neighbour bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == !closed
		(result == 1) == (closed && active)
		(result == 2) == (closed && !active && recent)
		(result == 3) == (closed && !active && !recent && neighbour)
		(result == 4) == (closed && !active && !recent && !neighbour)
{
	if !closed { return 0 }
	if active { return 1 }
	if recent { return 2 }
	if neighbour { return 3 }
	return 4
}

pub fn area_retained(transcript bool, valid bool, named bool, allowed bool) bool
	ensures
		result == (transcript || (valid && named && allowed))
{
	return transcript || (valid && named && allowed)
}

pub fn area_shape(transcript bool, tabs int, nodes int, depth int, bytes int) bool
	ensures
		result == (transcript && tabs > 0 && tabs <= 48 && nodes > 0 && nodes <= 95
			&& depth >= 0 && depth <= 24 && bytes >= 0 && bytes <= 65536)
{
	if !transcript || tabs <= 0 || tabs > 48 { return false }
	if nodes <= 0 || nodes > 95 || depth < 0 || depth > 24 { return false }
	return bytes >= 0 && bytes <= 65536
}

// The authorized projection may be read but a partial view cannot
// overwrite a full layout. Check this again at the writer boundary.
pub fn area_commit(live bool, editor bool, complete bool, approved bool, expected int,
	current int) bool
	ensures
		result == (live && editor && complete && approved && expected == current
			&& current >= 0 && current < 2147483647)
{
	if !live || !editor || !complete || !approved { return false }
	if expected != current { return false }
	return current >= 0 && current < 2147483647
}

// Pi coding/area-moves.ts. 0 no history edit, 1 push, 2 replace.
// Opening a phone side view from chat still adds a Back destination.
pub fn area_navigation(show bool, same bool, replace bool, narrow bool, between bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!show || (same && !replace))
		(result == 1) == (show && !same && !replace && (!narrow || !between))
		(result == 2) == (show && (replace || (!same && narrow && between)))
{
	if !show { return 0 }
	if replace { return 2 }
	if same { return 0 }
	if narrow && between { return 2 }
	return 1
}

// 0 absent, 1 save only, 2 push, 3 replace.
pub fn area_piece_move(present bool, separate bool, focused bool, pending bool,
	push bool, narrow bool, between bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !present
		(result == 1) == (present && !separate && !focused && !pending && !push)
		result != 2 || (push && (!narrow || (!separate && !focused && !pending && !between)))
		!(present && push && !narrow) || result == 2
{
	if !present { return 0 }
	if !separate && !focused && !pending {
		if !push { return 1 }
		if narrow && between { return 3 }
		return 2
	}
	if push && !narrow { return 2 }
	return 3
}

pub fn area_close_move(changed bool, narrow bool, recent bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !changed
		(result == 1) == (changed && !narrow)
		(result == 2) == (changed && narrow && recent)
		(result == 3) == (changed && narrow && !recent)
{
	if !changed { return 0 }
	if !narrow { return 1 }
	if recent { return 2 }
	return 3
}
