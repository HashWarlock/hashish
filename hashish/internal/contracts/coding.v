module contracts

// The host resolves these effective ticks against the parent, the
// project or the session, never against a role supplied in a prompt.
pub fn coding_access(member bool, live bool, approved bool, edit bool, admin bool,
	manage bool, confidential bool, make bool, start bool) bool
	ensures
		result == (member && live && approved && (!manage || edit)
			&& (!confidential || admin) && (!start || make))
		!result || (member && live && approved)
		!result || !confidential || admin
{
	if !member || !live || !approved { return false }
	if manage && !edit { return false }
	if confidential && !admin { return false }
	return !start || make
}

pub fn coding_lease(active bool, held i64, fresh i64, issued i64, now i64, first i64, last i64) bool
	ensures
		result == (active && held > 0 && fresh == held && issued >= 0
			&& now >= issued && now < first && now < last)
		!result || (fresh == held && now < first && now < last)
{
	if !active || held <= 0 || fresh != held { return false }
	return issued >= 0 && now >= issued && now < first && now < last
}

// Screen states: 0 role refused, 1 error, 2 waiting, 3 ready. While
// loading the workspace only a failed defaults lookup takes precedence.
pub fn coding_screen(unavailable bool, failed bool, loading bool, can_make bool,
	present bool, known bool, offered bool, defaults_failed bool, models_failed bool,
	defaults_loading bool, models_loading bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (unavailable || (!failed && !loading && (!can_make || !present || (known && !offered))))
		(result == 3) == (!unavailable && !failed && !loading && can_make && present && known
			&& offered && !defaults_failed && !models_failed && !defaults_loading && !models_loading)
		result != 2 || (!defaults_failed && !unavailable && !failed)
{
	if unavailable { return 0 }
	if failed { return 1 }
	if loading { return if defaults_failed { 1 } else { 2 } }
	if !can_make || !present || (known && !offered) { return 0 }
	if defaults_failed || models_failed { return 1 }
	if !known || defaults_loading || models_loading { return 2 }
	return 3
}

// No model means keep the draft. A stale location or changed permissions
// must never redirect a first message to another workspace.
pub fn coding_start(screen int, same bool, picked bool, offered bool, count int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (screen == 3 && same && !picked && count >= 0 && count < 64)
		(result == 2) == (screen == 3 && same && picked && offered && count >= 0 && count < 64)
		result != 2 || (same && picked && offered)
{
	if screen != 3 || !same || count < 0 || count >= 64 { return 0 }
	if !picked { return 1 }
	if !offered { return 0 }
	return 2
}

pub fn coding_share(defaults bool, private_place bool, restricted bool, grant bool) bool
	ensures
		result == (defaults && !private_place && !restricted && grant)
		!defaults || !restricted || !result
{
	if private_place || restricted { return false }
	return defaults && grant
}

// A conditional edit changes only the next session's defaults.
pub fn coding_edit(actual int, expected int, machine bool, model_ok bool) bool
	ensures
		result == (actual >= 1 && actual < 4096 && actual == expected && machine && model_ok)
{
	if !machine || !model_ok || actual != expected { return false }
	return actual >= 1 && actual < 4096
}

pub fn coding_retry(found bool, same bool, permitted bool, space bool) int
	ensures
		(result == 1) == (permitted && found && same)
		(result == 2) == (permitted && !found && space)
		result >= 0 && result <= 2
{
	if !permitted { return 0 }
	if found { return if same { 1 } else { 0 } }
	return if space { 2 } else { 0 }
}

// Failed uploads return the draft to the session. Even after successful
// replacement the composer must explicitly resubmit that draft.
pub fn coding_gate(total int, landed int, failed bool, resubmit bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == (total < 0 || total > 8 || landed < 0 || landed > total)
		(result == 1) == (total >= 0 && total <= 8 && landed >= 0 && landed < total && !failed)
		(result == 2) == (total >= 0 && total <= 8 && landed >= 0 && landed <= total
			&& (failed || (landed == total && resubmit)))
		(result == 3) == (total >= 0 && total <= 8 && landed == total && !failed && !resubmit)
{
	if total < 0 || total > 8 || landed < 0 || landed > total { return 0 }
	if failed { return 2 }
	if landed < total { return 1 }
	if resubmit { return 2 }
	return 3
}

pub fn coding_upload(known bool, landed bool, failure bool, size int, same bool) bool
	ensures
		result == (known && !landed && ((failure && size == 0)
			|| (!failure && size >= 0 && size <= 65536 && same)))
		!result || !landed
{
	if !known || landed { return false }
	if failure { return size == 0 }
	return size >= 0 && size <= 65536 && same
}

// Until a first input is admitted, additional messages wait outside the
// turn inbox. The first input plus at most eight followers fit together.
pub fn coding_follow(placed bool, waiting int) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!placed && waiting >= 0 && waiting < 8)
		(result == 2) == (placed && waiting == 0)
{
	if placed { return if waiting == 0 { 2 } else { 0 } }
	if waiting < 0 || waiting >= 8 { return 0 }
	return 1
}

// Publication fences the specific run. Follow-ups can change the queue
// without changing this run or its phase while generation is in flight.
pub fn coding_publish(open bool, allowed bool, bound bool, run i64, current i64,
	phase int, fresh int) bool
	ensures
		result == (open && allowed && bound && run > 0 && run == current
			&& (phase == 1 || phase == 2) && phase == fresh)
		!result || (bound && run == current && phase == fresh)
{
	if !open || !allowed || !bound || run <= 0 || run != current { return false }
	return (phase == 1 || phase == 2) && phase == fresh
}

pub fn coding_replay(before int, revision int, receipt bool, creation bool, identical bool) bool
	ensures
		result == (before >= 0 && before < 4096 && revision == before + 1
			&& receipt && creation == (before == 0) && identical)
		!result || (receipt && identical)
{
	if before < 0 || before >= 4096 || !receipt || !identical { return false }
	return revision == before + 1 && creation == (before == 0)
}
