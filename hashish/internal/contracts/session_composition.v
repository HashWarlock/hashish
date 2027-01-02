module contracts

// A wrap contributes exactly one store to this host. Its registration
// and every use require a live, approved owner and the same directory.
pub fn session_wrap_admit(host bool, bound bool, approved bool, intact bool, repeated bool, count int) bool
	ensures
		result == (host && bound && approved && intact && !repeated && count >= 0 && count < 64)
{
	return host && bound && approved && intact && !repeated && count >= 0 && count < 64
}

pub fn session_retry_route(refused bool, replaced bool, resolved bool, live bool, same_agent bool) bool
	ensures
		result == (refused && replaced && resolved && live && same_agent)
{
	return refused && replaced && resolved && live && same_agent
}
