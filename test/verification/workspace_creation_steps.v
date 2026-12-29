module contracts

fn creation_after_hook(rank int, latest int, installed bool, registered bool, current bool, cancelled bool) bool
	ensures
		!result || (rank >= 3 && latest >= 3 && installed && registered && current && !cancelled)
{
	chosen := creation_offered(rank, false, 2, true, true, false)
	offered := creation_offered(latest, false, 2, installed, true, false)
	return chosen && creation_turn(offered, current, registered, cancelled)
}

fn no_duplicate_default(rank int, worker bool, holds bool, current bool) bool
	ensures
		!result
{
	return creation_turn(creation_offered(rank, worker, 3, true, holds, true), current, true, false)
}

fn creation_hook_only(rank int, holds bool, worker bool) bool
	ensures
		!result
{
	refresh := creation_refresh(true, true, true, true)
	offer := creation_offered(rank, worker, 2, true, holds, false)
	return refresh || creation_turn(offer, true, false, false)
}
