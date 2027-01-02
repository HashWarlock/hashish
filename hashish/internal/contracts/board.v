module contracts

// Pi canvas contract, store and undo decisions. The host resolves all
// capabilities against the same product, room, board and signed caller.
// 0 read, 1 add, 2 change, 3 erase, 4 restore, 5 clear, 6 create, 7 retire.
pub fn board_access(op int, live bool, person bool, agent bool, server bool, read bool, draw bool, wipe bool, make bool, retire bool) bool
	ensures
		!result || (live && op >= 0 && op <= 7)
		!result || ((person && !agent && !server) || (!person && agent && !server) || (!person && !agent && server))
		op != 0 || !result || (read || draw || (person && wipe))
		op < 1 || op > 4 || !result || draw
		op != 5 || !result || (person && wipe)
		op != 6 || !result || make
		op != 7 || !result || (retire && !agent)
		person || !result || op != 5
{
	if !live || (person && agent) || (server && (person || agent)) || (!person && !agent && !server) {
		return false
	}
	if op == 0 { return read || draw || (person && wipe) }
	if op >= 1 && op <= 4 { return draw }
	if op == 5 { return person && wipe }
	if op == 6 { return make }
	return op == 7 && retire && !agent
}

pub fn board_current(before i64, after i64, granted bool, open bool) bool
	ensures
		result == (granted && open && before > 0 && before == after)
		!result || after > 0
{
	return granted && open && before > 0 && before == after
}

// -1 means the caller accepts rebasing onto the current board.
pub fn board_revision(current i64, expected i64, changed bool) i64
	ensures
		(result >= 0) == (current >= 0 && current <= 9007199254740991 && (expected == -1 || current == expected) && (!changed || current < 9007199254740991))
		result == -1 || (result >= current && result <= 9007199254740991)
		result < 0 || changed || result == current
		result < 0 || !changed || result == current + 1
{
	if current < 0 || current > 9007199254740991 || (expected != -1 && expected != current) {
		return -1
	}
	if !changed { return current }
	if current == 9007199254740991 { return -1 }
	return current + 1
}

pub fn board_next_z(start i64, count int) i64
	ensures
		result == -1 || (result >= start && result <= 9007199254740991 && result == start + count)
		result < 0 || count == 0 || result > start
		(result >= 0) == (start >= 0 && start <= 9007199254740991 && count >= 0 && count <= 500 && start + count <= 9007199254740991)
{
	if start < 0 || start > 9007199254740991 || count < 0 || count > 500 { return -1 }
	if count > 9007199254740991 - start { return -1 }
	return start + count
}

// Zero accepts. One, two and three name the first exhausted resource.
pub fn board_quota(items i64, points i64, chars i64) int
	ensures
		result >= -1 && result <= 3
		(result < 0) == (items < 0 || points < 0 || chars < 0)
		(result == 0) == (items >= 0 && items <= 5000 && points >= 0 && points <= 200000 && chars >= 0 && chars <= 500000)
		result != 1 || items > 5000
		result != 2 || (items <= 5000 && points > 200000)
		result != 3 || (items <= 5000 && points <= 200000 && chars > 500000)
{
	if items < 0 || points < 0 || chars < 0 { return -1 }
	if items > 5000 { return 1 }
	if points > 200000 { return 2 }
	if chars > 500000 { return 3 }
	return 0
}

pub fn board_stroke(coordinates int) int
	ensures
		(result > 0) == (coordinates >= 4 && coordinates <= 4000 && coordinates % 2 == 0)
		result == -1 || (result >= 2 && result <= 2000 && result * 2 == coordinates)
{
	if coordinates < 4 || coordinates > 4000 || coordinates % 2 != 0 { return -1 }
	return coordinates / 2
}

// 0 skip, 1 acknowledge an existing item, 2 apply a write.
// Repeated changes to different fields of one item compose in order.
pub fn board_apply(op int, seen bool, present bool, erased bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (op == 1 && !seen && present)
		(result == 2) == ((op == 1 && !seen && !present) || (op == 2 && present) || (op == 3 && !seen && present) || (op == 4 && !seen && !present && erased))
		op != 4 || result == 0 || (!present && erased && !seen)
		!seen || op == 2 || result == 0
{
	if op == 2 { return if present { 2 } else { 0 } }
	if seen { return 0 }
	if op == 1 { return if present { 1 } else { 2 } }
	if op == 3 && present { return 2 }
	if op == 4 && !present && erased { return 2 }
	return 0
}

pub fn board_discard(erased i64) i64
	ensures
		result >= 0
		(result == 0) == (erased <= 1000)
		erased <= 1000 || erased - result == 1000
{
	if erased <= 1000 { return 0 }
	return erased - 1000
}

// 0 discard the oversized gesture, 1 append, 2 evict oldest first.
pub fn board_history(size int, depth int, combined int) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (size <= 0 || size > 524288 || depth < 0 || combined < size)
		result != 1 || (depth < 100 && combined <= 524288)
		result != 2 || (depth >= 100 || combined > 524288)
{
	if size <= 0 || size > 524288 || depth < 0 || combined < size { return 0 }
	if depth >= 100 || combined > 524288 { return 2 }
	return 1
}

pub fn board_inverse(op int, undo bool) int
	ensures
		(result == 0) == (op < 1 || op > 4)
		result == 0 || result == 2 || result == 3 || result == 4
		(result == 2) == (op == 2)
		op != 3 || (undo && result == 4) || (!undo && result == 3)
		(op != 1 && op != 4) || (undo && result == 3) || (!undo && result == 4)
{
	if op == 2 { return 2 }
	if op == 3 { return if undo { 4 } else { 3 } }
	if op == 1 || op == 4 { return if undo { 3 } else { 4 } }
	return 0
}
