module contracts

pub fn plugin_text(points int, limit int, has_content bool) bool
	ensures
		result == (has_content && points > 0 && points <= limit)
{
	return has_content && points > 0 && points <= limit
}

// Order matters. Only a valid readable name reaches the ownership rules.
// A maker the tokenizer declines supplies no contradictory declaration.
pub fn plugin_verdict(single_file bool, unavailable bool, invalid_name bool, reserved bool,
	shadowed bool, duplicate bool, too_large bool, mismatch bool, invalid_fields bool) int
	ensures
		result >= 0 && result <= 9
		(result == 0) == (!single_file && !unavailable && !invalid_name && !reserved
			&& !shadowed && !duplicate && !too_large && !mismatch && !invalid_fields)
		(result == 1) == single_file
		(result == 2) == (!single_file && unavailable)
		(result == 3) == (!single_file && !unavailable && invalid_name)
		(result == 4) == (!single_file && !unavailable && !invalid_name && reserved)
		(result == 5) == (!single_file && !unavailable && !invalid_name && !reserved && shadowed)
		(result == 6) == (!single_file && !unavailable && !invalid_name && !reserved && !shadowed && duplicate)
		result != 7 || too_large
		result != 8 || mismatch
		result != 9 || invalid_fields
{
	if single_file { return 1 }
	if unavailable { return 2 }
	if invalid_name { return 3 }
	if reserved { return 4 }
	if shadowed { return 5 }
	if duplicate { return 6 }
	if too_large { return 7 }
	if mismatch { return 8 }
	if invalid_fields { return 9 }
	return 0
}

// A user-owned folder cannot satisfy the administrator's required list.
pub fn plugin_requirement(denied bool, found bool, admin bool, local bool) int
	ensures
		(result == 1) == denied
		(result == 2) == (!denied && (!found || (admin && local)))
		(result == 0) == (!denied && found && (!admin || !local))
{
	if denied { return 1 }
	if !found || (admin && local) { return 2 }
	return 0
}

pub fn plugin_read_limit(limit int, depth int) bool
	ensures
		result == (limit >= 1 && limit <= 65536 && depth >= 1 && depth <= 64)
{
	return limit >= 1 && limit <= 65536 && depth >= 1 && depth <= 64
}
