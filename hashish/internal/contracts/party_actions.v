module contracts

// Workers can take back people only when those people are visible:
// pending newcomers and links to unavailable items are excluded.
pub fn party_revoke(share bool, same bool, worker bool, remove bool, pending bool, visible bool) bool
	ensures
		result == (share && same && (!worker || !remove || (!pending && visible)))
		!result || !worker || !remove || (!pending && visible)
{
	return share && same && (!worker || !remove || (!pending && visible))
}

// A locally managed person may also appear on a provider roster. Their
// creator, not the number of enrollments, decides who may remove them.
pub fn party_forget(owner bool, found bool, protected bool, external bool) bool
	ensures
		result == (owner && found && !protected && !external)
		!result || (owner && !external)
{
	return owner && found && !protected && !external
}

pub fn party_offer(share bool, found bool, owner bool, together bool, protected bool) bool
	ensures
		result == (share && found && (owner || together) && !protected)
		!result || (share && !protected)
{
	return share && found && (owner || together) && !protected
}
