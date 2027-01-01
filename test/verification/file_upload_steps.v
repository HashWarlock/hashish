module contracts

pub fn upload_stream_step(declared i64, offset i64, count int, synced bool, active bool, cancelled bool) bool
	ensures
		result
{
	status := upload_part(declared, offset, count)
	ready := upload_ready(status, synced, active, cancelled)
	return ready != 200 || (synced && active && !cancelled && offset >= 0 && count >= 0
		&& offset <= (i64(2147483647) + 1) - count
		&& (declared == -1 || (offset <= declared - count && (count > 0 || offset == declared))))
}

pub fn upload_access_step(before bool, now bool, folders bool, attachment bool, signed bool,
	enabled bool, replacing bool) bool
	ensures
		result
{
	same := transfer_reach(before, now, folders)
	ok := upload_replace(replacing, attachment, signed, now, enabled)
	return !same || !ok || (before == now && (now || folders)
		&& (!replacing || (!attachment && signed && before && now && enabled)))
}

pub fn upload_notify_step(status int, synced bool, allowed bool, cancelled bool,
	moved bool, finished bool, machine bool, file bool, folder bool) bool
	ensures
		result
{
	ready := upload_ready(status, synced, allowed, cancelled)
	published := ready == 200 && moved
	final := upload_outcome(ready, published)
	warning := upload_warning(published, finished)
	changed := upload_changed(final == 200, machine, file, folder)
	return (finished || (final == 200 && warning == 1) || (final != 200 && warning == 2))
		&& (!changed || (moved && synced && allowed && !cancelled && status == 200
			&& machine && (file || folder)))
}

pub fn upload_target_step(bound bool, missing bool, file bool, parent bool, attachment bool,
	signed bool, use_machine bool, enabled bool) bool
	ensures
		result
{
	allowed := upload_replace(bound, attachment, signed, use_machine, enabled)
	target := upload_target(bound, missing, file, parent)
	return !allowed || target != 200 || (parent && ((missing && !file && !bound)
		|| (file && !missing && bound && !attachment && signed && use_machine && enabled)))
}

pub fn upload_choice_step(open bool, allowed bool, exists bool, busy bool, confirmed bool,
	enabled bool, ended bool, cancelled bool, offset i64, size i64, sent i64) bool
	ensures
		result
{
	choice := upload_choice(open, allowed, exists, busy, confirmed, enabled)
	running := upload_continue(!ended, allowed, choice == 3, cancelled, offset, size, sent)
	return !running || (open && allowed && !busy && !ended && !cancelled && sent <= size
		&& sent >= offset && (!exists || (confirmed && enabled)))
}
