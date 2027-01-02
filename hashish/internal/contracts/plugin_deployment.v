module contracts

// The root is bound to one product. Only the current server with its
// original grant may issue a snapshot or advance a recorded change.
pub fn deployment_live(open bool, issued i64, grant i64, term int, current int) bool
	ensures
		result == (open && issued > 0 && grant == issued && term > 0 && term == current)
{
	return open && issued > 0 && grant == issued && term > 0 && term == current
}

// Increment the durable server generation before boot. A pending record
// already consumed its sequence. Startup must never dispatch it again.
pub fn deployment_boot(granted bool, matches bool, term int) int
	ensures
		(result > 0) == (granted && matches && term >= 0 && term < 2147483647)
		result == -1 || (result > term && result == term + 1)
{
	if !granted || !matches || term < 0 || term >= 2147483647 { return -1 }
	return term + 1
}

pub fn deployment_claim(live bool, active bool, revision int, expected int, seq int) int
	ensures
		(result > 0) == (live && !active && revision >= 0 && revision == expected && seq >= 0 && seq < 2147483647)
		result == -1 || (result > seq && result == seq + 1)
{
	if !live || active || revision < 0 || revision != expected || seq < 0 || seq >= 2147483647 {
		return -1
	}
	return seq + 1
}

// Server, workers and web run in order. Four authorizes the final save.
pub fn deployment_step(live bool, ticket int, recorded int, stage int, requested int) int
	ensures
		(result != -1) == (live && ticket > 0 && ticket == recorded && stage >= 1 && stage <= 3 && requested == stage)
		result == -1 || (result > stage && result <= 4 && result == stage + 1)
		result != 4 || (requested == 3 && ticket == recorded && live)
{
	if !live || ticket <= 0 || ticket != recorded || requested != stage || stage < 1 || stage > 3 {
		return -1
	}
	return stage + 1
}

// Recheck is restricted to one repaired folder at its previous root.
pub fn deployment_recheck(live bool, refused bool, chosen bool, same_root bool, pinned bool) bool
	ensures
		result == (live && refused && chosen && same_root && !pinned)
{
	return live && refused && chosen && same_root && !pinned
}

// Zero keeps the running copy, one loads an approved digest and two
// retires a previous copy. A scoped repair leaves other folders alone.
pub fn deployment_change(selected bool, running bool, approved bool, same bool) int
	ensures
		result >= 0 && result <= 2
		(result == 1) == (selected && approved && (!running || !same))
		(result == 2) == (selected && running && !approved)
		selected || result == 0
{
	if !selected { return 0 }
	if !approved { return if running { 2 } else { 0 } }
	if running && same { return 0 }
	return 1
}

// A failed replacement leaves an approved last good version running.
// Identity 0 means absent, 1 keeps the current copy, 2 accepts the new copy.
pub fn deployment_result(running bool, approved bool, changed bool, failed bool) int
	ensures
		result >= 0 && result <= 2
		(result == 2) == (approved && changed && !failed)
		(result == 1) == (approved && running && (!changed || failed))
		approved || result == 0
{
	if !approved { return 0 }
	if changed && !failed { return 2 }
	if running { return 1 }
	return 0
}

// Report only events belonging to the current incarnation. A held exit
// cannot retire a new worker, even after that successor has already left.
pub fn deployment_notice(live bool, current i64, incoming i64, present bool, exit bool, duplicate bool) bool
	ensures
		result == (live && current > 0 && incoming == current && present != exit && !duplicate)
{
	return live && current > 0 && incoming == current && present != exit && !duplicate
}

pub fn deployment_dirty(saved bool, sent bool, same bool, failed bool) bool
	ensures
		result == (saved != sent || (saved && sent && (!same || failed)))
{
	if saved != sent { return true }
	return saved && (failed || !same)
}

// On reboot an unfinished rollout stays visible as interrupted. It is
// never eligible for the old server's later completion.
pub fn deployment_store(live bool, pending bool, prior int, next int, finish bool) bool
	ensures
		result == (live && prior >= 0 && next > 0 && next <= 2147483647 && ((finish && pending && prior == next) || (!finish && !pending && prior < 2147483647 && prior == next - 1)))
		!result || pending == finish
		!result || (next >= prior && (finish || next > prior))
{
	if !live || pending != finish || prior < 0 || next <= 0 || next > 2147483647 { return false }
	if finish { return prior == next }
	return prior == next - 1
}
