module contracts

// 0 needs a leading letter, 1 may end, 2 follows a hyphen, 3 rejects.
// Symbols are 1 lowercase ASCII, 2 digit, 3 hyphen, 4 period, 0 other.
pub fn app_transition(state int, symbol int) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (state == 1 && symbol == 4)
		(result == 2) == (state == 1 && symbol == 3)
		(result == 1) == (state >= 0 && state <= 2 && (symbol == 1 || (state > 0 && symbol == 2)))
		state != 3 || result == 3
{
	if state < 0 || state > 2 { return 3 }
	if symbol == 1 || (state > 0 && symbol == 2) { return 1 }
	if state == 1 && symbol == 3 { return 2 }
	if state == 1 && symbol == 4 { return 0 }
	return 3
}

pub fn app_complete(size int, state int) bool
	ensures
		result == (size >= 1 && size <= 256 && state == 1)
{
	return size >= 1 && size <= 256 && state == 1
}

// 0 refuses, 1 leaves the existing selection, 2 sets the selection.
pub fn home_choice(valid bool, trusted bool, signed bool, owner bool, offer bool, chosen bool) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (valid && (trusted || (!offer && signed && owner)))
		(result == 1) == (valid && trusted && offer && chosen)
		result != 2 || !offer || !chosen
{
	if !valid || (!trusted && (offer || !signed || !owner)) { return 0 }
	return if offer && chosen { 1 } else { 2 }
}

pub fn workspace_open_edit(live bool, trusted bool, signed bool, rank int) bool
	ensures
		result == (live && (trusted || (signed && (rank == 3 || rank == 4))))
		!result || live
{
	return live && (trusted || (signed && (rank == 3 || rank == 4)))
}

pub fn setting_commit(opened i64, now i64, actor bool, authority bool, same bool) bool
	ensures
		result == (opened >= 0 && now >= opened && now <= 9007199254740991 && actor && authority && same)
		!result || actor && authority && same
{
	return opened >= 0 && now >= opened && now <= 9007199254740991 && actor && authority && same
}

pub fn mark_definition(scalar bool, numeric bool, rises bool, fallback bool) bool
	ensures
		result == (scalar && fallback && (!rises || numeric))
{
	return scalar && fallback && (!rises || numeric)
}

// 0 refuses, 1 keeps an equal rising value, 2 clears to the fallback,
// 3 writes a new value. Compare with the previous committed value.
pub fn mark_effect(permitted bool, current bool, valid bool, rises bool, lower bool, same bool, fallback bool) int
	ensures
		result >= 0 && result <= 3
		(result > 0) == (permitted && current && valid && !(rises && lower))
		result != 1 || rises && same
		result != 2 || fallback && (!rises || (!lower && !same))
		result != 3 || !fallback && (!rises || (!lower && !same))
{
	if !permitted || !current || !valid || (rises && lower) { return 0 }
	if rises && same { return 1 }
	return if fallback { 2 } else { 3 }
}

pub fn fact_update(row_matches bool, shape bool, has_summary bool, current bool, valid bool) bool
	ensures
		result == (row_matches && shape && (!has_summary || (current && valid)))
		!result || !has_summary || current
{
	return row_matches && shape && (!has_summary || (current && valid))
}

// 0 hidden, 1 read without conversion, 2 require a validated migration.
pub fn summary_read(live bool, stored int, active int, same bool, migration bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && stored > 0 && stored == active && same)
		(result == 2) == (live && stored > 0 && stored < active && migration)
{
	if !live || stored <= 0 || stored > active { return 0 }
	if stored == active { return if same { 1 } else { 0 } }
	return if migration { 2 } else { 0 }
}

pub fn summary_registration(prior int, next int, same bool, migration bool) bool
	ensures
		result == (prior >= 0 && next > 0 && (prior == 0 || (prior == next && same) || (prior < next && migration)))
		!result || next >= prior
{
	return prior >= 0 && next > 0 && (prior == 0 || (prior == next && same) || (prior < next && migration))
}
