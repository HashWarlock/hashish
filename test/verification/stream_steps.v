module contracts

// The same delta must pass both processes. Clocks are monotonic intervals,
// with the host clock started first and the preview committed last.
pub fn first_text_path(ms i64, transport i64, worker i64, preview i64, previous int) (accepted bool, repeated bool)
	requires
		transport >= 0 && transport <= worker && worker <= preview
		previous >= 0 && previous < 300
	ensures
		accepted == (previous == 0 && ms >= 0 && ms <= 55000 && ms <= transport)
		!accepted || ms <= preview
		!repeated
{
	first := worker_first_text(ms) && stream_frame(previous, 5, true, true, ms, transport)
		&& stream_sample(previous + 1, ms, worker, preview)
	return first, stream_frame(previous + 1, 5, true, true, ms, transport)
}

// An interrupted attempt and its fresh retry have independent outcomes.
// A stale lease or a pending remote handle must add no observation.
pub fn interrupted_retry(owned bool, live bool, waiting bool, retry_ok bool) (first int, second int)
	ensures
		(first == 2) == (owned && live && !waiting)
		first == 0 || first == 2
		(second == 1) == retry_ok
		second == 1 || second == 3
{
	committed := durable_settle(owned, true, true, live)
	event := stream_terminal('pending', committed, waiting, true)
	if retry_ok { return event, stream_terminal('completed', true, false, false) }
	return event, stream_terminal('failed', true, false, false)
}
