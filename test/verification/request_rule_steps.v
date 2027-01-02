module contracts

fn request_after_demotion(raised int, latest int, addressed bool, opened i64, now i64, expires i64) bool
	ensures
		!result || (raised >= 2 && latest >= 2 && addressed && opened <= now && now < expires)
{
	first := request_authority(3, true, false, raised, addressed, false)
	next := request_authority(3, true, false, latest, addressed, false)
	return first && request_commit(opened, now, expires, true, next, true)
}

fn request_late_answer(rank int, addressed bool, opened i64, now i64, expires i64) bool
	ensures
		!result
{
	allowed := request_authority(3, true, false, rank, addressed, false)
	return request_commit(opened, now, expires, false, allowed, true)
}

fn request_retry_after_grant_expiry(rank int, owner bool, has_row bool, ordinary int, now i64, expires i64) bool
	ensures
		!result || (rank >= 2 && ordinary >= 2)
{
	before := request_recipient(rank, true, false, has_row, 2)
	after := request_recipient(rank, true, false, has_row, ordinary)
	return before == 1 && request_commit(now, now, expires, true, request_authority(1, owner, false, rank, false, false), before == after)
}

fn request_original_threshold(people int, removed int, replies int, answers int, high int) bool
	ensures
		!result || high * 2 > people + removed
{
	return request_decision(4, people, removed, replies, answers, high, 0) == 3
}
