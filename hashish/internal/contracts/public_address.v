module contracts

// The server supplies a fresh grant on each read and on both sides of
// a write. Neither a client header nor membership alone confers edit.
pub fn address_access(role int, live bool, granted bool, edit bool) bool
	ensures
		result == (live && granted && role >= 1 && role <= 4 && (!edit || role == 4))
		!result || !edit || role == 4
		live || !result
{
	if !live || !granted || role < 1 || role > 4 { return false }
	return !edit || role == 4
}

// The schema admits a removable name even when it would be normalized
// by an HTTPS browser and therefore cannot be added.
pub fn address_port(port int, digits int, canonical bool, adding bool) bool
	ensures
		result == (digits >= 1 && digits <= 5 && port >= 0 && port <= 99999 &&
			(!adding || (canonical && port != 443 && port <= 65535)))
		!result || !adding || (port != 443 && port <= 65535)
{
	if digits < 1 || digits > 5 || port < 0 || port > 99999 { return false }
	return !adding || (canonical && port <= 65535 && port != 443)
}

// 0 omit, 1 retain position, 2 append after removals.
pub fn address_position(listed bool, remove bool, add bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (listed && !remove)
		(result == 2) == (add && (!listed || remove))
		(result != 0) == (add || (listed && !remove))
{
	if listed && !remove { return 1 }
	if add { return 2 }
	return 0
}

pub fn address_commit(entered bool, current bool, same bool, count int) bool
	ensures
		result == (entered && current && same && count >= 0 && count <= 32)
		!result || (count <= 32 && current && same)
{
	return entered && current && same && count >= 0 && count <= 32
}

// No wildcard host or fallback to an old grant on a failed read.
pub fn address_route(exact_loopback bool, valid bool, loaded bool, listed bool, contributed bool) bool
	ensures
		result == (exact_loopback || (valid && loaded && (listed || contributed)))
		!result || exact_loopback || (valid && loaded)
		exact_loopback || listed || contributed || !result
{
	if exact_loopback { return true }
	if !valid || !loaded { return false }
	return listed || contributed
}
