module contracts

// Trusted test bindings open only in server fixtures. A cancelled read
// cannot populate a cache, even if its adapter produced a workspace.
pub fn fixture_things_bound(live bool, server bool, registered bool, cancelled bool,
	workspace bool) bool
	ensures
		result == (live && server && registered && !cancelled && workspace)
		!result || (live && server && registered)
		!cancelled || !result
{
	return live && server && registered && !cancelled && workspace
}

// Reads of a single row stop after one page. Collection reads have a
// bounded page count and reject a repeated cursor before another fetch.
// 0 discard the read, 1 return the complete set, 2 fetch another page.
pub fn fixture_thing_page(live bool, cancelled bool, single bool, count int,
	pages int, bytes int, more bool, repeated bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (live && !cancelled && pages >= 1 && pages <= 128
			&& bytes >= 1 && bytes <= 4194304 && count >= 0 && count <= 100
			&& ((single && count <= 1 && pages == 1)
				|| (!single && (!more || (!repeated && pages < 128)))))
		!single || result == 0 || (count <= 1 && pages == 1 && result == 1)
		result != 2 || (!single && more && !repeated && pages < 128)
		result != 1 || single || !more
		!repeated || single || !more || result == 0
{
	if !live || cancelled || count < 0 || count > 100 || bytes < 1 || bytes > 4194304
		|| pages < 1 || pages > 128 { return 0 }
	if single {
		if pages != 1 || count > 1 { return 0 }
		return 1
	}
	if !more { return 1 }
	if repeated || pages == 128 { return 0 }
	return 2
}

// 1 change rung, 2 enable extra, 3 disable extra, 4 inherit, 5 remove.
// The adapter still checks the actor's authority at write time.
pub fn fixture_share_action(live bool, identified bool, writable bool, valid bool,
	choice int, enabled bool) int
	ensures
		result >= 0 && result <= 5
		(result > 0) == (live && identified && writable && valid && choice >= 1 && choice <= 4)
		result != 1 || choice == 1
		result != 2 || (choice == 2 && !enabled)
		result != 3 || (choice == 2 && enabled)
		result != 4 || choice == 3
		result != 5 || choice == 4
{
	if !live || !identified || !writable || !valid { return 0 }
	if choice == 1 { return 1 }
	if choice == 2 { return if enabled { 3 } else { 2 } }
	if choice == 3 { return 4 }
	if choice == 4 { return 5 }
	return 0
}

// A workspace receipt can be reused only by the same authorized request.
// Creation and the requested privacy setting share one commit.
pub fn fixture_make_place(found bool, editor bool, units int, known bool, same bool, count int) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (found && editor && units >= 1 && units <= 200)
		(result == 1) == (found && editor && units >= 1 && units <= 200 && known && same)
		(result == 2) == (found && editor && units >= 1 && units <= 200 && !known
			&& count >= 0 && count < 512)
		!known || same || result == 0
{
	if !found || !editor || units < 1 || units > 200 { return 0 }
	if known { return if same { 1 } else { 0 } }
	if count < 0 || count >= 512 { return 0 }
	return 2
}
