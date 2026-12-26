module contracts

// The provider can postpone an eligible retry. It cannot spend an extra
// attempt, shorten the reviewed backoff or make the owner wait past the cap.
// Zero denotes refusal. No hint leaves even a long local backoff intact.
pub fn provider_wait(backoff int, cap_ms int, hint i64) int
	ensures
		(result != 0) == (backoff >= 1 && backoff <= cap_ms && cap_ms <= 600000
			&& hint >= 0 && hint <= 60000 && hint <= cap_ms)
		result == 0 || (result >= backoff && result >= hint && result <= cap_ms
			&& (result == backoff || result == hint))
		result == 0 || result <= 600000
{
	if backoff < 1 || cap_ms > 600000 || backoff > cap_ms || hint < 0 || hint > 60000
		|| hint > cap_ms { return 0 }
	if hint > backoff { return int(hint) }
	return backoff
}

// Only an actual extension of the approved schedule is checkpointed.
// Replay must reject a fabricated, redundant or conflicting fourth field.
pub fn retry_checkpoint_delay(backoff int, cap_ms int, hint i64, present bool, transient bool) int
	ensures
		(result > 0) == (backoff >= 1 && backoff <= cap_ms && cap_ms <= 600000
			&& ((!present && hint == 0) || (present && transient && hint > backoff
				&& hint <= 60000 && hint <= cap_ms)))
		result == 0 || (result >= backoff && result <= cap_ms && result <= 600000)
		result == 0 || (!present && result == backoff) || (present && result == hint)
{
	if present {
		if !transient || hint <= backoff { return 0 }
	} else if hint != 0 { return 0 }
	return provider_wait(backoff, cap_ms, hint)
}
