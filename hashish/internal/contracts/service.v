module contracts

// Internal states used by the launcher. Only a fresh reply while the
// lifetime lock is held proves liveness. Never infer it from a saved PID.
// 0 stopped, 1 running, 2 not answering, 3 unproven.
pub fn service_state(held bool, answered bool, matched bool, valid bool) int
	ensures
		result >= 0 && result <= 3
		(result == 0) == !held
		(result == 1) == (held && answered && matched && valid)
		(result == 2) == (held && !answered)
		(result == 3) == (held && answered && (!matched || !valid))
{
	if !held { return 0 }
	if !answered { return 2 }
	if !matched || !valid { return 3 }
	return 1
}

// The launcher admits the whole portfolio before a start or a restart.
// Stop is available to the local OS account even after OAuth sign-out.
// 0 refuse, 1 reuse, 2 launch, 3 stop, 4 stop then launch, 5 already stopped.
pub fn service_plan(action string, state int, admitted bool, same bool) int
	ensures
		result >= 0 && result <= 5
		(result == 1) == (action == 'start' && state == 1 && admitted && same)
		(result == 2) == ((action == 'start' || action == 'restart') && state == 0 && admitted)
		(result == 3) == (action == 'stop' && state == 1)
		(result == 4) == (action == 'restart' && state == 1 && admitted)
		(result == 5) == (action == 'stop' && state == 0)
		(state == 0 || state == 1) || result == 0
{
	if state != 0 && state != 1 { return 0 }
	if action == 'stop' {
		if state == 1 { return 3 }
		return 5
	}
	if !admitted || (action != 'start' && action != 'restart') { return 0 }
	if state == 0 { return 2 }
	if action == 'restart' { return 4 }
	if same { return 1 }
	return 0
}

pub fn service_metadata(pid i64, port i64, started i64) bool
	ensures
		result == (pid > 1 && pid <= 2147483647 && port >= 1 && port <= 65535 && started > 0 && started <= 9007199254740991)
{
	if pid < 2 || pid > 2147483647 || port < 1 || port > 65535 { return false }
	return started >= 1 && started <= 9007199254740991
}

// Private control messages carry one-time probe identifiers, never keys.
pub fn service_id(length int, lowercase_hex bool) bool
	ensures
		result == (length == 64 && lowercase_hex)
{
	if length != 64 { return false }
	return lowercase_hex
}

// The spawned listener must see the original intent, an active controller,
// a free lifetime lock and the same independently authorized portfolio.
pub fn service_boot(controller bool, acquired bool, intent bool, bound bool) bool
	ensures
		result == (controller && acquired && intent && bound)
{
	if !controller || !acquired { return false }
	return intent && bound
}

// A stale stop request cannot stop a replacement. Only the answering
// instance may have its launch intent withdrawn.
pub fn service_stop(state int, current bool, serialized bool) bool
	ensures
		result == (state == 1 && current && serialized)
{
	if !serialized || !current { return false }
	return state == 1
}

// A restart cannot proceed merely because a stop was requested. The
// old server releases the lifetime lock after draining and closing.
pub fn service_spawn(plan int, released bool, retired bool) bool
	ensures
		result == (released && (plan == 2 || (plan == 4 && retired)))
{
	if !released { return false }
	if plan == 2 { return true }
	return plan == 4 && retired
}

pub fn service_reveal(state int, permitted bool, binding bool, generation bool, stored bool) bool
	ensures
		result == (state == 1 && permitted && binding && generation && stored)
{
	if state != 1 || !permitted || !binding { return false }
	return generation && stored
}

// A launcher uses a monotonic stopwatch. At the deadline it relinquishes
// its intent. A late child may never finish a cancelled start.
pub fn service_wait(elapsed i64, budget i64, failed bool) bool
	ensures
		result == (!failed && elapsed >= 0 && elapsed < budget && budget <= 30000)
{
	if failed || budget <= 0 || budget > 30000 { return false }
	return elapsed >= 0 && elapsed < budget
}

// The first instance ends before any new intent can become active.
// Only a fresh challenge on the current generation gets an answer.
pub fn service_poll(authorized bool, intent bool, fresh bool, valid bool) int
	ensures
		result >= 0 && result <= 2
		(result == 0) == (!authorized || !intent)
		(result == 1) == (authorized && intent && (!fresh || !valid))
		(result == 2) == (authorized && intent && fresh && valid)
{
	if !authorized || !intent { return 0 }
	if !valid || !fresh { return 1 }
	return 2
}
