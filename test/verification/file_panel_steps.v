module contracts

pub fn panel_save_step(shown int, writer bool, path bool, size int, count int,
	exists bool, ahead bool, draft bool, same bool, active bool, idle bool, read int,
	decoded bool, text bool, secret bool, json_ok bool) bool
	ensures
		result
{
	now := panel_choice(writer, path, size, count, exists, ahead, draft)
	content := panel_content(size, read, decoded, text, secret, json_ok)
	save := panel_commit(shown, now, same, active, idle, content)
	return !save || (writer && path && size == read && size > 0 && size <= 4096
		&& count >= 0 && count <= 64 && !ahead && !draft && same && active && idle
		&& decoded && text && !secret && json_ok && ((shown == 2 && exists && count > 0)
		|| (shown == 1 && !exists && count < 64)))
}

pub fn panel_race_step(before bool, after bool, live bool, same bool, draft bool) bool
	ensures
		result
{
	shown := panel_choice(true, true, 4096, 12, before, false, false)
	now := panel_choice(true, true, 4096, 12, after, false, draft)
	return panel_commit(shown, now, same, live, true, 0) == (live && same && before == after && !draft)
}

pub fn panel_retry_step(same bool, advanced bool, local bool, actor bool, request bool,
	path bool, version bool, digest bool, size bool) bool
	ensures
		result
{
	outcome := panel_receipt(same, advanced, local && actor && request && path, version, digest && size)
	return (outcome != 1 || (local && actor && request && path && version && digest && size && advanced))
		&& (outcome != 2 || (same && !advanced && !version))
		&& (!advanced || outcome != 2)
}
