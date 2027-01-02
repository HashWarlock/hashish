module contracts

// A lost reply can hide a successful commit. Read behind the operation
// before reclaiming anything. 0 retry later, 1 discard, 2 preserve.
pub fn vault_binding_recovery(known bool, bound bool, exact bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!known || !exact)
		(result == 1) == (known && !bound && exact)
		(result == 2) == (known && bound && exact)
		!bound || result != 1
{
	if !known || !exact { return 0 }
	return if bound { 2 } else { 1 }
}

// At reservation time retry only a token collision. An unknown response
// cannot publish a token, even if an earlier reservation succeeded.
pub fn vault_reservation(attempt int, reserved bool, collision bool, current bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (attempt >= 0 && attempt < 4 && current && reserved && !collision)
		(result == 2) == (attempt >= 0 && attempt < 3 && current && !reserved && collision)
{
	if !current || attempt < 0 || attempt >= 4 || reserved == collision { return 0 }
	if reserved { return 1 }
	return if attempt < 3 { 2 } else { 0 }
}
