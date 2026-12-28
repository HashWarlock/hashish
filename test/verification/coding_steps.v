module contracts

fn coding_hidden_step(may_edit bool, models bool) int
	ensures
		result == 0
{
	screen := coding_screen(false, false, false, may_edit, true, true, false, false, false, false, false)
	return coding_start(screen, true, true, models, 0)
}

fn coding_private_step(editor bool, admin bool, work bool) bool
	ensures
		result == (editor && admin && work)
{
	ok := coding_access(true, true, true, editor, admin, true, true, false, false)
	return coding_lease(ok && work, 1, 1, 0, 4, 8, 8)
}

fn coding_stale_place_step(model_ok bool, expected int) int
	ensures
		expected == 6 || result == 0
		(result == 2) == (expected == 6 && model_ok)
{
	same := coding_edit(6, expected, true, true)
	return coding_start(3, same, true, model_ok, 1)
}

fn coding_tighten_step(live bool, may_share bool, user_private bool) bool
	ensures
		!result
{
	shown := coding_share(false, false, user_private, may_share)
	return coding_share(live, false, !shown, may_share)
}

fn coding_hold_step(ok bool, count int) int
	ensures
		result != 2
		(result == 1) == (count >= 0 && count < 8)
{
	file := coding_upload(true, false, false, 5, ok)
	gate := coding_gate(2, if file { 1 } else { 0 }, !file, !file)
	return coding_follow(gate == 3, count)
}

fn coding_retry_upload_step(match_bytes bool, resend bool) int
	ensures
		(result == 3) == (match_bytes && resend)
{
	failed := coding_upload(true, false, true, 0, false)
	retry := coding_upload(true, false, false, 15, match_bytes)
	return coding_gate(1, if retry { 1 } else { 0 }, !retry, failed && !resend)
}

fn coding_no_duplicate_step(valid bool, match_bytes bool, offered bool) int
	ensures
		result != 2
		(result == 1) == (valid && match_bytes && offered)
{
	return coding_retry(true, match_bytes, valid && offered, false)
}

fn coding_revoke_step(now i64, generation i64, valid bool) bool
	ensures
		result == (valid && generation == 3 && now >= 20 && now < 40)
{
	allowed := coding_lease(valid, 3, generation, 20, now, 50, 40)
	return coding_publish(true, allowed, true, 4, 4, 1, 1)
}

fn coding_late_step(current i64, restored bool, grant bool) bool
	ensures
		result == (current == 7 && restored && grant)
{
	ok := coding_replay(4, 5, restored, false, true)
	return coding_publish(true, grant, ok, 7, current, 2, 2)
}
