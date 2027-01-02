module contracts

// Only the exact admitted page may post. The request secret comes
// from that page and is independent of the provider's OAuth state.
pub fn provider_page_request(live bool, host bool, path bool, get bool, post bool, origin bool, key bool, json bool, size int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (live && host && path && get && !post && size == 0)
		(result == 2) == (live && host && path && !get && post && origin && key && json && size > 0 && size <= 32768)
{
	if !live || !host || !path || get == post { return 0 }
	if get && size == 0 { return 1 }
	if post && origin && key && json && size > 0 && size <= 32768 { return 2 }
	return 0
}

// An operation requiring fresh consent cannot borrow a sign-in from
// another tab, including one on the same item.
pub fn provider_page_match(live bool, flow bool, item bool, target bool, method bool, local_only bool, started_here bool) bool
	ensures
		result == (live && flow && item && target && method && (!local_only || started_here))
		!result || !local_only || started_here
{
	return live && flow && item && target && method && (!local_only || started_here)
}

// 1 immediate method, 2 ask which method, 3 choose by a row.
// A single key choice needs no extra press. A browser always does.
pub fn provider_page_start(style int, count int, browser bool, mount bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (count > 0 && ((mount && style == 3 && count == 1 && !browser) || (!mount && (style == 1 || (style == 2 && count == 1)))))
		(result == 2) == (!mount && style == 2 && count > 1)
		(result == 3) == (!mount && style == 3 && count > 0)
		!mount || !browser || result == 0
{
	if count <= 0 { return 0 }
	if mount {
		if style == 3 && count == 1 && !browser { return 1 }
		return 0
	}
	if style == 1 || (style == 2 && count == 1) { return 1 }
	if style == 2 { return 2 }
	if style == 3 { return 3 }
	return 0
}

// 0 keep the blank tab, 1 send to the approved address, 2 close.
// A completion, cancellation, or another method must never navigate it.
pub fn provider_page_tab(current bool, working bool, approved_url bool, device bool, question bool, default_way bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (current && working && approved_url)
		(result == 0) == (current && working && !approved_url && !device && (!question || default_way))
{
	if !current || !working { return 2 }
	if approved_url { return 1 }
	if device || (question && !default_way) { return 2 }
	return 0
}

// A cancel may pass an outstanding submission, never a replacement.
pub fn provider_page_event(active bool, turn bool, revision bool, busy bool, cancel bool) bool
	ensures
		result == (active && turn && (cancel || (revision && !busy)))
		!result || turn
{
	return active && turn && (cancel || (revision && !busy))
}

pub fn provider_page_answer(working bool, question bool, visible bool, current bool, size int, choice bool, listed bool) bool
	ensures
		result == (working && question && visible && current && size > 0 && size <= 8192 && (!choice || listed))
{
	return working && question && visible && current && size > 0 && size <= 8192 && (!choice || listed)
}

// A late or duplicate provider reply cannot update another attempt.
pub fn provider_page_delivery(live bool, same bool, running bool, busy bool, expected i64, actual i64) bool
	ensures
		result == (live && same && running && busy && expected > 0 && expected == actual)
{
	return live && same && running && busy && expected > 0 && expected == actual
}

// Only reviewed labels with one retry strategy may leave the server.
pub fn provider_page_failure(label bool, repeat bool, choose bool) bool
	ensures
		result == (label && (repeat != choose))
		!result || label
{
	return label && repeat != choose
}

pub fn provider_retry_option(failed bool, repeat bool, previous bool) bool
	ensures
		result == (failed && repeat && previous)
{
	return failed && repeat && previous
}

// External status is advisory. A view which initiated a sign-in must
// wait for the result of its own attempt.
pub fn provider_page_observer(live bool, distinct bool, matches bool, idle bool, selected bool) bool
	ensures
		result == (live && distinct && matches && idle && selected)
		!result || (live && distinct && idle)
{
	return live && distinct && matches && idle && selected
}
