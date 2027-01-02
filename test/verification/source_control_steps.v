module contracts

fn source_flow_reissued(first i64, grant i64) bool
	ensures
		!result || (first == grant && grant > 0)
{
	return control_authority(true, first, grant)
}

fn source_flow_closed(grant i64) bool
	ensures
		!result
{
	return control_authority(false, grant, grant)
}

fn source_flow_expired(issued i64) bool
	requires
		issued >= 0 && issued <= 9007199254740991
	ensures
		!result
{
	return control_ticket(issued, issued + 3600000)
}

fn source_flow_last_millisecond(issued i64) bool
	requires
		issued >= 0 && issued <= 9007199254740991
	ensures
		result
{
	return control_ticket(issued, issued + 3599999)
}

fn source_flow_clock_rewind(issued i64, now i64) bool
	requires
		now < issued
	ensures
		!result
{
	return control_ticket(issued, now)
}

fn source_flow_disabled(start i64, last i64, now i64) bool
	ensures
		!result
{
	return control_due(true, false, start, last, now)
}

fn source_flow_startup(start i64, old i64) bool
	requires
		old >= 0 && old < start
	ensures
		result
{
	return control_due(true, true, start, old, start)
}

fn source_flow_reload(start i64) bool
	ensures
		!result
{
	return control_due(true, true, start, start, start)
}

fn source_flow_daily(start i64, last i64) bool
	requires
		start > 0 && last >= start && last <= 9007199254740991
	ensures
		result
{
	return control_due(true, true, start, last, last + 86400000)
}

fn source_flow_check_old_fallback(pinned bool, remote bool) bool
	ensures
		!result
{
	return control_check(true, false, pinned, remote)
}

fn source_flow_check_refused(current bool, remote bool) bool
	ensures
		!result
{
	return control_check(false, current, false, remote)
}

fn source_flow_check_full(waiting int) bool
	ensures
		!result
{
	return control_slot(4, waiting)
}

fn source_flow_check_last(n int) bool
	requires
		n >= 0 && n < 4
	ensures
		result
{
	return control_slot(n, 1)
}

fn source_flow_old_record(same bool, running bool) int
	ensures
		result == 0
{
	return control_target(true, false, false, control_observed(same, false, running))
}

fn source_flow_missing_copy(same bool) int
	ensures
		result == 1
{
	return control_target(true, false, true, control_observed(same, true, false))
}

fn source_flow_exact_update(named bool) int
	ensures
		result == 2
{
	return control_target(true, false, named, control_observed(true, true, true))
}

fn source_flow_pinned(named bool, known bool) int
	ensures
		result == 0
{
	return control_target(true, true, named, known)
}

fn source_flow_raced(same bool, revision bool, generation bool) int
	requires
		!revision || !generation
	ensures
		result == 2
{
	return control_update(true, revision, generation, true, same)
}

fn source_flow_wrong_artifact(same bool) int
	ensures
		result == 2
{
	return control_update(true, true, true, false, same)
}

fn source_flow_different_source(target bool) int
	ensures
		result == 2
{
	return control_update(false, true, true, target, false)
}

fn source_flow_no_change(identity bool) int
	ensures
		result != 1
{
	return control_update(identity, true, true, true, true)
}

fn source_flow_policy_owned(admitted bool, failed bool) bool
	ensures
		!result
{
	return control_reconcile(admitted, true, false, false, failed)
}

fn source_flow_wait_for_restart(failed bool) bool
	ensures
		!result
{
	return control_reconcile(true, false, false, true, failed)
}

fn source_flow_offline(pending bool) bool
	ensures
		!result
{
	return control_reconcile(true, false, false, pending, true)
}

fn source_flow_drop(pending bool, present bool) bool
	ensures
		!result
{
	return control_fetch(true, pending, present)
}

fn source_flow_reuse(dropped bool) bool
	ensures
		!result
{
	return control_fetch(dropped, false, true)
}

fn source_flow_unnecessary_retry(admitted bool) bool
	ensures
		!result
{
	return control_source_retry(admitted, true, false, true)
}

fn source_flow_repair(ready bool) bool
	ensures
		result
{
	return control_source_retry(true, false, false, ready)
}

fn source_flow_lost_override(staged bool) bool
	ensures
		result
{
	return control_follow(staged, true, false)
}

fn source_flow_failed_transfer(left bool) bool
	ensures
		!result
{
	return control_follow(false, false, left)
}

fn source_flow_cancel_stage(shadow bool) bool
	ensures
		result
{
	return control_discard(true, false, !control_follow(true, shadow, true))
}

fn source_flow_transfer_complete(abandoned bool) bool
	ensures
		!result
{
	return control_discard(true, true, abandoned)
}

fn source_flow_no_switch(offered bool, granted bool) bool
	ensures
		!result
{
	return control_switch(false, true, offered, granted)
}

fn source_flow_unoffered(granted bool) bool
	ensures
		!result
{
	return control_switch(true, true, false, granted)
}

fn source_flow_lost_role(first i64, last i64) bool
	requires
		first != last
	ensures
		!result
{
	return control_switch(true, true, true, control_authority(true, first, last))
}
