module contracts

// Pi host bridge v1 numbers are safe positive integers. Never wrap a
// generation into a previous document's ready or signedOut acknowledgement.
pub fn bridge_next(last i64, signed_out bool) i64
	ensures
		(result > 0) == (!signed_out && last >= 0 && last < 9007199254740991)
		result >= 0 && result <= 9007199254740991
		result == 0 || result == last + 1
{
	if signed_out || last < 0 || last >= 9007199254740991 { return 0 }
	return last + 1
}

// 0 ignore, 1 report a malformed known message, 2 take, 3 cover a
// foreign page. Only a page hello in another integer version is foreign.
pub fn bridge_read(current bool, page_hello bool, integer bool, known bool, valid bool) int
	ensures
		result >= 0 && result <= 3
		(result == 3) == (!current && page_hello && integer)
		(result == 2) == (current && known && valid)
		(result == 1) == (current && known && !valid)
{
	if !current {
		if page_hello && integer { return 3 }
		return 0
	}
	if !known { return 0 }
	if valid { return 2 }
	return 1
}

pub fn bridge_ack(expected i64, received i64, signed_out bool) bool
	ensures
		result == (!signed_out && expected >= 1 && received >= expected && received <= 9007199254740991)
{
	if signed_out || expected <= 0 || received < expected { return false }
	return received <= 9007199254740991
}

// Origin, subscription and frame source come from the embedder.
pub fn bridge_accept(active bool, live bool, origin bool, main_frame bool, envelope bool, bytes int) bool
	ensures
		result == (active && live && origin && main_frame && envelope && bytes > 0 && bytes <= 524288)
{
	if !active || !live || !origin || !main_frame { return false }
	return envelope && bytes >= 1 && bytes <= 524288
}

pub fn bridge_path(length int, rooted bool, authority bool, forbidden bool, segments bool) bool
	ensures
		result == (rooted && !authority && !forbidden && segments && length >= 1 && length <= 2048)
{
	if !rooted || authority || forbidden || !segments { return false }
	return length > 0 && length <= 2048
}

// A document cannot be made visible using an old visit's paint.
pub fn bridge_ready(visited bool, visible bool, rendered bool, owed bool, frames int, sequence i64) bool
	ensures
		result == (visited && visible && rendered && owed && frames == 2 && sequence > 0 && sequence <= 9007199254740991)
{
	if !visited || !visible || !rendered || !owed || frames != 2 { return false }
	return sequence > 0 && sequence <= 9007199254740991
}

pub fn bridge_update(hello bool, visited bool, old i64, next i64) bool
	ensures
		result == ((hello || visited) && old >= 0 && next > old && next <= 9007199254740991)
{
	if !hello && !visited { return false }
	return old >= 0 && next > old && next <= 9007199254740991
}

// Retry after navigation settles, once. A second failure is a fallback
// for a loading document only. 0 no effect, 1 defer, 2 hello, 3 fallback.
pub fn bridge_failure(navigating bool, asking bool, shown bool, fallback bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == navigating
		(result == 2) == (!navigating && !asking)
		(result == 3) == (!navigating && asking && !shown && !fallback)
{
	if navigating { return 1 }
	if !asking { return 2 }
	if shown || fallback { return 0 }
	return 3
}

// A user can elect to show an existing document only in a slow load
// or fallback. No user action can override sign-out.
pub fn bridge_show(signed_out bool, document bool, loading bool, slow bool, fallback bool) bool
	ensures
		result == (!signed_out && document && (fallback || (loading && slow)))
{
	if signed_out || !document { return false }
	return fallback || (loading && slow)
}

// A successful login is followed by measurement or load. Only a
// refused redemption gets one extra attempt. 1 login, 2 retry,
// 3 check transport, 4 stop requesting a new sign-in.
pub fn bridge_login(success bool, failed bool, redeeming bool, refused_once bool) int
	ensures
		result >= 1 && result <= 4
		(result == 1) == (success && !failed)
		(result == 3) == failed
		(result == 4) == (!failed && !success && redeeming && refused_once)
{
	if failed { return 3 }
	if success { return 1 }
	if redeeming && refused_once { return 4 }
	return 2
}

// One automatic recovery per uninterrupted outage. A newly shown page
// or a manual sign-in starts a new recovery budget.
pub fn bridge_recover(recovered bool, crashed bool, browser_gone bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == recovered
		(result == 1) == (!recovered && !crashed && !browser_gone)
		(result == 2) == (!recovered && crashed && !browser_gone)
		(result == 3) == (!recovered && browser_gone)
{
	if recovered { return 0 }
	if browser_gone { return 3 }
	if crashed { return 2 }
	return 1
}

// A hello always starts a new two-frame wait. Only freshly applied
// values can delay an outstanding ready on a page that consumes them.
pub fn bridge_settle(hello bool, owed bool, apply bool, metrics bool) bool
	ensures
		result == (hello || (owed && apply && metrics))
{
	return hello || (owed && apply && metrics)
}

pub fn bridge_preference(visible bool, answered bool, changed bool) bool
	ensures
		result == (visible && answered && changed)
{
	return visible && answered && changed
}

pub fn bridge_capability(visible bool, answered bool, known bool) bool
	ensures
		result == (visible && answered && known)
{
	return visible && answered && known
}
