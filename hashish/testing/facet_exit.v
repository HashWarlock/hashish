module testing

import hashish.internal.contracts

// Run a suite in one checkout. The final check is outside the callback
// and its defers, including any early close. The caller controls how to
// report the result. There is no process-global loader or exit callback.
pub fn (l FacetLoader) run_checked(body fn (FacetLoader) !) ! {
	mut s := l.state
	s.gate.lock()
	if !contracts.fixture_exit_start(!s.closed, s.guarded) {
		s.gate.unlock()
		return error(unavailable)
	}
	s.guarded = true
	s.gate.unlock()
	defer {
		s.gate.lock()
		s.guarded = false
		s.retained.clear()
		s.gate.unlock()
	}
	mut passed := true
	body(l) or { passed = false }
	mut intact := true
	changed := l.audit(true, true) or {
		intact = false
		[]string{}
	}
	match contracts.fixture_exit_result(passed, intact, changed.len != 0) {
		0 { return }
		1 { return error('Vroom fixture failed') }
		2 { return error('The checkout changed during this process. Review ' + changed.join(', ')) }
		else { return error(unavailable) }
	}
}
