module contracts

// Polls have their own finite budget. They cannot create an unbounded
// sequence of successful provider calls inside a single approved attempt.
pub fn poll_available(used int, limit int) bool
	ensures
		result == (used >= 0 && used < limit && limit >= 1 && limit <= 256)
{
	return used >= 0 && used < limit && limit <= 256
}

// Zero previous means this request has never polled. A provider may
// request zero delay. A repeated deferral must move forward by a tick
// even on an early wake or after the machine clock has moved backward.
pub fn poll_deadline(now i64, previous i64, delay_ms int) i64
	ensures
		(result == 0) == (now < 1 || previous < 0 || previous >= 9007199254740991
			|| delay_ms < 0 || delay_ms > 600000 || now > 9007199254740991 - delay_ms)
		result == 0 || (result > previous && result >= now + delay_ms && result <= 9007199254740991
			&& (result == now + delay_ms || result == previous + 1))
{
	if now < 1 || previous < 0 || previous >= 9007199254740991 || delay_ms < 0
		|| delay_ms > 600000 || now > 9007199254740991 - i64(delay_ms) {
		return 0
	}
	at := now + delay_ms
	if at <= previous { return previous + 1 }
	return at
}

// Only a new request or a retry consumes another attempt. A normal poll
// resumes an already started attempt and gets a fresh lease.
pub fn generation_attempt(attempt int, polling bool, retrying bool) int
	ensures
		result >= 0 && result <= 9
		(result == 0) == (attempt < 0 || attempt > 9 || ((polling || retrying) && attempt == 0)
			|| (attempt == 9 && (!polling || retrying)))
		result == 0 || (polling && !retrying && result == attempt)
			|| ((!polling || retrying) && result == attempt + 1)
{
	if attempt < 0 || attempt > 9 || ((polling || retrying) && attempt == 0) { return 0 }
	if polling && !retrying { return attempt }
	if attempt == 9 { return 0 }
	return attempt + 1
}

// An explicit provider choice includes its selected model and thinking
// levels. A saved poll can only resume under the policy that issued it.
pub fn poll_route(named bool, approved bool, polling bool, scoped bool, same_policy bool) bool
	ensures
		result == (named && approved && (!polling || !scoped || same_policy))
		!result || (named && approved)
		!result || !polling || !scoped || same_policy
{
	if !named || !approved { return false }
	return !polling || !scoped || same_policy
}
