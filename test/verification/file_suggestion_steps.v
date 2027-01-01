module contracts

pub fn file_source_revocation_step(other bool, path bool, held bool, use_machine bool, same bool,
	generation i64, fresh i64, cancelled bool,
	missing bool, folder bool, count int) bool
	ensures
		result
{
	mode := file_source_mode(other, path)
	current := file_source_access(held, use_machine, same, generation, fresh)
	reply := file_source_reply(mode, current, cancelled, missing, folder, count)
	more := file_source_continue(mode, true, false)
	return (!(path && other) || (reply == 0 && !more))
		&& (reply == 0 || (held && use_machine && same && generation > 0 && fresh == generation && !cancelled))
		&& (reply != 1 || (path && !other && missing))
		&& (!other || !more)
}

pub fn file_source_order_step(count int, i int, j int, empty_prefix bool) bool
	ensures
		result
{
	if count < 1 || count > 20 || i < 0 || j <= i || j >= count { return true }
	a := file_source_score(count, i, empty_prefix)
	b := file_source_score(count, j, empty_prefix)
	folder := file_source_score(count, count, empty_prefix)
	return a > b && b > 0 && ((empty_prefix && folder > a) || (!empty_prefix && folder < b))
}
