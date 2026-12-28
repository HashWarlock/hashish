module contracts

// A duplicate request and a duplicate dispatch cannot revive the same
// action, even while the original grant is still valid.
pub fn consent_once_step(last i64, id i64, now i64, expiry i64) bool
	ensures
		result == (last >= 0 && id > last && id <= 9007199254740991 && now > 0 && expiry > now)
{
	if !consent_next(last,id) || consent_next(id,id) { return false }
	consumed := consent_dispatch(2,true,true,expiry,now)
	if consumed != 3 { return false }
	return consent_dispatch(consumed,true,true,expiry,now) == -1
}

// Keys typed into the earlier client or before the prompt was painted
// cannot trigger a side effect.
pub fn consent_input_step(same bool, painted i64, clock i64, yes bool, live bool) bool
	ensures
		result == (same && painted >= 0 && clock >= painted && clock - painted >= 300 && yes && live)
{
	key := consent_key(true,same,painted,clock,yes)
	phase := if key == 2 { 2 } else { 1 }
	return consent_dispatch(phase,true,live,2,1) == 3
}

pub fn consent_expiry_step(start i64, answer i64, finish i64, initial i64, refreshed i64, current i64) bool
	ensures
		result == (start > 0 && start <= answer && answer <= finish && finish < initial &&
			finish < refreshed && finish < current)
{
	accepted := consent_deadline(start,answer,initial,refreshed)
	latest := consent_deadline(answer,finish,accepted,current)
	return consent_dispatch(2,true,true,latest,finish) == 3
}

// The callback may close the session, revoke access or fail. The caller
// checks the original deadline and the current grant after it returns.
pub fn consent_return_step(at i64, done i64, expiry i64, current i64, ok bool, open bool) bool
	ensures
		result == (at > 0 && done >= at && done < expiry && done < current && ok && open)
{
	phase := consent_dispatch(2,true,true,expiry,at)
	limit := consent_deadline(at,done,expiry,current)
	return consent_publish(phase,ok,open,limit,done)
}

pub fn consent_file_step(identity bool, digest bool, prior i64, size i64, read int, allowed bool) bool
	ensures
		result == (identity && digest && prior >= 0 && prior <= 16777216 &&
			size == prior && read == size && allowed)
{
	verified := consent_file(true,identity,digest,prior,size,read)
	grant := if allowed { i64(2) } else { i64(0) }
	return consent_publish(3,verified,true,grant,1)
}
