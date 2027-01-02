module contracts

// 1 ordinary item, 2 child workspace, 3 a single local default.
// The test catalog has no make declaration on a protected board.
pub fn creation_offered(rank int, worker bool, kind int, installed bool, holds bool, occupied bool) bool
	ensures
		!result || installed && rank >= 3 && rank <= 4 && kind >= 1 && kind <= 3
		kind != 1 || result == (installed && rank >= 3 && rank <= 4)
		kind != 2 || result == (installed && holds && rank >= 3 && rank <= 4)
		kind != 3 || result == (installed && !occupied && (rank == 4 || (rank == 3 && !worker)))
{
	if !installed || rank < 3 || rank > 4 { return false }
	if kind == 1 { return true }
	if kind == 2 { return holds }
	return kind == 3 && !occupied && (!worker || rank == 4)
}

// Visible choices depend only on the active declarations, workspace,
// rank and occupancy. A hook replacement changes the write generation
// independently of whether it changes a menu.
pub fn creation_refresh(loaded bool, same_rank bool, same_catalog bool, same_override bool) bool
	ensures
		result == (!loaded || !same_rank || !same_catalog || !same_override)
{
	return !loaded || !same_rank || !same_catalog || !same_override
}

pub fn creation_turn(offered bool, same_binding bool, same_registration bool, cancelled bool) bool
	ensures
		result == (offered && same_binding && same_registration && !cancelled)
{
	return offered && same_binding && same_registration && !cancelled
}
