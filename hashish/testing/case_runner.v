module testing

import hashish.internal.contracts
import hashish.internal.model
import json2
import sync
import time

// Only this explicit, public description is retained from a thrown error.
pub struct ProbeFailure {
	Error
pub:
	label string
}

pub fn (e ProbeFailure) msg() string { return e.label }

@[heap]
struct ProbeObservation {
mut:
	gate &sync.Mutex = sync.new_mutex()
	last string      = 'nothing passed yet'
}

fn (mut o ProbeObservation) set(label string) {
	o.gate.lock()
	o.last = label
	o.gate.unlock()
}

fn (mut o ProbeObservation) get() string {
	o.gate.lock()
	defer { o.gate.unlock() }
	return o.last
}

fn (mut o ProbeObservation) failure(e IError) {
	if e is ProbeFailure {
		o.set(page_line(e.label))
	} else {
		o.set('probe failed')
	}
}

// Probe results appear in timeout diagnostics. Supply synthetic, public
// values only. Both probe and predicate errors retry on the case's clock.
pub fn (c CaseWaits) eventually(probe fn () !json2.Any, accepts fn (json2.Any) !bool) !json2.Any {
	mut state := &ProbeObservation{}
	w := c.begin(fn [mut state] () string { return 'eventually: ' + state.get() })!
	for c.active() && !w.aborted() {
		mut readable := true
		value := probe() or {
			state.failure(err)
			readable = false
			json2.Any(json2.null)
		}
		mut passed := false
		if readable && c.active() && !w.aborted() {
			passed = accepts(value) or {
				state.failure(err)
				readable = false
				false
			}
			if readable && !passed {
				state.set(page_line(model.encode(value)) + ' did not pass')
			}
		}
		match contracts.wait_poll(c.active(), w.aborted(), readable, passed) {
			2 { return value }
			1 { time.sleep(10 * time.millisecond) }
			else { break }
		}
	}
	return error(state.get())
}

pub struct WaitFailure {
	Error
pub:
	timeout        bool
	cleanup_failed bool
	report         WaitReport
}

pub fn (e WaitFailure) msg() string {
	if e.timeout { return 'Vroom test case timed out' }
	if e.cleanup_failed { return 'Vroom test teardown failed' }
	return 'Vroom test body failed'
}

struct TimeoutResult {
	expired bool
	report  WaitReport
}

fn case_timer(c CaseWaits, clock time.StopWatch, budget time.Duration, stop chan bool) TimeoutResult {
	limit := budget - clock.elapsed()
	if limit <= 0 { return TimeoutResult{true, c.end(true)} }
	select {
		_ := <-stop {
		}
		limit {
			return TimeoutResult{true, c.end(true)}
		}
	}
	return TimeoutResult{}
}

// The guard is cooperative. A callback must observe its context or return.
// The timer never kills a thread or allows teardown to race a live body.
pub fn run_wait_case(name string, limit time.Duration, body fn (CaseWaits) !, teardown Cleanup) ! {
	if limit <= 0 { return error('Vroom test case requires a positive timeout') }
	c := new_case_waits(name)
	stop := chan bool{}
	clock := time.new_stopwatch()
	t := spawn case_timer(c, clock, limit, stop)
	mut passed := true
	body(c) or { passed = false }
	mut clean := true
	teardown() or { clean = false }
	over := clock.elapsed() >= limit
	stop.close()
	timer := t.wait()
	result := contracts.wait_finish(timer.expired || over, passed, clean)
	report := if timer.expired { timer.report } else { c.end(result >= 2) }
	if result != 0 {
		return WaitFailure{ timeout: result == 3, cleanup_failed: !clean, report: report }
	}
}
