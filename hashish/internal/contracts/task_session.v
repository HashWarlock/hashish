module contracts

// A session owns bounded, disjoint sets of children. Each plan consumes
// one ID for its parent, followed by a consecutive range for the children.
pub fn task_capacity(used int, count int, first i64) bool
	ensures
		result == (used >= 0 && used <= 256 && count >= 1 && count <= 8
			&& used + count < 256 && first >= 2 && first <= 9007199254740990 - count)
		!result || first + count + 1 <= 9007199254740991
{
	if used < 0 || used > 256 || count < 1 || count > 8 { return false }
	return used + count < 256 && first >= 2 && first <= 9007199254740990 - count
}

// Host-installed routing is the only authority to choose an invocation.
// Invalid input never claims a match. Terminal records keep their route.
pub fn task_route(found bool, terminal bool, valid bool, occupied bool, writable bool) int
	ensures
		result >= 0 && result <= 4
		(result == 0) == (!writable || !found)
		(result == 1) == (writable && found && terminal)
		(result == 2) == (writable && found && !terminal && !valid)
		(result == 3) == (writable && found && !terminal && valid && occupied)
		(result == 4) == (writable && found && !terminal && valid && !occupied)
{
	if !writable || !found { return 0 }
	if terminal { return 1 }
	if !valid { return 2 }
	if occupied { return 3 }
	return 4
}

// Only a still-listed, unconsumed value can resume a child. A replay
// cannot turn a terminal task into a fresh invocation.
pub fn task_continue(terminal bool, wake int, bound bool, consumed bool) bool
	ensures
		result == (!terminal && wake == 1 && bound && !consumed)
{
	if terminal || consumed { return false }
	return bound && wake == 1
}

// Pi #waitingOn / #woke. Zero holds the checkpoint. One wakes with the
// ended subset and parks again. Two settles the parent with every key.
pub fn task_join(any bool, waiting int, ended int) int
	ensures
		result >= -1 && result <= 2
		(result == -1) == (waiting < 1 || waiting > 8 || ended < 0 || ended > waiting)
		(result == 0) == (waiting >= 1 && waiting <= 8 && ended >= 0 && ended < waiting && (!any || ended == 0))
		(result == 1) == (waiting >= 1 && waiting <= 8 && ended > 0 && ended < waiting && any)
		(result == 2) == (waiting >= 1 && waiting <= 8 && ended == waiting)
{
	if waiting < 1 || waiting > 8 || ended < 0 || ended > waiting { return -1 }
	if ended == waiting { return 2 }
	if !any || ended == 0 { return 0 }
	return 1
}

// Recover only reachable checkpoints. The caller also checks the
// membership and uniqueness of the completed IDs against terminal rows.
pub fn task_checkpoint(any bool, total int, terminal int, done int) bool
	ensures
		result == (total >= 1 && total <= 8 && terminal >= 0 && terminal <= total
			&& ((any && done == terminal) || (!any && terminal == total && done == total)
			|| (!any && terminal < total && done == 0)))
		!result || (done >= 0 && done <= terminal)
{
	if total < 1 || total > 8 || terminal < 0 || terminal > total { return false }
	if any || terminal == total { return done == terminal }
	return done == 0
}

// A memo-only write changes the store sequence, but not the task graph.
// Listeners see only a confirmed successor with a visible projection change.
pub fn task_notify(head i64, receipt i64, changed bool, durable bool) bool
	ensures
		result == (head >= 1 && head < 65536 && receipt == head + 1 && changed && durable)
		!result || (receipt >= 2 && receipt <= 65536)
{
	if !changed || !durable || head < 1 || head >= 65536 { return false }
	return receipt == head + 1
}
