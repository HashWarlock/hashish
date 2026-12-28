module contracts

pub fn surface_retire_step(revision i64, applying bool, closed bool) bool
	ensures
		result == (!closed && !applying && revision >= 0 && revision <= 9007199254740989)
{
	end := surface_reload(revision,applying,closed)
	if end < 0 { return false }
	if surface_read(true,true,end,revision) { return false }
	if surface_reload(end-1,true,false) != -1 { return false }
	if surface_access(true,true,false,true) { return false }
	return surface_read(true,true,end,end)
}

pub fn surface_revocation_step(before bool, viewer bool, packs bool, closed bool, attached bool, changed bool) bool
	ensures
		result == (before && viewer && packs && !closed && attached && changed)
{
	after := surface_access(viewer,packs,closed,false)
	return surface_delivery(before,after,attached,false,changed)
}

pub fn surface_stale_step(held i64, revision i64, viewer bool, pack bool, mounted bool, busy bool, closed bool) bool
	ensures
		result == (held >= 0 && held == revision && viewer && pack && mounted && !busy && !closed)
{
	grant := surface_access(viewer,pack,closed,busy)
	return surface_read(mounted,grant,revision,held)
}

pub fn surface_message_step(known bool, same bool, plain bool, count int, original bool, duplicate bool) bool
	ensures
		result == (known && same && plain && count >= 0 && count <= 32 && original && !duplicate)
{
	if !surface_message(known,same,plain,count) { return false }
	return surface_original(original,duplicate,true,false)
}

pub fn surface_round_step(prefix int, last int, integral i64) bool
	ensures
		result == (prefix >= 0 && prefix <= 999 && last >= 0 && last <= 9 && integral >= 0 && integral <= 9007199254740991 && !(prefix == 999 && last >= 5 && integral == 9007199254740991))
{
	digits := surface_digit(prefix,last)
	rounded := surface_thousandths(digits)
	whole := surface_carry(integral,rounded)
	if whole < 0 { return false }
	if last >= 5 && rounded != prefix + 1 { return false }
	if last < 5 && rounded != prefix { return false }
	if rounded == 1000 { return whole == integral + 1 }
	return whole == integral
}
