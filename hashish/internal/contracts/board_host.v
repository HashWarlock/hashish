module contracts

// Pi canvas roles, lightweight viewer holds, row propagation, text and
// selection delivery. Effective role rank comes from the trusted host.
// 1 read, 2 draw, 4 create and 8 wipe. An admin agent still cannot wipe.
pub fn board_role(rank int, person bool, agent bool, visible bool) int
	ensures
		result == 0 || result == 1 || result == 3 || result == 7 || result == 15
		(result > 0) == (visible && person != agent && rank >= 1 && rank <= 4)
		result < 3 || rank >= 2
		result < 7 || rank >= 3
		(result == 15) == (visible && person && !agent && rank == 4)
		!agent || result <= 7
		(result == 7) == (visible && person != agent && (rank == 3 || (agent && rank == 4)))
		(result == 3) == (visible && person != agent && rank == 2)
{
	if !visible || person == agent || rank < 1 || rank > 4 { return 0 }
	if rank == 1 { return 1 }
	if rank == 2 { return 3 }
	if rank == 4 && person { return 15 }
	return 7
}

// A view is addressable only on the live, same binding. A new role
// generation cannot inherit a previously visible cursor or draft.
pub fn board_view_live(held bool, same bool, read bool, before i64, now i64) bool
	ensures
		result == (held && same && read && before > 0 && before == now)
{
	return held && same && read && before > 0 && before == now
}

// 0 publish now, otherwise the existing or newly scheduled deadline.
// A new look must never postpone a batch that was already scheduled.
pub fn board_publish(now i64, due i64, first bool, leaving bool) i64
	ensures
		result >= -1 && result <= 9007199254740991
		(result == -1) == (now < 0 || due < 0 || now > 9007199254740891 || due > 9007199254740991)
		result <= 0 || (!first && !leaving && result > now && result <= now + 100)
		result <= 0 || due == 0 || result <= due
		result < 0 || !(first || leaving) || result == 0
		result < 0 || first || leaving || due != 0 || result == now + 100
{
	if now < 0 || due < 0 || now > 9007199254740891 || due > 9007199254740991 { return -1 }
	if first || leaving || (due > 0 && due <= now) { return 0 }
	if due > now && due <= now + 100 { return due }
	return now + 100
}

// 0 missing, 1 explicit point, 2 same view, 3 same caller's last point.
pub fn board_resume(point bool, current bool, remembered bool, same bool) int
	ensures
		(result == 1) == point
		(result == 2) == (!point && same && current)
		(result == 3) == (!point && same && !current && remembered)
		result >= 0 && result <= 3
{
	if point { return 1 }
	if !same { return 0 }
	if current { return 2 }
	if remembered { return 3 }
	return 0
}

// An incremental update needs a matching base, a full snapshot and one
// contiguous commit. External writers and reloads force a fresh snapshot.
pub fn board_follow(cached i64, base i64, committed i64, loaded bool, retired bool) bool
	ensures
		result == (loaded && !retired && cached == base && base >= 0 && base < 9007199254740991 && committed == base + 1)
		!result || committed > cached
{
	if !loaded || retired || cached != base || base < 0 || base >= 9007199254740991 { return false }
	return committed == base + 1
}

// Map a local half-open splice through one concurrently changed span.
// Reject overlapping replacements. Insertions at a shared insertion point
// follow the already committed insertion. Offsets are Unicode scalars.
pub fn board_splice(size int, start int, remove int, prefix int, dropped int, added int) int
	ensures
		result >= -1 && result <= 2000
		result < 0 || (start >= 0 && remove >= 0 && start <= size && remove <= size - start)
		result < 0 || result + remove <= size - dropped + added
		result < 0 || start >= prefix + dropped || start + remove <= prefix
		size < 1 || size >= 2000 || start != size || remove != 0 || prefix != 0 || dropped != 0 || added != 1 || result == size + 1
{
	if size < 0 || size > 2000 || start < 0 || start > size || remove < 0 || remove > size - start {
		return -1
	}
	if prefix < 0 || prefix > size || dropped < 0 || dropped > size - prefix || added < 0 || added > 2000 - (size - dropped) {
		return -1
	}
	if start >= prefix + dropped {
		pos := start - dropped + added
		if pos + remove > size - dropped + added { return -1 }
		return pos
	}
	if start + remove <= prefix { return start }
	return -1
}

pub fn board_text_current(live bool, same_row bool, same_lineage bool, before i64, now i64, sequence i64, expected i64) bool
	ensures
		result == (live && same_row && same_lineage && before > 0 && before == now && sequence == expected && sequence > 0 && sequence < 9007199254740991)
{
	return live && same_row && same_lineage && before > 0 && before == now && sequence == expected && sequence > 0 && sequence < 9007199254740991
}

// 1 only a person, 2 board must live in this session, 3 no Send,
// 4 stale or withdrawn access, 0 ready for the host's guarded handoff.
pub fn board_send_gate(person bool, local bool, session bool, send bool, read bool, before i64, now i64) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (person && local && session && send && read && before > 0 && before == now)
		(result == 1) == !person
		(result == 2) == (person && (!local || !session))
		result != 3 || (person && !send)
{
	if !person { return 1 }
	if !local || !session { return 2 }
	if !send { return 3 }
	if !read || before <= 0 || before != now { return 4 }
	return 0
}
