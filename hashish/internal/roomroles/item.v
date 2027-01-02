module roomroles

import hashish.internal.contracts

// 'opened' runs from the workspace displaying the item up to Pi. Resolve
// the home suffix with the item's own rows first. Reject unrelated paths.
// The caller supplies the live placement from the same revision as grants.
pub fn decide_item(own string, groups []string, opened []Step, grants []Grant, item string, home string) !Answer {
	if !valid(item) || opened.len !in 1 .. 130 || opened.any(it.at == item) {
		return error(invalid)
	}
	start := opened.map(it.at).index(home)
	if start < 0 { return error(invalid) }
	mut side := [Step{ at: item }]
	side << opened[start..]
	base := decide(own, groups, side, grants)!
	if start == 0 { return base }
	through := decide(own, groups, opened, grants)!
	denied := base.role == 'none' && grants.any(it.at == item && it.role == 'none'
		&& (it.party == own || it.party in groups))
	before := ranks.index(base.role)
	rank := contracts.item_rank(before, denied, true, ranks.index(through.role))
	if rank == 0 { return Answer{} }
	if rank == before { return base }
	return Answer{ranks[rank], through.at, through.party, base.extras}
}
