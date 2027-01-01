module contracts

// A new range can reuse a path but never the earlier selection. An
// ordinary refresh may keep typing enabled until fresh data arrives.
pub fn git_picker_reset_step(files int, nested bool) bool
	ensures
		result == (files > 100 && files <= 3000)
{
	mode := git_visible_mode(files, true, nested, false)
	return mode == 2 && git_form_mode(false, true, true, true, false) == 0
}

pub fn git_form_refresh_step(same bool, attached bool, complete bool) bool
	ensures
		result == (same && attached && complete)
{
	during := git_form_mode(same, true, true, true, false)
	after := git_form_mode(same, false, attached, complete, false)
	return during == 1 && after == 2
}

pub fn git_reopened_step(first int, second int, request int) bool
	ensures
		result == (first > 0 && first == second && request > 0)
		first == second || !result
{
	sent := git_accept_event(first, first, request, request)
	return sent && git_accept_event(second, first, request, request)
}

// A complete, attached selection can become a person's draft only if
// read and review are both current at commit. Even machine-wide use
// cannot expand the approved repository set.
pub fn git_draft_commit_step(member bool, read bool, review bool, folder bool, now i64, until i64,
	held i64, generation i64, same bool, reading bool, attached bool, complete bool) bool
	ensures
		result == (member && read && review && folder && now >= 0 && now < until && held > 0
			&& held == generation && same && !reading && attached && complete)
		folder || !result
		held == generation || !result
		attached || !result
{
	if git_form_mode(same, reading, attached, complete, false) != 2 { return false }
	workspace := workspace_admit(member, read, true, folder, false, false, false, now, until)
	can_read := git_access(workspace, read, review, folder)
	allowed := git_comment_access(can_read, true, false, false, false, false)
	return workspace_release(true, allowed, true, held, generation)
		&& git_comment_state(true, true, false, false) == 1
}

// Retrying an earlier delivery uses the current grant, including context
// and model permissions. A changed caller or tool set cannot use the
// pending receipt even with the matching request id.
pub fn git_frozen_review_step(active bool, work bool, context bool, model bool, same bool,
	held i64, generation i64, matching bool) bool
	ensures
		result == (active && work && context && model && same && held > 0 && held == generation && matching)
		matching || !result
		model || !result
		context || !result
{
	current := git_comment_access(active, true, false, true, work && context, model)
	released := workspace_release(true, current, same, held, generation)
	return git_comment_send(released, false, true, matching, 0) == 2
}
