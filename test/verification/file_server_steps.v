module contracts

pub fn file_link_step(person bool, same bool, member bool, before i64, after i64, until i64,
	issued i64, expiry i64, now i64, route bool, exists bool) bool
	ensures
		result
{
	active := file_session(person, same, member, before, after, until, now)
	serve := file_ticket(route, active, exists, issued, expiry, now)
	return !serve || (person && same && member && route && exists && before == after && after > 0
		&& now >= issued && now < expiry && now < until)
}

pub fn file_stream_step(open bool, before bool, after bool, same_file bool, remaining i64, got int) bool
	ensures
		result
{
	want := file_chunk(remaining)
	serve := file_send(open, before, after, same_file, want, got)
	return !serve || (open && before && after && same_file && got == want && got >= 1
		&& got <= 262144 && got <= remaining)
}

pub fn file_listing_step(total int, allowed bool, current bool) bool
	ensures
		result
{
	shown := file_page(total, 0, false, allowed)
	more := file_page(total, shown, true, allowed && current)
	return more == 0 || (allowed && current && more <= total && more <= 400)
}

pub fn file_attachment_step(route bool, grant bool, stored bool, directory bool, issued i64,
	deadline i64, now i64, size i64) bool
	ensures
		result
{
	slot := file_ticket(route, grant, stored, issued, deadline, now)
	write := file_write(grant, slot, directory, true, false, false, size)
	return !write || (stored && route && directory && grant && now >= issued && now < deadline
		&& size >= 0 && size <= (i64(2147483647) + 1))
}
