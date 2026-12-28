module contracts

fn backup_revoked_step(before bool, after bool, identity bool, same_key bool, empty bool) bool
	ensures
		!result || (before && after && identity && same_key && empty)
{
	read := backup_access('vroom.backup', before, true, true, true, false)
	write := backup_access('vroom.restore', after, true, true, true, true)
	return backup_publish(read, empty, write, identity, same_key)
}

fn backup_no_chain_step(first bool, second bool, authorized bool) bool
	ensures
		!result
{
	won := backup_publish(first, true, authorized, true, true)
	return won && backup_publish(second, !won, authorized, true, true)
}

fn backup_partial_step(a int, b int, c int, seen bool, matches bool) bool
	ensures
		!result || (seen && matches && a == 1 && b == 2 && c == 3)
{
	start := backup_revision(0, a, a, a, true)
	middle := backup_revision(a, b, b, b, true) && seen
	end := backup_revision(b, c, c, c, matches)
	return backup_publish(start && middle && end, true, true, true, true)
}

fn backup_capacity_step(first int, second int) bool
	ensures
		!result || (first > 0 && second > 0 && first + second <= 16777216)
{
	return backup_budget(0, first) && backup_budget(first, second)
}

fn backup_busy_step(active int, pending bool, parent int, head int) bool
	ensures
		!result || (active == 0 && !pending && parent > 0 && head >= parent)
{
	ok := backup_ready(active, pending, true, parent, head)
	return backup_publish(ok, true, true, true, true)
}

fn backup_read_only_step(owner bool, view bool, read bool) bool
	ensures
		!result
{
	copy := backup_access('vroom.backup', owner, true, view, read, false)
	restore := backup_access('vroom.restore', owner, true, view, read, false)
	return copy && restore
}

fn backup_unavailable_step(full bool, found bool, outside bool, safe bool) bool
	ensures
		!result || (full && found && outside && safe)
{
	open := backup_folder(full, true, found, true, outside, safe)
	return backup_publish(open == 1, true, true, true, true)
}

fn backup_remote_step(code int, count int, trusted bool, same bool, empty bool) bool
	ensures
		!result || (code == 200 && count > 0 && count <= 25165824 && trusted && same && empty)
{
	ok := backup_status(false, code, trusted, count)
	return backup_publish(ok == 1, empty, true, true, same)
}

fn backup_conflict_step(count int, trusted bool) bool
	ensures
		!result
{
	return backup_status(true, 409, trusted, count) == 1
}

fn backup_stream_step(first int, second int, secure bool, host bool) bool
	ensures
		!result || (first > 0 && second > 0 && first + second <= 25165824 && secure && host)
{
	origin := backup_gateway(secure, true, host, true, true)
	return origin && backup_chunk(0, first) && backup_chunk(first, second)
}
