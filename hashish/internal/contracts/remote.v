module contracts

// One CallWindow belongs to one origin on one link. Zero means still
// greeting. A peer with no advertised limit is bounded locally at 4,096.
pub fn remote_window(advertised bool, limit i64) int
	ensures
		result >= 0 && result <= 4096
		(result == 0) == (advertised && (limit < 1 || limit > 9007199254740991))
		advertised || result == 4096
		result == 0 || !advertised || result <= limit
		!advertised || limit < 1 || limit > 4096 || result == limit
		!advertised || limit <= 4096 || limit > 9007199254740991 || result == 4096
{
	if !advertised { return 4096 }
	if limit < 1 || limit > 9007199254740991 { return 0 }
	if limit > 4096 { return 4096 }
	return int(limit)
}

// 0 refuses, 1 waits, 2 sends immediately. Never jump a waiting call.
pub fn remote_submit(limit int, active int, pending int, known bool, id i64, hold i64) int
	ensures
		result >= 0 && result <= 2
		(result != 0) == (!known && limit >= 0 && limit <= 4096 && active >= 0
			&& active <= limit && pending >= 0 && pending < 4096 - active
			&& id >= 0 && id <= 9007199254740991 && hold >= 0 && hold <= 9007199254740991)
		(result == 2) == (result != 0 && active < limit && pending == 0)
		result != 2 || (active + 1 <= limit && limit > 0)
		result != 1 || active + pending + 1 <= 4096
{
	if known || limit < 0 || limit > 4096 || active < 0 || active > limit
		|| pending < 0 || pending >= 4096 - active || id < 0 || id > 9007199254740991
		|| hold < 0 || hold > 9007199254740991 { return 0 }
	if active < limit && pending == 0 { return 2 }
	return 1
}

// Only the ordered prefix that fits can leave the queue. An unsolicited
// completion is never a credit. The caller must match a live ID first.
pub fn remote_drain(limit int, active int, pending int) int
	ensures
		result >= 0 && result <= 4096
		(result > 0) == (limit > 0 && limit <= 4096 && active >= 0 && active < limit
			&& pending > 0 && pending <= 4096 - active)
		result == 0 || (result <= pending && result <= limit - active)
		result == 0 || (result == pending || active + result == limit)
{
	if limit < 1 || limit > 4096 || active < 0 || active >= limit || pending < 1
		|| pending > 4096 - active { return 0 }
	if pending < limit - active { return pending }
	return limit - active
}

// Admission is repeated after processing, before any private bytes leave.
// Routing uses the local portfolio, never a principal or origin in a hold.
pub fn remote_route(origin bool, principal bool, product bool, permission bool, live bool) bool
	ensures
		result == (origin && principal && product && permission && live)
{
	return origin && principal && product && permission && live
}

// Every response consumes a unique HTTP turn. No replay credits an ack
// against a later page. Zero opens a new link only without a link key.
pub fn remote_turn(expected int, supplied i64, keyed bool, frames int) int
	ensures
		result >= 0 && result <= 2147483647
		(result > 0) == (supplied == expected && expected >= 0 && expected < 2147483647
			&& ((keyed && expected > 0 && frames >= 0 && frames <= 16)
				|| (!keyed && expected == 0 && frames == 2)))
		result == 0 || (result == expected + 1 && result > supplied)
{
	if supplied != expected || expected < 0 || expected >= 2147483647 { return 0 }
	if keyed {
		if expected == 0 || frames < 0 || frames > 16 { return 0 }
	} else if expected != 0 || frames != 2 { return 0 }
	return expected + 1
}

pub fn remote_live(last i64, now i64) bool
	ensures
		result == (last >= 0 && now >= last && now - last < 30000)
{
	if last < 0 || now < last { return false }
	return now - last < 30000
}

// The map grants exactly one method on one bound watch. Retired call
// numbers cannot receive a late result belonging to a previous owner.
pub fn remote_method(bound bool, width int, hold i64, member i64, last i64, id i64, used int) bool
	ensures
		result == (bound && width == 4 && hold == 1 && member == 0 && last >= -1
			&& id > last && id <= 9007199254740991 && used >= 0 && used < 8)
		!result || (id >= 0 && used + 1 <= 8)
{
	return bound && width == 4 && hold == 1 && member == 0 && last >= -1
		&& id > last && id <= 9007199254740991 && used >= 0 && used < 8
}

// A principal may hold the same room ID on two products. Invalidate only
// the affected principal and product when a route loses its grant.
pub fn remote_revokes(principal bool, product bool, valid bool) bool
	ensures
		result == (valid && principal && product)
{
	return valid && principal && product
}

// A synchronous worker can already have written its reply at abort time.
// 0 means protocol error, 1 discards the late reply, 2 frees one live slot.
pub fn remote_reply(started bool, active bool, version i64, minimum int) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (started && active && minimum > 0 && version >= minimum && version <= 2147483647)
		(result == 1) == (started && !active)
		result != 2 || (version > 0 && version <= 2147483647)
{
	if !started { return 0 }
	if !active { return 1 }
	if minimum <= 0 || version < minimum || version > 2147483647 { return 0 }
	return 2
}
