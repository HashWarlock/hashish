module contracts

// Workspace rights use the existing roomroles ranks. Operation 1 is
// presence, 2 request, 3 move, 4 rename, 5 hide, 6 share. A worker's
// session is checked by the caller before this pure decision.
pub fn workspace_right(rank int, worker bool, operation int) bool
	ensures
		!result || (rank >= 1 && rank <= 4 && operation >= 1 && operation <= 6)
		operation != 1 || result == (rank >= 1 && rank <= 4)
		operation != 2 || result == (!worker && rank >= 2 && rank <= 4)
		(operation != 3 && operation != 4) || result == (rank >= 3 && rank <= 4)
		operation != 5 || result == (rank == 4 || (!worker && rank == 3))
		operation != 6 || result == (rank == 4)
{
	if rank <= 0 || rank > 4 { return false }
	if operation == 1 { return true }
	if operation == 2 { return !worker && rank >= 2 }
	if operation == 3 || operation == 4 { return rank >= 3 }
	if operation == 5 { return rank == 4 || (!worker && rank == 3) }
	return operation == 6 && rank == 4
}

// 0 no workspace permission, 1 invalid location, 2 needs Admin, 3 allowed.
// A caller cannot use the kind-specific refusal to inspect a foreign row.
pub fn placement_action(permitted bool, candidate bool, guarded bool, rank int) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (!permitted || rank < 1 || rank > 4)
		result != 1 || !candidate
		result != 2 || (candidate && guarded && rank < 4)
		(result == 3) == (permitted && candidate && rank >= 1 && rank <= 4 && (!guarded || rank == 4))
{
	if !permitted || rank < 1 || rank > 4 { return 0 }
	if !candidate { return 1 }
	if guarded && rank != 4 { return 2 }
	return 3
}

pub fn placement_visible(above bool, quiet bool, guarded bool, switched bool, shown bool) bool
	ensures
		!result || above
		!switched || result == (above && shown)
		switched || result == (above && (guarded || !quiet))
{
	if !above { return false }
	if switched { return shown }
	return guarded || !quiet
}

// 0 omitted, 1 bare management row, 2 a row the reader may open.
pub fn placement_row(here bool, visible bool, opens bool, places bool, move bool, hide bool, share bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (opens && visible)
		result != 1 || (places && ((here && move) || (!here && hide))) || (share && visible)
		visible || result == 0 || (!here && hide && places)
{
	if opens && visible { return 2 }
	if !visible && (here || !hide) { return 0 }
	if places && ((here && move) || (!here && hide)) { return 1 }
	return if visible && share { 1 } else { 0 }
}

pub fn placement_move(destination bool, origin bool, shares bool, below bool, available bool) bool
	ensures
		result == (destination && origin && shares && (!below || available))
		!result || origin && shares
		!below || available || !result
{
	return destination && origin && shares && (!below || available)
}

// 0 denied, 1 not offered by picker, 2 protected owner, 3 group outside
// its managing subtree, 4 permitted. Existing grants never authorize
// a change to themselves without the caller's independent share right.
pub fn workspace_assignment(share bool, offered bool, protected bool, outside bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == !share
		(result == 1) == (share && !offered)
		result != 2 || (share && offered && protected)
		result != 3 || (share && offered && outside && !protected)
		(result == 4) == (share && offered && !protected && !outside)
{
	if !share { return 0 }
	if !offered { return 1 }
	if protected { return 2 }
	if outside { return 3 }
	return 4
}

pub fn workspace_turn(signed bool, permitted bool, opened i64, now i64) bool
	ensures
		result == (signed && permitted && opened >= 0 && now >= opened && now <= 9007199254740991)
		!result || signed && permitted
		now >= opened || !result
{
	return signed && permitted && opened >= 0 && now >= opened && now <= 9007199254740991
}
