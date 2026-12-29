module contracts

fn settings_after_unreadable_user(allowed bool, present bool) bool
	ensures
		result
{
	chosen := settings_source(true, true, allowed, present, true)
	retry := settings_source(false, true, allowed, false, true)
	return (chosen == 2) == (allowed && !present) && retry == -1
}

fn guide_read_again(length int, own int) bool
	ensures
		result
{
	full := guide_end(true,true,own,length,length)
	section := guide_end(false,true,own,full,length)
	return (section == -1 && full == -1) || (full == length && section == own && own >= 0 && own <= length)
}

fn review_stale_line(side bool, quoted bool, same bool) bool
	ensures
		result
{
	prior := review_position(side,true,quoted,same)
	next := review_position(side,true,true,false)
	return !next && (!prior || side)
}
