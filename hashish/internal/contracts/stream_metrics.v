module contracts

// Legacy progress has four members. A worker can supply a first-text
// measurement only once and within the time observed by its parent.
pub fn stream_frame(count int, members int, timed bool, exact bool, ms i64, elapsed i64) bool
	ensures
		result == (count >= 0 && count < 300 && ((!timed && members == 4)
			|| (timed && members == 5 && exact && count == 0 && ms >= 0
			&& ms <= 55000 && ms <= elapsed)))
		!result || !timed || count == 0
{
	if count < 0 || count >= 300 { return false }
	if !timed { return members == 4 }
	return count == 0 && members == 5 && exact && ms >= 0 && ms <= 55000 && ms <= elapsed
}

// Separate a real zero from missing measurements. Host timings start
// before launch. Provider time starts in the worker just before dispatch.
pub fn stream_sample(deltas int, provider i64, worker i64, preview i64) bool
	ensures
		result == (deltas >= 0 && deltas <= 300 && provider >= -1 && provider <= 55000
			&& worker >= -1 && preview >= -1 && provider <= worker
			&& (preview == -1 || preview >= worker)
			&& ((deltas == 0 && worker == -1 && preview == -1) || (deltas > 0 && worker >= 0)))
		!result || deltas > 0 || (provider == -1 && worker == -1 && preview == -1)
		!result || preview == -1 || (worker >= 0 && worker <= preview && provider <= preview)
{
	if deltas < 0 || deltas > 300 || provider < -1 || provider > 55000 { return false }
	if deltas == 0 { return provider == -1 && worker == -1 && preview == -1 }
	return worker >= 0 && provider <= worker && (preview == -1 || preview >= worker)
}

// A retry can leave the task pending even though this exchange ended.
// A poll that only schedules another poll has no terminal stream sample.
pub fn stream_terminal(status string, observed bool, waiting bool, interrupted bool) int
	ensures
		result >= 0 && result <= 4
		(result == 1) == (observed && !waiting && !interrupted && status == 'completed')
		(result == 2) == (observed && !waiting && interrupted && (status == 'failed' || status == 'pending'))
		(result == 3) == (observed && !waiting && !interrupted && (status == 'failed' || status == 'pending'))
		(result == 4) == (observed && !waiting && status == 'aborted')
{
	if !observed || waiting { return 0 }
	if status == 'aborted' { return 4 }
	if status == 'completed' && !interrupted { return 1 }
	if status == 'failed' || status == 'pending' {
		if interrupted { return 2 }
		return 3
	}
	return 0
}
