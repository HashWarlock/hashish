module contracts

// Cache warming policy from Pi (MIT, docs/vroom/PI-LICENSE). Monetary
// inputs are millionths of a dollar per million tokens. Multiplying by
// the token count gives trillionths of a dollar, without float rounding.
pub fn warm_benefit(tokens i64, input i64, output i64, read i64, write i64, idle bool) bool
	ensures
		!result || (tokens >= 1 && tokens <= 100000000)
		!result || (input >= 0 && output >= 0 && read >= 0 && write >= 0)
		!result || (input <= 1000000000 && output <= 1000000000 && read <= 1000000000 && write <= 1000000000)
		!result || (write > read || (write == 0 && input > read))
{
	if input < 0 || input > 1000000000 || write < 0 || write > 1000000000 { return false }
	if read < 0 || read > 1000000000 { return false }
	if write == 0 {
		if input <= read { return false }
		return warm_tokens(tokens, input - read, read, output, idle)
	}
	if write <= read { return false }
	return warm_tokens(tokens, write - read, read, output, idle)
}

// Resolve the applicable rate before multiplying. The selected premium
// and read rate are bounded on both branches, even for a free read.
fn warm_tokens(tokens i64, premium i64, read i64, output i64, idle bool) bool
	requires
		premium >= 1 && premium <= 1000000000
		read >= 0 && read <= 1000000000
	ensures
		!result || (tokens >= 1 && tokens <= 100000000)
		!result || (output >= 0 && output <= 1000000000)
{
	if tokens < 1 || tokens > 100000000 { return false }
	if output < 0 || output > 1000000000 { return false }
	miss := premium * tokens
	cost := read * tokens + output
	return warm_savings(miss, cost, idle)
}

fn warm_savings(miss i64, cost i64, idle bool) bool
	ensures
		!result || (miss > 0 && cost >= 0)
		!result || (miss >= cost + 50000000000)
		!result || !idle || (3 * miss >= 20 * (cost + 50000000000))
{
	if miss < 0 || miss > 100000000000000000 || cost < 0 || cost > 100000001000000000 {
		return false
	}
	// Require at least five cents expected savings. Idle continuation
	// probability is 3/20, streaming is 1.
	if idle { return 3 * miss >= 20 * (cost + 50000000000) }
	return miss >= cost + 50000000000
}

pub fn warm_deadline(start i64, entry i64, lifetime i64, idle bool) i64
	ensures
		result >= 0 && result <= 9007199258340991
		result == 0 || (result <= entry + lifetime && result <= start + 3600000)
		result == 0 || !idle || result <= start + 1800000
		result == 0 || result == entry + lifetime || result == start + 3600000 || result == start + 1800000
{
	if start < 0 || entry < start || entry > 9007199254740991 || lifetime < 1
		|| lifetime > 2147483647000 {
		return 0
	}
	end := start + if idle { i64(1800000) } else { i64(3600000) }
	if entry + lifetime < end { return entry + lifetime }
	return end
}

// No refresh may be sent before its due time or past the midpoint
// between the due time and expiry. The phase deadline is exclusive.
pub fn warm_dispatch_time(now i64, entry i64, delay i64, lifetime i64, deadline i64) bool
	ensures
		!result || (now >= entry + delay && now < deadline && now < entry + lifetime)
		!result || (2 * (now - entry) <= lifetime + delay)
		!result || (delay > 0 && delay < lifetime && entry >= 0)
{
	if entry < 0 || now < entry || now >= deadline || now > 9007199254740991 { return false }
	if delay <= 0 || delay >= lifetime || lifetime > 2147483647000 { return false }
	if now < entry + delay || now >= entry + lifetime { return false }
	age := now - entry
	return 2 * age <= lifetime + delay
}

// 0 stops the run. A subagent may refresh only during its current run.
pub fn warm_phase(top bool, ended bool, running bool, generating bool, compacting bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (!generating && !compacting && running && !ended)
		(result == 2) == (!generating && !compacting && (!running || ended) && top)
		!ended || result != 1
{
	if generating || compacting { return 0 }
	if running && !ended { return 1 }
	return if top { 2 } else { 0 }
}

// Always repeat these checks after resolving fresh provider credentials.
pub fn warm_allowed(current bool, use bool, same bool, context bool, replay bool,
	on_time bool, affordable bool) bool
	ensures
		result == (current && use && same && context && replay && on_time && affordable)
		!result || (current && same && use)
		!result || (context && on_time)
{
	return current && use && same && context && replay && on_time && affordable
}

// A late reply can be billed to the original harness even after an
// interruption. It cannot arm another refresh on a replacement run.
// 0 discard, 1 record once, 2 record and consider the next timer.
pub fn warm_reply(dispatched bool, answered bool, same bool, current bool, success bool) int
	ensures
		result >= 0 && result <= 2
		(result > 0) == (dispatched && !answered && same)
		(result == 2) == (dispatched && !answered && same && current && success)
		current || result < 2
{
	if !dispatched || answered || !same { return 0 }
	return if current && success { 2 } else { 1 }
}
