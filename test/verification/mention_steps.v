module contracts

pub fn mention_authority_step(person bool, role bool, send bool, generation i64, current i64,
	expires i64, now i64, cancelled bool, closed bool, duplicate bool) bool
	ensures
		result
{
	fresh := mention_admit(person, role, send, current, expires, now)
	allowed := mention_release(true, fresh, true, generation, current, cancelled, closed)
	publish := mention_commit(allowed, duplicate, cancelled, true)
	return !publish || (person && role && send && generation > 0 && generation == current
		&& expires > now && !duplicate && !cancelled && !closed)
}

pub fn mention_allocation_step(count int, units int, left int, tag int) bool
	ensures
		result
{
	reads := mention_reads(count, units, true)
	share := mention_share(reads)
	room := mention_space(left, tag, share)
	return room == 0 || (count >= 1 && count <= 100 && reads <= 20 && units > 0
		&& units <= 1000000 && tag >= 0 && room <= left - tag && room <= share
		&& share <= 51200)
}

pub fn mention_image_step(used int) bool
	ensures
		result
{
	if !mention_image(used, 0) { return true }
	return !mention_image(used + 1, 1) && (used < 3 || !mention_image(used + 1, 0))
}

pub fn mention_transaction_step(allowed bool, seen bool, cancelled bool, sequence i64,
	observed i64, scoped bool, valid bool, messages int, prompt int, size int) bool
	ensures
		result
{
	start := mention_commit(allowed, seen, cancelled, sequence == observed)
	append_allowed := mention_append(sequence, scoped, valid, messages, prompt, size)
	return !start || !append_allowed || (allowed && !seen && !cancelled && scoped && valid
		&& observed >= 0 && observed < 9007199254740991 && messages == 1 && prompt > 0
		&& prompt <= 16384 && size > 0 && size <= 4194304)
}
