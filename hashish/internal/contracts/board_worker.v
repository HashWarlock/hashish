module contracts

// Pi canvas/worker.ts. Slots 1..6 mean make, view, read, draw, change,
// erase. The controller resolves the caller, bound workspace and live grant.
pub fn board_worker_gate(slot int, agent bool, bound bool, read bool, draw bool, make bool, before i64, now i64, stopped bool) bool
	ensures
		!result || (slot >= 1 && slot <= 6 && agent && bound && read && !stopped)
		!result || (before > 0 && before == now)
		!result || slot != 1 || make
		!result || slot < 4 || draw
		result == (slot >= 1 && slot <= 6 && agent && bound && read && before > 0 && before == now && !stopped && (slot != 1 || make) && (slot < 4 || draw))
{
	if slot < 1 || slot > 6 || !agent || !bound || !read || stopped || before <= 0 || before != now {
		return false
	}
	if slot == 1 { return make }
	return slot <= 3 || draw
}

// Read limits the server page. View fetches the entire region so an
// after cursor never removes items from the image.
pub fn board_worker_fetch(slot int) int
	ensures
		(result == 5000) == (slot == 2)
		(result == 600) == (slot == 3)
		result == 5000 || result == 600 || result == 0
{
	if slot == 2 { return 5000 }
	if slot == 3 { return 600 }
	return 0
}

pub fn board_worker_safe(slot int) bool
	ensures
		result == (slot == 2 || slot == 3)
{
	return slot == 2 || slot == 3
}

// Items cost their UTF-8 length plus one separator. A read page can
// always make progress. A mention must never overrun the item budget.
// Count in i64, guard the sum before adding and use -1 to stop.
pub fn board_worker_charge(used i64, cost i64, limit i64, first bool, mention bool) i64
	ensures
		result == -1 || (result > used && used >= 0 && cost >= 1 && result == used + cost + 1)
		result <= 9007199254740991
		result < 0 || result <= limit || (first && !mention && used == 0)
		!mention || result < 0 || result <= limit
		cost < 1 || cost > 9007199254740990 || used != 0 || !first || mention || limit != 51200 || result == cost + 1
		used < 0 || used > 9007199254740991 || cost < 1 || cost > 9007199254740991 || limit > 9007199254740991 || used + cost + 1 > limit || result == used + cost + 1
{
	if used < 0 || used > 9007199254740991 || limit < 0 || limit > 9007199254740991 || cost < 1 || cost > 9007199254740991 {
		return -1
	}
	next := used + cost + 1
	if next > 9007199254740991 || (next > limit && !(first && !mention && used == 0)) { return -1 }
	return next
}

pub fn board_worker_left(eligible int, accepted int, beyond int) int
	ensures
		result >= -1 && result <= 5000
		(result >= 0) == (eligible >= 0 && eligible <= 5000 && accepted >= 0 && accepted <= eligible && beyond >= 0 && beyond <= 5000 - eligible)
		result < 0 || result + accepted == eligible + beyond
		result != 0 || (accepted == eligible && beyond == 0)
{
	if eligible < 0 || eligible > 5000 || accepted < 0 || accepted > eligible || beyond < 0 || beyond > 5000 - eligible {
		return -1
	}
	return eligible - accepted + beyond
}

// A page with an outstanding continuation must advance its cursor.
// -1 denotes the last page. -2 refuses a malformed or stalled response.
pub fn board_worker_next(more int, count int, after i64, last i64) i64
	ensures
		result >= -2 && result <= 9007199254740991
		result < 0 || (more > 0 && count > 0 && result == last && result > after)
		(result == -1) == (more == 0 && count >= 0 && count <= 5000)
		more <= 0 || count != 0 || result == -2
		more <= 0 || last > after || result == -2
{
	if more < 0 || more > 5000 || count < 0 || count > 5000 - more { return -2 }
	if more == 0 { return -1 }
	if count == 0 || last < 0 || last > 9007199254740991 || last <= after { return -2 }
	return last
}

// Pi canvas/agent-cursor.ts. The host supplies an authenticated presence
// list for the session's workspace. Only people count as observers.
pub fn board_walk_count(items int, session bool, person bool) int
	ensures
		result >= 0 && result <= 20
		(result > 0) == (session && person && items >= 1 && items <= 500)
		result == 0 || result <= items
		result == 0 || result == 20 || result == items
{
	if !session || !person || items <= 0 || items > 500 { return 0 }
	if items > 20 { return 20 }
	return items
}

// Floor each sleep to integer milliseconds like the Node timer.
pub fn board_walk_delay(walked int) int
	ensures
		result >= 0 && result <= 120
		result * walked <= 2000
		(result > 0) == (walked >= 1 && walked <= 20)
		walked < 1 || walked > 16 || result == 120
		walked != 17 || result == 117
		walked != 18 || result == 111
		walked != 19 || result == 105
		walked != 20 || result == 100
{
	if walked <= 0 || walked > 20 { return 0 }
	if walked <= 16 { return 120 }
	return 2000 / walked
}

// A failed animation never authorizes a denied add and never blocks a
// permitted one. 0 stop, 1 continue walking, 2 commit, 3 end, 4 cancel.
pub fn board_walk_action(granted bool, stopped bool, moving bool, remaining int, settled bool, committed bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!settled && (!granted || stopped))
		(result == 1) == (!settled && granted && !stopped && moving && remaining > 0 && remaining <= 20)
		result != 2 || (granted && !stopped && !settled)
		settled || !granted || stopped || moving || result == 2
		(result == 3) == (settled && committed)
		(result == 4) == (settled && !committed)
{
	if settled {
		if committed { return 3 }
		return 4
	}
	if !granted || stopped { return 0 }
	if moving && remaining > 0 && remaining <= 20 { return 1 }
	return 2
}
