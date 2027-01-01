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

// An unavailable read cannot feed a follower through the normal success
// path. Restoring a grant never revives an obsolete read token.
fn settings_read_delivery(token i64, active i64, generation i64, destination i64,
	current bool, allowed bool, unread bool) bool
	ensures
		result
{
	live := settings_accept(true, active, token, current)
	send := settings_deliver(generation, destination, true, allowed, live, unread)
	return !send || (allowed && current && !unread && token > 0 && token == active
		&& generation > 0 && destination == generation)
}

fn settings_retry_then_stop(installed bool, unread bool) bool
	ensures
		result
{
	first := settings_failure(true, false, installed, false, false, unread)
	second := settings_failure(true, false, installed, false, first == 1, unread)
	late := settings_failure(second != -1, false, installed, true, true, false)
	return first == 1 && second == -1 && late == 0
}

// An unused stderr budget cannot subsidize stdout, or vice versa.
fn settings_both_pipes(limit int, out int, more_out int, diag int, more_diag int) bool
	ensures
		result
{
	accept := settings_fits(limit, out, more_out) && settings_fits(limit, diag, more_diag)
	return !accept || (out + more_out <= limit && diag + more_diag <= limit
		&& out + more_out + diag + more_diag <= 33554432)
}
