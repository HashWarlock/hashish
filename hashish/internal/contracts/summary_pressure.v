module contracts

// A reviewed worker must leave room for the entire retained tail. Zero
// disables only the early warning. A manual review keeps 1..20000 tokens.
pub fn summary_budget(window i64, reserve i64, keep i64, background i64) bool
	ensures
		result == (window > 1 && window <= 10000000 && reserve >= 1 && reserve < window
			&& keep > 0 && keep <= 20000 && keep <= window - reserve
			&& background >= 0 && background <= window - reserve)
		!result || (window - reserve - background >= 0 && window - reserve > 0)
{
	if window <= 1 || window > 10000000 || reserve < 1 || reserve >= window { return false }
	if keep <= 0 || keep > 20000 || keep > window - reserve { return false }
	return background >= 0 && background <= window - reserve
}

// Only a cut that advances the previous marker can trigger work. Compare
// strictly, including when the two thresholds coincide. 0 is ready,
// 1 recommends review and 2 requires review.
pub fn summary_pressure(tokens i64, blocking i64, early i64, advances bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (advances && tokens > blocking)
		(result == 1) == (advances && tokens <= blocking && tokens > early)
		!advances || result != 0 || (tokens <= blocking && tokens <= early)
{
	if !advances { return 0 }
	if tokens > blocking { return 2 }
	if tokens > early { return 1 }
	return 0
}
