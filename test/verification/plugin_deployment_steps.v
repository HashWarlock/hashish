module contracts

fn deployment_case_old_grant() bool
	ensures
		result
{
	return !deployment_live(true, 5, 6, 1, 1)
}

fn deployment_case_older_base() bool
	ensures
		result
{
	return !deployment_live(true, 5, 5, 1, 2)
}

fn deployment_case_closed() bool
	ensures
		result
{
	return !deployment_live(false, 2, 2, 1, 1)
}

fn deployment_case_live() bool
	ensures
		result
{
	return deployment_live(true, 2, 2, 3, 3)
}

fn deployment_case_first() bool
	ensures
		result
{
	return deployment_boot(true, true, 0) == 1
}

fn deployment_case_wrong_root() bool
	ensures
		result
{
	return deployment_boot(true, false, 12) == -1
}

fn deployment_case_no_boot_grant() bool
	ensures
		result
{
	return deployment_boot(false, true, 1) == -1
}

fn deployment_case_no_boot_wrap() bool
	ensures
		result
{
	return deployment_boot(true, true, 2147483647) == -1
}

fn deployment_case_early_revoke() bool
	ensures
		result
{
	return deployment_claim(false, false, 1, 1, 4) == -1
}

fn deployment_case_parallel() bool
	ensures
		result
{
	return deployment_claim(true, true, 1, 1, 4) == -1
}

fn deployment_case_old_preview() bool
	ensures
		result
{
	return deployment_claim(true, false, 3, 2, 4) == -1
}

fn deployment_case_no_wrap() bool
	ensures
		result
{
	return deployment_claim(true, false, 3, 3, 2147483647) == -1
}

fn deployment_case_complete() bool
	ensures
		result
{
	return deployment_step(true, 2, 2, deployment_step(true, 2, 2, deployment_step(true, 2, 2, 1, 1), 2), 3) == 4
}

fn deployment_case_double_workers() bool
	ensures
		result
{
	return deployment_step(true, 2, 2, 3, 2) == -1
}

fn deployment_case_skip_workers() bool
	ensures
		result
{
	return deployment_step(true, 2, 2, 2, 3) == -1
}

fn deployment_case_retired_ticket() bool
	ensures
		result
{
	return deployment_step(true, 1, 2, 3, 3) == -1
}

fn deployment_case_no_repeat() bool
	ensures
		result
{
	return deployment_step(true, 2, 2, 4, 4) == -1
}

fn deployment_case_repaired() bool
	ensures
		result
{
	return deployment_recheck(true, true, true, true, false)
}

fn deployment_case_moved() bool
	ensures
		result
{
	return !deployment_recheck(true, true, true, false, false)
}

fn deployment_case_still_invalid() bool
	ensures
		result
{
	return !deployment_recheck(true, true, false, true, false)
}

fn deployment_case_base() bool
	ensures
		result
{
	return !deployment_recheck(true, true, true, true, true)
}

fn deployment_case_outside_scope() bool
	ensures
		result
{
	return deployment_change(false, true, false, false) == 0
}

fn deployment_case_same() bool
	ensures
		result
{
	return deployment_change(true, true, true, true) == 0
}

fn deployment_case_new() bool
	ensures
		result
{
	return deployment_change(true, false, true, false) == 1
}

fn deployment_case_remove() bool
	ensures
		result
{
	return deployment_change(true, true, false, false) == 2
}

fn deployment_case_failed_first() bool
	ensures
		result
{
	return deployment_result(false, true, true, true) == 0
}

fn deployment_case_failed_edit() bool
	ensures
		result
{
	return deployment_result(true, true, true, true) == 1
}

fn deployment_case_retire() bool
	ensures
		result
{
	return deployment_result(true, false, false, true) == 0
}

fn deployment_case_repair() bool
	ensures
		result
{
	return deployment_result(true, true, true, false) == 2
}

fn deployment_case_late_exit() bool
	ensures
		result
{
	return !deployment_notice(true, 4, 3, true, true, false)
}

fn deployment_case_late_ready() bool
	ensures
		result
{
	return !deployment_notice(true, 4, 3, false, false, false)
}

fn deployment_case_closed_ready() bool
	ensures
		result
{
	return !deployment_notice(true, 3, 3, false, false, false)
}

fn deployment_case_healthy() bool
	ensures
		result
{
	return deployment_notice(true, 3, 3, true, false, false)
}

fn deployment_case_gone() bool
	ensures
		result
{
	return deployment_notice(true, 3, 3, false, true, false)
}

fn deployment_case_duplicate() bool
	ensures
		result
{
	return !deployment_notice(true, 3, 3, true, false, true)
}

fn deployment_case_retry() bool
	ensures
		result
{
	return deployment_dirty(true, true, true, true)
}

fn deployment_case_clear() bool
	ensures
		result
{
	return !deployment_dirty(true, true, true, false)
}

fn deployment_case_deleted() bool
	ensures
		result
{
	return deployment_dirty(false, true, false, false)
}

fn deployment_case_save() bool
	ensures
		result
{
	return deployment_store(true, false, 3, deployment_claim(true, false, 7, 7, 3), false)
}

fn deployment_case_recover() bool
	ensures
		result
{
	return !deployment_store(true, false, 4, 4, true)
}

fn deployment_case_finish() bool
	ensures
		result
{
	return deployment_store(true, true, 4, 4, true)
}

fn deployment_case_loss() bool
	ensures
		result
{
	return !deployment_store(false, true, 4, 4, true)
}

fn deployment_case_replace() bool
	ensures
		result
{
	return !deployment_store(true, true, 4, 5, false)
}

fn deployment_case_next() bool
	ensures
		result
{
	return deployment_store(true, false, 4, 5, false)
}
