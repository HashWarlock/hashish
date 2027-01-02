module contracts

fn sub_script_replay_step(count int, earlier int, later int) bool
	requires
		count >= 2
		count <= 16
		earlier >= 0
		earlier < later
		later < count
	ensures
		result
{
	first := sub_script_slot(count, earlier)
	second := sub_script_slot(count, later)
	retry := sub_script_slot(count, earlier)
	return first > 0 && second > first && first == retry && second <= count
}

// A waiting one-shot can ask for a missing reply once. A second
// answer always settles, archives and leaves no pending report.
fn sub_reply_retry_step(first bool, second bool, once bool) int
	ensures
		result == 2 || result == 3
		(result == 3) == (first || second)
		(result == 2) == (!first && !second)
{
	initial := sub_reply_outcome(true, true, false, first)
	finish := if initial == 1 { sub_reply_outcome(true, true, true, second) } else { initial }
	archived := sub_archive(false, false, once, finish != 1)
	if archived != once || sub_report(true, true, false, false, false) { return 0 }
	return finish
}

fn sub_reply_round_step(valid bool, other_reply bool, other_valid bool) int
	ensures
		(result == 1) == valid
		(result == 2) == (!valid && other_reply && other_valid)
		(result == 0) == (!valid && (!other_reply || !other_valid))
{
	first := sub_reply_take(true, valid, false)
	next := sub_reply_take(other_reply, other_valid, first)
	if next { return 2 }
	if first { return 1 }
	return 0
}

fn sub_list_commit_step(bound bool, issued i64, before i64, after i64, read bool, archive bool,
	current_read bool, current_archive bool, same bool, failed bool, busy bool, idle bool,
	observed bool, hidden bool) bool
	ensures
		!result || (bound && issued > 0 && before == issued && after == issued)
		!result || (read && archive && current_read && current_archive && same && !hidden)
		!result || (!failed && !busy && (!idle || observed))
{
	may := sub_list_authority(bound, issued, before, read, true, archive)
	group := sub_list_group(failed, busy, idle, observed)
	written := sub_list_write(may, same, hidden, true, true, group)
	return written && sub_list_authority(bound, issued, after, current_read, true, current_archive)
}

fn sub_stop_approval_step(person bool, approved bool, use bool, enabled bool, authorized bool) bool
	ensures
		result == (approved && ((person && authorized) || (!person && use && enabled)))
{
	held := sub_access(true, true, true, approved, false, use, enabled, 1, 10, 100)
	return sub_stop_allowed(person, held, authorized, use && enabled)
}

fn sub_switch_step(main bool, namespace bool, group int, enabled bool, manage bool, approved bool, held int,
	current int) bool
	ensures
		!result || (approved && held == current && held > 0)
		!result || main || group == 2 || (group == 3 && namespace)
		!result || group != 3 || ((main || namespace) && manage)
		!result || enabled || group == 3
{
	offered := sub_switch_access(approved, main, namespace, group, enabled, manage)
	return sub_switch_origin(true, true, held, current, offered, group != 3 || manage)
}

fn sub_mail_step(declared bool, mail_name bool, mail_namespace bool, inherit bool, nested bool,
	named bool, namespace bool) bool
	ensures
		(!mail_name && !mail_namespace && !declared) || !result
{
	restricted := sub_main_only(declared, mail_name, mail_namespace)
	given := sub_selected(restricted, inherit, false, !nested, named, namespace)
	return sub_call(given, true, nested, !nested, restricted)
}

fn sub_revoked_step(use bool, enabled bool, generation i64, now i64) bool
	ensures
		result == (use && enabled && generation == 3 && now >= 10 && now < 50)
{
	live := sub_access(true, true, true, true, true, use, enabled, generation, now, 100)
	return sub_current(live, 3, generation, 10, now, 50)
}

fn sub_parent_only_step(inherit bool, named bool, namespace bool, nested bool) bool
	ensures
		!result
{
	given := sub_selected(true, inherit, false, !nested, named, namespace)
	return sub_call(given, true, nested, !nested, false)
}

fn sub_member_step(by_name bool, namespace bool, approved bool) bool
	ensures
		result == (namespace && approved)
{
	given := sub_selected(false, false, false, false, by_name, namespace)
	return sub_call(given, approved, true, false, false)
}

fn sub_restore_step(parent bool, approve bool, wait bool) int
	ensures
		(result == 3) == (parent && approve)
		result == 0 || result == 3
{
	archived := sub_archive(false, false, true, true)
	return sub_route(parent, false, false, wait, archived, approve)
}

fn sub_stop_step(current bool, next i64, fresh int) bool
	ensures
		!result
{
	archived := sub_archive(false, true, false, false)
	return sub_publish(current, archived, 21, next, 1, fresh, true)
}

fn sub_retry_step(same bool, approved bool) int
	ensures
		(result == 1) == (same && approved)
		result != 2
{
	first := sub_admit(false, false, true, true)
	return sub_admit(first == 2, same, true, approved)
}

fn sub_once_step(wait bool, quiet bool, delivered bool, approved bool) int
	ensures
		(result == 2) == (!wait && !quiet && !delivered && approved)
		!wait || result == 0
{
	report := sub_report(true, wait, quiet, false, false)
	return sub_ack(report, true, approved, delivered)
}

fn sub_receipt_step(permitted bool, recipient bool) int
	ensures
		(result == 1) == (permitted && recipient)
		result != 2
{
	first := sub_ack(true, true, true, false)
	return sub_ack(true, recipient, permitted, first == 2)
}

fn sub_gap_step(revision int, receipt bool) bool
	requires
		revision >= 0
		revision < 4096
	ensures
		!result
{
	return sub_replay(revision, revision + 2, receipt, false, true)
}
