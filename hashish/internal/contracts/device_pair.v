module contracts

// Pairing is confined to three literal POST endpoints on the bound host.
// A child credential is never a launcher key, even on the same origin.
pub fn pair_route(host bool, method string, path string) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (host && method == 'POST' && path == '/pair/issue')
		(result == 2) == (host && method == 'POST' && path == '/pair/redeem')
		(result == 3) == (host && method == 'POST' && path == '/pair/revoke')
{
	if !host || method != 'POST' { return 0 }
	if path == '/pair/issue' { return 1 }
	if path == '/pair/redeem' { return 2 }
	if path == '/pair/revoke' { return 3 }
	return 0
}

// Only a link goes to the public redemption endpoint. Management requires
// the original launcher and cannot carry a token or a second credential.
pub fn pair_authorized(route int, origin bool, empty_object bool, primary bool,
	keys int, tokens int, links int) bool
	ensures
		result == (origin && empty_object && links == 0
			&& ((route == 2 && keys == 0 && tokens == 1 && !primary)
				|| ((route == 1 || route == 3) && keys == 1 && tokens == 0 && primary)))
		!result || (route == 2) != primary
		!result || (keys <= 1 && tokens <= 1 && links == 0)
{
	if !origin || !empty_object || links != 0 { return false }
	if route == 2 { return keys == 0 && tokens == 1 && !primary }
	return (route == 1 || route == 3) && keys == 1 && tokens == 0 && primary
}

// Ten minutes from issuance on the launcher's monotonic clock.
pub fn pair_deadline(start i64) i64
	ensures
		(result == 0) == (start < 0 || start > 9223372036854175807)
		result == 0 || (result > start && result - start == 600000)
		result >= 0
{
	if start < 0 || start > 9223372036854175807 { return 0 }
	return start + 600000
}

pub fn pair_capacity(count int, current bool) bool
	ensures
		result == (current && count >= 0 && count < 8)
		!result || (count + 1 >= 1 && count + 1 <= 8)
{
	return current && count >= 0 && count < 8
}

// A wrong token cannot spend the pending link. A matching token is spent
// even on expiry, clock rollback or a later failure to refresh identity.
pub fn pair_consume(pending bool, matches bool, start i64, deadline i64, now i64) (consume bool, fresh bool)
	ensures
		consume == (pending && matches)
		fresh == (pending && matches && start >= 0 && start <= now && now < deadline)
		!fresh || consume
		now < deadline || !fresh
{
	spend := pending && matches
	return spend, spend && start >= 0 && start <= now && now < deadline
}

// Recheck after the potentially slow identity lookup, before committing
// a new browser. No second launcher key or credential reuse is allowed.
pub fn pair_install(fresh bool, same bool, capacity bool, distinct bool, now i64, checked i64,
	deadline i64) bool
	ensures
		result == (fresh && same && capacity && distinct && now >= 0
			&& checked >= now && checked < deadline)
		!result || (fresh && same && distinct)
		checked < deadline || !result
{
	return fresh && same && capacity && distinct && now >= 0 && checked >= now && checked < deadline
}

// Paired browsers can use the normal map API only. No relay transport,
// pairing administration or calls after withdrawal under another account.
pub fn pair_access(api bool, recognized bool, active bool, same bool) bool
	ensures
		result == (api && recognized && active && same)
		!result || (same && recognized)
{
	return api && recognized && active && same
}

pub fn pair_payload(launcher bool, link bool, child bool) bool
	ensures
		result == (!launcher && !link && !child)
{
	return !launcher && !link && !child
}
