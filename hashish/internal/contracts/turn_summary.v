module contracts

// One summary per conversation. Explicit requests have no foreground
// owner. Background threshold work can outlive the triggering run.
pub fn turn_summary_start(busy bool, manual bool, active bool, checked bool, pressure int, cut bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (!busy && manual && cut)
		(result == 2) == (!busy && !manual && active && !checked && cut && pressure == 1)
		(result == 3) == (!busy && !manual && active && !checked && cut && pressure == 2)
{
	if busy || !cut { return 0 }
	if manual { return 1 }
	if !active || checked { return 0 }
	if pressure == 1 { return 2 }
	if pressure == 2 { return 3 }
	return 0
}

// Hooks can pass (0), decline (1) or supply text (2). Errors and
// invalid proposals cannot mask later hooks or override a decision.
pub fn turn_summary_choice(prior int, proposed int, failed bool) int
	requires
		prior >= 0
		prior <= 2
	ensures
		result >= 0 && result <= 2
		(prior == 0 && !failed && proposed >= 1 && proposed <= 2) || result == prior
		prior != 0 || failed || proposed < 1 || proposed > 2 || result == proposed
{
	if prior != 0 || failed || proposed < 1 || proposed > 2 { return prior }
	return proposed
}

// A generation-owned marker is direct. A conversation write crosses
// admission and waits for a boundary if busy. A reset fences the old cut.
// 0 invalid, 1 stale, 2 queued, 3 place.
pub fn turn_summary_place(blocking bool, busy bool, boundary bool, head i64, kept i64, tail i64) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (head < 0 || kept < 1 || tail < kept || (blocking && !busy))
		result != 3 || (kept >= head && (blocking || !busy || boundary))
		result != 2 || (!blocking && busy && !boundary)
		result != 1 || (head > kept && (blocking || !busy || boundary))
{
	if head < 0 || kept < 1 || tail < kept || (blocking && !busy) { return 0 }
	if !blocking && busy && !boundary { return 2 }
	if head > kept { return 1 }
	return 3
}

// Foreground abort cancels only the child owned by that run.
pub fn turn_summary_cancel(owner i64, run i64, explicit bool, live bool) bool
	ensures
		result == (live && (explicit || (run > 0 && owner == run)))
		!result || explicit || owner > 0
{
	if !live { return false }
	return explicit || (owner == run && run > 0)
}

// 1 selects hooks, 2 invokes a new model request, 3 polls the same job.
// Returning zero never consumes a poll or reissues the start.
pub fn turn_summary_dispatch(phase int, now i64, due i64, polls int, limit int, allowed bool) int
	ensures
		result >= 0 && result <= 3
		(result == 1) == (allowed && phase == 1 && now > 0)
		(result == 2) == (allowed && phase == 2 && now > 0)
		(result == 3) == (allowed && phase == 3 && now > 0 && due > 0 && due <= now
			&& polls >= 0 && polls < limit && limit <= 256)
{
	if !allowed || now <= 0 { return 0 }
	if phase == 1 || phase == 2 { return phase }
	if phase != 3 || due <= 0 || now < due || polls < 0 || polls >= limit || limit > 256 {
		return 0
	}
	return 3
}

// A reply can race admissions and a foreground boundary. It must still
// belong to the same live phase under a valid grant and owner.
pub fn turn_summary_publish(open bool, allowed bool, same bool, phase int, owner i64, run i64) bool
	ensures
		result == (open && allowed && same && phase >= 1 && phase <= 3
			&& (owner == 0 || (owner > 0 && owner == run)))
{
	if !open || !allowed || !same || phase < 1 || phase > 3 { return false }
	return owner == 0 || (owner > 0 && owner == run)
}

// A provider completion contributes usage even for a later stale write.
// Hook-supplied summaries, declines, waits and rejected replies are free.
pub fn turn_summary_charge(phase int, completed bool, accepted bool) bool
	ensures
		result == ((phase == 2 || phase == 3) && completed && accepted)
{
	if !accepted || !completed { return false }
	return phase == 2 || phase == 3
}

// Publishing a queued write never rewinds the model head.
pub fn turn_summary_head(head i64, kept i64, placed bool) i64
	ensures
		result >= head
		result == head || (placed && result == kept)
		!placed || kept <= head || result == kept
{
	if placed && kept > head { return kept }
	return head
}
