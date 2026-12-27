module contracts

// Pi inbox.ts. A reset promotes the boundary to final before selection.
// Steers and follow-ups have separate quotas.
pub fn turn_select(steer bool, final bool, selected bool, all bool) bool
	ensures
		result == ((steer || final) && (!selected || all))
		steer || final || !result
{
	if !steer && !final { return false }
	return !selected || all
}

// A recorded submission is idempotent even if the queue is now full.
// Changed requests and unavailable sessions cannot use this path.
pub fn turn_submit(open bool, prior bool, same bool, total int, queued int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (open && prior && same)
		(result == 2) == (open && !prior && total >= 0 && total < 64
			&& queued >= 0 && queued <= total && queued < 8)
{
	if !open { return 0 }
	if prior { return if same { 1 } else { 0 } }
	if total < 0 || total >= 64 || queued < 0 || queued > total || queued >= 8 { return 0 }
	return 2
}

// A serial tool forces its entire round to run serially. Zero refuses
// dispatch, one runs the round in order, two permits concurrent calls.
pub fn turn_parallel(count int, offered bool, sequential bool, serial_tool bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (count < 1 || count > 8 || !offered)
		(result == 2) == (count >= 2 && count <= 8 && offered && !sequential && !serial_tool)
{
	if count < 1 || count > 8 || !offered { return 0 }
	if count == 1 || sequential || serial_tool { return 1 }
	return 2
}

// Slot positions, not completion times, order the controls. -1 means
// no handoff. The selected index never moves backwards.
pub fn turn_handoff(prior int, index int, supplied bool) int
	requires
		prior >= -1
		prior < 8
		index >= 0
		index < 8
	ensures
		result >= prior && result < 8
		(result == index && supplied && index > prior) || (result == prior && (!supplied || index <= prior))
{
	if supplied && index > prior { return index }
	return prior
}

// Durable phases derived from saved work. 0 idle, 1 model, 2 tools,
// 3 ask afterTools, 4 resume a committed hook task. -1 is unreachable.
pub fn turn_phase(active bool, calls bool, results bool, task bool) int
	ensures
		result >= -1 && result <= 4
		(result == -1) == ((!active && calls) || (!calls && results) || (!results && task))
		(result == 0) == (!active && !calls && !results && !task)
		(result == 1) == (active && !calls && !results && !task)
		(result == 2) == (active && calls && !results && !task)
		(result == 3) == (active && calls && results && !task)
		(result == 4) == (active && calls && results && task)
{
	if (!active && calls) || (!calls && results) || (!results && task) { return -1 }
	if task { return 4 }
	if results { return 3 }
	if calls { return 2 }
	if active { return 1 }
	return 0
}

// A terminating hook overrides individual controls. Otherwise all
// model-issued calls must ask to terminate, including the first.
pub fn turn_final(count int, stops int, hook bool) bool
	ensures
		result == (count > 0 && count <= 8 && stops >= 0 && stops <= count && (hook || stops == count))
{
	if count < 1 || count > 8 || stops < 0 || stops > count { return false }
	return hook || stops == count
}

// Verify both the lease and the dispatch snapshot at publication.
// New submissions may advance the store while leaving this run intact.
pub fn turn_publish(closing bool, allowed bool, same_run bool, phase int, expected int, started i64, head i64) bool
	ensures
		result == (!closing && allowed && same_run && phase >= 1 && phase <= 4
			&& phase == expected && started >= 2 && started <= head && head < 65536)
		!result || (head + 1 > started && head + 1 <= 65536)
{
	if closing || !allowed || !same_run || phase != expected { return false }
	return phase >= 1 && phase <= 4 && started >= 2 && started <= head && head < 65536
}

pub fn turn_release(closing bool, active bool, released bool) bool
	ensures
		result == (closing && !active && !released)
{
	if !closing || active { return false }
	return !released
}
