module main

// Vroom's page slot state machine. See the pinned Roam page-slot.ts (MIT,
// docs/vroom/PI-LICENSE). The WebAssembly backend reads the bodies, and
// scripts/verify.sh also enables the marked postconditions for v verify.

// -1 retired, 0 join, 1 join and advance, 2 replace, 3 first declaration.
// The order is assigned at declaration time, never at first render.
pub fn slot_declaration(place int, newest int, floor int, same bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 3
// verify 		(result == -1) == (place < 1 || newest < 0 || floor < 0 || floor > newest
// verify 			|| place < floor || (!same && newest > 0 && place <= newest))
// verify 		result != 0 || (same && place >= floor && place <= newest)
// verify 		result != 1 || (same && newest > 0 && place > newest)
// verify 		result != 2 || (!same && newest > 0 && place > newest)
// verify 		(result == 3) == (place > 0 && newest == 0 && floor == 0)
{
	if place < 1 || newest < 0 || floor < 0 || floor > newest || place < floor { return -1 }
	if newest == 0 { return 3 }
	if !same {
		if place <= newest { return -1 }
		return 2
	}
	if place > newest { return 1 }
	return 0
}

// Identity 0 waiting, 1 absent, 2 known. Record 0 met, 1 unread, 2 waiting.
pub fn slot_record(stored bool, identity int) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 1) == (stored && identity == 2)
// verify 		(result == 2) == (stored && identity == 0)
{
	if !stored { return 0 }
	if identity == 0 { return 2 }
	if identity == 2 { return 1 }
	return 0
}

// A pending remove precedes all writes. All writes precede notifications.
// Actions 1 remove, 2 set, 3 mark unread and notify. Zero ignores the part.
pub fn slot_flush(waiting bool, live bool, touched int, person bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 3
// verify 		(result == 1) == (waiting && live && touched == 1 && person)
// verify 		(result == 2) == (waiting && live && touched == 2 && person)
// verify 		(result == 3) == (waiting && live && touched == 0 && person)
{
	if !waiting || !live || !person { return 0 }
	if touched == 1 { return 1 }
	if touched == 2 { return 2 }
	if touched == 0 { return 3 }
	return 0
}

// Never adopt a record after a parser replaced the declaration or wrote
// another value. An evicted unread record may be read but not rewritten.
pub fn slot_adopt(version bool, parsed bool, current bool, untouched bool, evicted bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 1) == (version && parsed && current && untouched && evicted)
// verify 		(result == 2) == (version && parsed && current && untouched && !evicted)
{
	if !version || !parsed || !current || !untouched { return 0 }
	if evicted { return 1 }
	return 2
}

// -1 stale handle, 0 page only, 1 no write (volatile or queued), 2 write.
pub fn slot_write(current bool, stored bool, storage bool, identity int) int
// verify 	ensures
// verify 		result >= -1 && result <= 2
// verify 		(result == -1) == !current
// verify 		(result == 1) == (current && (!stored || (storage && identity == 0)))
// verify 		(result == 2) == (current && stored && storage && identity == 2)
{
	if !current { return -1 }
	if !stored { return 1 }
	if !storage { return 0 }
	if identity == 0 { return 1 }
	if identity == 2 { return 2 }
	return 0
}

// -1 cannot be a victim. Ordinary records before protected ones. Within a
// class, opening records are newer than any saved timestamp during a flush.
pub fn slot_eviction(own bool, target bool, keep bool, flushing bool, unread bool) int
// verify 	ensures
// verify 		result >= -1 && result <= 3
// verify 		(result == -1) == (!own || target)
// verify 		(result >= 2) == (own && !target && keep)
// verify 		(result == 1 || result == 3) == (own && !target && flushing && unread)
{
	if !own || target { return -1 }
	if keep {
		if flushing && unread { return 3 }
		return 2
	}
	if flushing && unread { return 1 }
	return 0
}

pub fn slot_signal(live bool, pending bool, changed bool) bool
// verify 	ensures
// verify 		result == (live && (pending || changed))
{
	return live && (pending || changed)
}

// A saved value can only hide an authorized action. It never admits one.
pub fn slot_display(allowed bool, attached bool, selected bool) int
// verify 	ensures
// verify 		result >= 0 && result <= 2
// verify 		(result == 0) == (!allowed || !attached)
// verify 		(result == 2) == (allowed && attached && selected)
{
	if !allowed || !attached { return 0 }
	if selected { return 2 }
	return 1
}
