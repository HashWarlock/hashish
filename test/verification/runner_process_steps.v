module contracts

fn runner_stop_after_loss(first i64, stop i64, tick i64, alive bool) bool
	ensures
		result == (alive && first >= 0 && stop >= first && tick >= stop && tick - first >= 5000)
{
	grace := runner_grace(alive, -1, first)
	if grace < 0 || stop < first || tick < stop { return false }
	kept := runner_grace(alive, grace, stop)
	return runner_terminate(alive, true, 0, kept, tick)
}

fn runner_stalled_start(start i64, connected i64, now i64, ready bool) bool
	ensures
		result == (start >= 0 && connected >= start && now >= connected
			&& !ready && now - start >= 60000)
{
	if connected < start || now < connected { return false }
	return runner_terminate(true, ready, start, -1, now)
}

fn runner_link_then_exit(server bool, cancelled bool, stop bool, zero bool, signal bool,
	expired bool) int
	ensures
		(result == 1) == ((stop || (server && cancelled)) && (zero || signal))
		(result == 2) == (!stop && !(server && cancelled) && (zero || server || expired))
		!stop || zero || signal || result == 0
{
	link := runner_disconnect(true, false, server, cancelled)
	return runner_exit(true, stop || link == 1, zero, signal, link == 2 || expired, false)
}

fn runner_no_late_kill(start i64, closed i64, now i64) bool
	ensures
		!result
{
	link := runner_disconnect(false, false, true, false)
	grace := runner_grace(link != 0, closed, now)
	return runner_terminate(link != 0, false, start, grace, now)
}
