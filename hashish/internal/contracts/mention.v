module contracts

// The worker's identity comes from the signed-in host. Neither a read
// tick nor the worker principal alone authorizes a composer request.
pub fn mention_admit(person bool, member bool, send bool, generation i64, expires i64, now i64) bool
	ensures
		result == (person && member && send && generation > 0 && now >= 0 && expires > now)
		!result || (person && send && expires > 0)
{
	return person && member && send && generation > 0 && now >= 0 && expires > now
}

pub fn mention_release(initial bool, current bool, same_actor bool, before i64, after i64,
	cancelled bool, closed bool) bool
	ensures
		result == (initial && current && same_actor && before > 0 && before == after && !cancelled && !closed)
		!result || (current && !closed && !cancelled && after > 0)
{
	return initial && current && same_actor && before > 0 && before == after && !cancelled && !closed
}

// -1 refuses the whole send. At most the first 20 mentions can run.
pub fn mention_reads(count int, units int, nonblank bool) int
	ensures
		result >= -1 && result <= 20
		(result == -1) == (count < 0 || count > 100 || !nonblank || units < 1 || units > 1000000)
		result < 0 || result <= count
		result < 0 || count > 20 || result == count
		result < 0 || count <= 20 || result == 20
{
	if count < 0 || count > 100 || !nonblank || units < 1 || units > 1000000 { return -1 }
	return if count < 20 { count } else { 20 }
}

// A read has one share of the input's UTF-8 bytes, capped at 50 KiB.
pub fn mention_share(reads int) int
	ensures
		result >= 0 && result <= 51200
		(result == 0) == (reads <= 0 || reads > 20)
		reads < 1 || reads > 4 || result == 51200
		reads <= 4 || reads > 20 || result == 204800 / reads
{
	if reads <= 0 || reads > 20 { return 0 }
	if reads <= 4 { return 51200 }
	return 204800 / reads
}

// Reserve the surrounding markup before giving the remaining space to
// text. Refuse malformed counts and oversized tags without subtraction.
pub fn mention_space(remaining int, reserve int, share int) int
	ensures
		result >= 0 && result <= 51200
		result == 0 || (result <= share && result <= remaining - reserve && reserve >= 0)
		result == 0 || (remaining <= 204800 && share <= 51200)
		remaining > 204800 || reserve < 0 || remaining <= reserve || share <= 0 || share > 51200
			|| result == share || result == remaining - reserve
{
	if remaining > 204800 || reserve < 0 || remaining <= reserve || share <= 0 || share > 51200 {
		return 0
	}
	left := remaining - reserve
	return if share < left { share } else { left }
}

// Both scopes have to admit the same image.
pub fn mention_image(total int, local int) bool
	ensures
		result == (total >= 0 && total < 4 && local == 0)
		!result || (total + 1 <= 4 && local + 1 == 1)
{
	return total >= 0 && total < 4 && local == 0
}

// Publication is exclusive with cancellation and duplicate delivery.
pub fn mention_commit(allowed bool, duplicate bool, released bool, current bool) bool
	ensures
		result == (allowed && !duplicate && !released && current)
		!result || (!duplicate && !released)
{
	return allowed && !duplicate && !released && current
}

// The local input transaction contains one user message. The initial
// prompt has its own limit. Accept only a bounded, checked record.
pub fn mention_append(sequence i64, scoped bool, typed bool, messages int,
	prompt_bytes int, record_bytes int) bool
	ensures
		result == (sequence >= 0 && sequence < 9007199254740991 && scoped && typed
			&& messages == 1 && prompt_bytes >= 1 && prompt_bytes <= 16384
			&& record_bytes >= 1 && record_bytes <= 4194304)
		!result || (sequence + 1 <= 9007199254740991 && scoped && typed)
		!result || (messages == 1 && record_bytes <= 4194304)
{
	return sequence >= 0 && sequence < 9007199254740991 && scoped && typed
		&& messages == 1 && prompt_bytes >= 1 && prompt_bytes <= 16384
		&& record_bytes >= 1 && record_bytes <= 4194304
}
