module contracts

// Opening a live generation, replacing it at most once, and closing
// balances the instrument even when no handler ever runs.
pub fn signal_balance_step(first i64, second i64) int
	requires
		first > 0 && second >= 0
	ensures
		result == 0
{
	start := signal_change(0,first)
	transition := signal_change(first,second)
	stop := signal_change(second,0)
	mut balance := if start == 2 { 1 } else { 0 }
	if transition == 1 || transition == 3 { balance-- }
	if transition == 2 || transition == 3 { balance++ }
	if stop == 1 { balance-- }
	return balance
}

pub fn signal_reopen_step(task i64, aborting bool, count int) bool
	requires
		task > 0
	ensures
		result == (!aborting && count >= 1 && count <= 8)
{
	mut marker := task
	resumed := signal_resume(marker,task,true)
	if resumed { marker = 0 }
	repeated := signal_resume(marker,task,true)
	return signal_replay(resumed,aborting,3,count,count) && !repeated
}

// A canceled handler may finish late. Its outcome and the aborting
// invocation are both aborted. Only the latter owns a settlement event.
pub fn signal_cancel_step(written bool) bool
	ensures
		result == written
{
	control := signal_outcome(written,false,true,false,0)
	eligible := turn_publish(false,true,!written,1,1,3,4)
	late := signal_outcome(eligible,written,false,false,0)
	return control == 1 && late == 1 && signal_publication(written,false,false,true) == 2
		&& signal_publication(eligible,false,false,true) == 0
}

// A restored summary receives an early poll followed by a due one.
// If access is lost neither dispatch consumes the marker.
pub fn signal_poll_step(task i64, now i64, due i64, polls int, limit int, allowed bool) bool
	requires
		task > 0 && now > 0 && now < due
		polls >= 0 && polls < limit && limit <= 256
	ensures
		result == allowed
{
	mut marker := task
	early := turn_summary_dispatch(3,now,due,polls,limit,allowed)
	if signal_resume(marker,task,early != 0) { marker = 0 }
	ready := turn_summary_dispatch(3,due,due,polls,limit,allowed)
	return signal_resume(marker,task,ready == 3)
}

// A late reply can race both a new admission and a canceled lease.
// A task match, valid phase, live grant and successful store are all
// necessary to attribute either an entry or a settlement.
pub fn signal_commit_step(closing bool, allowed bool, same bool, phase int, expected int,
	started i64, head i64, stored bool, internal bool, entry bool) int
	ensures
		result >= 0 && result <= 2
		result == 0 || (!closing && allowed && same && phase == expected)
		result == 0 || (phase >= 1 && phase <= 4 && started >= 2 && started <= head && head < 65536)
		result == 0 || (!internal && stored)
		result != 1 || entry
		result != 2 || !entry
{
	accepted := turn_publish(closing,allowed,same,phase,expected,started,head)
	return signal_publication(accepted && stored,internal,entry,!entry)
}
