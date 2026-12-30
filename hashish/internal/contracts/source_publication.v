module contracts

// Publication of reviewed manifests. The host derives identity from a
// canonical request and reopens each approved file at the commit boundary.
pub fn publication_package(approved bool, identity bool, reviewed bool, valid bool, current bool) bool
	ensures
		result == (approved && identity && reviewed && valid && current)
{
	return approved && identity && reviewed && valid && current
}

// Only a dependency outside the package, present but disabled and not
// already offered, can be selected with this installation.
pub fn publication_offer(internal bool, present bool, enabled bool, repeated bool) bool
	ensures
		result == (!internal && present && !enabled && !repeated)
{
	return !internal && present && !enabled && !repeated
}

// Add requires an absent source, a fresh lookup and unchanged switch
// offers. Updates require a live source and the original record revision.
pub fn publication_fresh(adding bool, listed bool, revision int, current int, same bool, offers bool) bool
	ensures
		!result || (same && revision == current)
		!result || (adding != listed)
		!adding || (result == (!listed && revision == 0 && current == 0 && same && offers))
		adding || (result == (listed && revision > 0 && revision == current && same))
{
	if !same || revision != current { return false }
	if adding { return !listed && revision == 0 && offers }
	return listed && revision > 0
}

// Existing claims survive until their source has a passing replacement.
// A refused replacement restores its old claims on the next pass.
pub fn publication_reserved(present bool, replacing bool, refused bool) bool
	ensures
		result == (present && (!replacing || refused))
{
	return present && (!replacing || refused)
}

pub fn publication_candidate(active bool, held bool, claimants int) bool
	ensures
		result == (active && !held && claimants == 1)
{
	return active && !held && claimants == 1
}

pub fn publication_change(found bool, selected bool, allowed bool, repeated bool) bool
	ensures
		result == (found && selected && allowed && !repeated)
{
	return found && selected && allowed && !repeated
}

// Once prepared, the entire accepted projection is saved at one new
// revision. A stale or exhausted revision cannot publish a partial view.
pub fn publication_commit(grant bool, expected int, actual int, matches bool, changes int, total int) bool
	ensures
		!result || (grant && matches && expected == actual)
		!result || (actual >= 0 && actual < 2147483647)
		!result || (changes >= 1 && changes <= 256 && total >= 0 && total <= 256)
		result == (grant && matches && expected == actual && actual >= 0 && actual < 2147483647
			&& changes >= 1 && changes <= 256 && total >= 0 && total <= 256)
{
	if !grant || !matches || actual != expected || actual < 0 || actual >= 2147483647 {
		return false
	}
	return changes >= 1 && changes <= 256 && total >= 0 && total <= 256
}

pub fn publication_removed(owned bool, found bool, revision int, current int) bool
	ensures
		result == (owned && found && revision > 0 && revision == current)
{
	return owned && found && revision > 0 && revision == current
}
