module contracts

// Only a configured person or one resolved by a trusted setup function
// may start a page. Never fall back to a default identity after a refusal.
pub fn fixture_page_identity(active bool, explicit bool, lookup bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (active && explicit && !lookup)
		(result == 2) == (active && lookup && !explicit)
		result == 0 || (active && explicit != lookup)
{
	if !active || explicit == lookup { return 0 }
	if lookup { return 2 }
	return 1
}

pub fn fixture_page_access(active bool, signed_in bool, same bool, person bool, session bool) bool
	ensures
		result == (active && signed_in && same && person && session)
		!result || (active && same && session)
{
	return active && signed_in && same && person && session
}

// 0 rejects the input, 1 retains a failure, 2 a waiting note, and 3
// a page log. Overflow is visible even if the dropped item was a note.
pub fn fixture_report(server bool, live bool, valid bool, kind string, total int) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!server || !live || !valid || total < 0)
		(result == 4) == (server && live && valid && total >= 1024)
		(result == 2) == (server && live && valid && total >= 0 && total < 1024 && kind == 'apply_waiting')
		(result == 3) == (server && live && valid && total >= 0 && total < 1024 && kind == 'page_error')
		result != 1 || (total < 1024 && kind != 'apply_waiting' && kind != 'page_error')
{
	if !server || !live || !valid || total < 0 { return 0 }
	if total >= 1024 { return 4 }
	if kind == 'apply_waiting' { return 2 }
	if kind == 'page_error' { return 3 }
	return 1
}

pub fn fixture_report_clean(errors int, page_errors int, dropped int) bool
	ensures
		result == (errors == 0 && page_errors == 0 && dropped == 0)
{
	return errors == 0 && page_errors == 0 && dropped == 0
}
