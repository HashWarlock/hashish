module contracts

// Mode 1 first, 2 quorum, 3 everyone, 4 majority. Result -1 invalid,
// 0 pending, 1 first response, 2 answer count, 3 winner, 4 no winner.
// Twice the vote count avoids rounding, including even electorates.
pub fn request_decision(mode int, people int, removed int, replies int, answers int, high int, needs int) int
	ensures
		result >= -1 && result <= 4
		result != 1 || (mode == 1 && replies > 0)
		result != 2 || ((mode == 2 && answers >= needs && needs > 0) || (mode == 3 && replies == people))
		result != 3 || (mode == 4 && high * 2 > people + removed)
		result != 4 || (mode == 4 && (high + people - replies) * 2 <= people + removed)
		mode != 4 || result != 0 || (high * 2 <= people + removed && (high + people - replies) * 2 > people + removed)
{
	if mode < 1 || mode > 4 || people < 0 || people > 4096 || removed < 0 || removed > 4096
		|| replies < 0 || replies > people || answers < 0 || answers > replies || high < 0
		|| high > answers || (mode == 2 && needs <= 0) { return -1 }
	if mode == 1 {
		if replies > 0 { return 1 }
		return 0
	}
	if mode == 2 {
		if answers >= needs { return 2 }
		return 0
	}
	if mode == 3 {
		if replies == people { return 2 }
		return 0
	}
	if high * 2 > people + removed { return 3 }
	if (high + people - replies) * 2 <= people + removed { return 4 }
	return 0
}

// Owners enter the implicit ordinary audience only with an effective
// non-owner grant. An explicit address needs a row anywhere on the path.
pub fn request_recipient(rank int, owner bool, named bool, has_row bool, ordinary int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (rank < 2 || rank > 4)
		result != 2 || (owner && ((named && !has_row) || (!named && ordinary < 2)))
		result != 1 || (!owner || (named && has_row) || (!named && ordinary >= 2))
{
	if rank < 2 || rank > 4 { return 0 }
	if owner && ((named && !has_row) || (!named && ordinary < 2)) { return 2 }
	return 1
}

// 1 person raise, 2 trusted raise, 3 reply, 4 withdrawal.
pub fn request_authority(action int, person bool, server bool, rank int, addressed bool, asker bool) bool
	ensures
		!result || (person != server && action >= 1 && action <= 4)
		action != 1 || result == (person && !server && rank >= 2 && rank <= 4)
		action != 2 || result == (server && !person)
		action != 3 || result == (person && !server && addressed && rank >= 2 && rank <= 4)
		action != 4 || result == (person && !server && asker)
{
	if action == 2 { return server && !person }
	if !person || server { return false }
	if action == 4 { return asker }
	return rank >= 2 && rank <= 4 && (action == 1 || (action == 3 && addressed))
}

pub fn request_commit(opened i64, now i64, expires i64, open bool, admitted bool, same_audience bool) bool
	ensures
		result == (opened > 0 && now >= opened && now < expires && open && admitted && same_audience)
{
	return opened > 0 && now >= opened && now < expires && open && admitted && same_audience
}
