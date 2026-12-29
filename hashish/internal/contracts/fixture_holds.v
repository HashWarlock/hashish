module contracts

// Hold 1 belongs to the prebound probe. Never reuse a released or
// denied dynamic id within a connection. Bound failed opens as well.
pub fn fixture_bind(auth bool, local bool, plain bool, id i64, last i64, count int) bool
	ensures
		result == (auth && local && plain && last >= 1 && last < 257 && id == last + 1
			&& count >= 0 && count < 32)
		!result || (id >= 2 && id <= 257)
		!result || id > last
{
	if last < 1 || last >= 257 || count < 0 || count >= 32 { return false }
	return auth && local && plain && id == last + 1
}

pub fn fixture_held_call(auth bool, attached bool, live bool, granted bool,
	seq i64, expected int, method i64) bool
	ensures
		result == (auth && attached && live && granted && expected >= 1 && expected <= 256
			&& seq == expected && method >= 0 && method <= 255)
		!result || (seq == expected && auth && live && attached)
{
	return auth && attached && live && granted && expected >= 1 && expected <= 256
		&& seq == expected && method >= 0 && method <= 255
}

pub fn fixture_held_result(dispatched bool, auth bool, live bool, ok bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (dispatched && auth && live && ok)
		(result == 0) == (!auth || !live)
		result == 0 || (auth && live)
{
	if !auth || !live { return 0 }
	if !dispatched || !ok { return 1 }
	return 2
}
