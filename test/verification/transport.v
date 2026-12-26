module contracts

// One transaction after decoding, authorizing and validating a page.
// A nonempty state page can be lost at any cut in the transport or stdout.
// Action 0 leaves the reader at its original point. 1 means the reader
// committed but the acknowledgement was lost. 2 means both peers committed.
pub fn page_cut(active u64, sender u64, cursor int, source i64, count int, advertised i64,
	bytes int, written int, lost bool) (step int, reader int, origin int)
	ensures
		step >= 0 && step <= 2
		origin >= cursor && reader >= origin
		(step != 0) == (active != 0 && sender == active && cursor >= 0 && source == cursor
			&& count > 0 && count <= 16 && cursor <= 2147483647 - count
			&& advertised == cursor + count && bytes > 0 && bytes <= 512 && written == bytes)
		(step == 0 && reader == cursor) || (step > 0 && reader == cursor + count)
		(step == 2) == (step > 0 && !lost)
		(step == 2 && origin == reader) || (step != 2 && origin == cursor)
{
	if !connection_callback(active, sender) { return 0, cursor, cursor }
	through := link_page(cursor, source, count, false)
	if follow_offer(cursor, through, advertised, false, true) != 1 { return 0, cursor, cursor }
	ack, next := follow_commit(active, sender, cursor, through, bytes, written)
	if !ack { return 0, next, cursor }
	if lost { return 1, next, cursor }
	action, applied := link_command('a', 1, true, true, false, cursor, through)
	return action, next, applied
}

// Reconnect at the reader's committed cursor on a fresh authorized link.
// An empty greeting at the last delivered cursor consumes no output.
// A real next page starts strictly after everything already emitted.
pub fn reconnect_after_cut(cursor int, count int, incoming int, lost bool) (offer int, at int, first bool)
	requires
		cursor >= 0 && count > 0 && count <= 16 && cursor <= 2147483647 - count
		incoming >= 0 && incoming <= 16 && cursor + count <= 2147483647 - incoming
	ensures
		at == cursor + count
		(offer == 0 && !first && incoming == 0) || (offer == 1 && first && incoming > 0)
{
	_, next, _ := page_cut(1, 1, cursor, cursor, count, cursor + count, 100, 100, lost)
	end := link_page(next, next, incoming, true)
	action := follow_offer(next, end, end, true, true)
	fresh := incoming > 0 && link_revision(next, 0, cursor + count + 1)
	return action, next, fresh
}

// Simulate an allowed or denied retry, followed by one waiting timer.
// The clock, registration, offline hold and retry budget must all agree.
// No other control event or delivered page occurs between the two steps.
pub fn replacement_timer(now i64, tick i64, opened i64, woken i64, backoff int,
	registered u64, timer u64, failures int, offline bool, diagnostic bool,
	status int) (starts bool, used int, due i64)
	requires
		now >= 0 && now <= 9223372036854749807
		opened >= -1 && opened <= now && woken >= -1 && woken <= now
		backoff >= 250 && backoff <= 5000
		failures >= 0 && failures <= 5
	ensures
		used >= failures && used <= 5
		offline == false || (used == failures && !starts)
		!starts || (used == failures + 1 && !diagnostic && (status == -1 || status == 0))
		!starts || (registered != 0 && registered == timer && tick >= due && due >= now)
		!starts || (due > now || (woken >= 0 && now - woken <= 26000))
		starts == (!offline && !diagnostic && (status == -1 || status == 0) && failures < 5
			&& registered != 0 && timer == registered && tick >= due && tick <= 9223372036854749807)
{
	deadline, _ := connection_retry(now, opened, woken, offline, backoff)
	allowed, next := follow_retry(failures, offline, diagnostic, status)
	if !allowed || offline || !connection_clock(now, tick) { return false, next, deadline }
	action := connection_timer(registered, timer, tick, deadline, now, true, false)
	return action == 1, next, deadline
}
