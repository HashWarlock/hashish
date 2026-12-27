module contracts

// Reserve the admission, the settling event and its reset. Only the owner
// of the single running chain can change its future conversation range.
pub fn reset_admission(revision int, active int, descendants int, open bool, vacant bool,
	owner bool, running bool, generation bool) bool
	ensures
		result == (revision > 0 && revision <= 2147483644 && active >= 1 && active <= 32
			&& descendants == active - 1 && open && vacant && owner && running && generation)
		!result || (revision + 3 > revision && descendants >= 0)
{
	if !open || !vacant || !owner || !running || !generation { return false }
	return revision >= 1 && revision <= 2147483644 && active > 0 && active <= 32
		&& active - 1 == descendants
}

// 0 waits, 1 places after an answer, 2 ends a tool round, 3 withdraws
// on terminal loss. Contradictory boundary facts fail closed.
pub fn reset_boundary(pending bool, answer bool, tools bool, lost bool) int
	ensures
		result >= -1 && result <= 3
		(result == -1) == (pending && ((answer && tools) || (lost && (answer || tools))))
		(result == 0) == (!pending || (!answer && !tools && !lost))
		(result == 1) == (pending && answer && !tools && !lost)
		(result == 2) == (pending && tools && !answer && !lost)
		(result == 3) == (pending && lost && !answer && !tools)
{
	if !pending { return 0 }
	if (answer && tools) || (lost && (answer || tools)) { return -1 }
	if answer { return 1 }
	if tools { return 2 }
	if lost { return 3 }
	return 0
}

// The first revision is the answer or tool result. The second is the
// only valid start of the next conversation. Zero means no publication.
pub fn reset_revision(before int, queued int, boundary int, bound bool) int
	ensures
		result >= 0 && result <= 2147483647
		(result > 0) == (bound && queued > 1 && queued <= before && before <= 2147483645
			&& (boundary == 1 || boundary == 2))
		result == 0 || (result == before + 2 && result > queued)
{
	if !bound || queued < 2 || queued > before || before > 2147483645
		|| (boundary != 1 && boundary != 2) { return 0 }
	return before + 2
}

// A reset may carry one new user message. Missing, truncated or inherited
// context cannot be substituted for the approved handoff.
pub fn reset_input(handoff bool, revision_matches bool, count int, local_user bool,
	at_boundary bool) bool
	ensures
		result == (revision_matches && ((!handoff && count == 0)
			|| (handoff && count == 1 && local_user && at_boundary)))
{
	if !revision_matches { return false }
	if handoff { return count == 1 && local_user && at_boundary }
	return count == 0
}

pub fn reset_predecessor(bound bool, answer bool, completed bool, tools bool, reset_abort bool) bool
	ensures
		result == (bound && ((answer && completed && !tools && !reset_abort)
			|| (tools && reset_abort && !answer && !completed)))
{
	if !bound || answer == tools || completed == reset_abort { return false }
	return answer == completed
}
