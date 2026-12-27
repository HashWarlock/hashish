module durable

// Pi packages/durable/src/timers.ts. See docs/vroom/PI-LICENSE.
// A host either returns a disarm function, declines with an empty
// registration, or fails. Every callback and cancellation runs unlocked.
import hashish.internal.contracts
import sync
import time

pub struct TimerRegistration {
pub:
	disarm ?fn ()
}

pub struct TimerHost {
pub:
	arm    ?fn (fn (), i64, bool) !TimerRegistration
	report ?fn (string)
}

struct TimerOwner {
	host TimerHost
mut:
	gate     &sync.Mutex = sync.new_mutex()
	reported bool
}

@[noinit]
pub struct TaskTimers {
	owner &TimerOwner
}

pub fn task_timers(host TimerHost) TaskTimers {
	return TaskTimers{&TimerOwner{host: host}}
}

struct TimerState {
	fire fn () @[required]
mut:
	gate     &sync.Mutex = sync.new_mutex()
	native   bool
	settled  bool
	stop     chan bool = chan bool{cap: 1}
	disarm   ?fn ()
}

@[noinit]
pub struct TaskAlarm {
	state &TimerState
}

fn (a TaskAlarm) claim(origin bool, cancel bool) bool {
	mut state := a.state
	state.gate.lock()
	decision := contracts.timer_claim(state.settled, state.native, origin, cancel)
	if decision != 0 { state.settled = true }
	native := state.native
	disarm := state.disarm
	state.gate.unlock()
	if decision == 1 { state.fire() }
	if decision == 2 {
		if native {
			state.stop <- true
		} else if stop := disarm {
			stop()
		}
	}
	return decision != 0
}

// True only for the first cancellation of a still-pending alarm.
pub fn (a TaskAlarm) cancel() bool {
	return a.claim(false, true)
}

fn (a TaskAlarm) wait_native(delay i64) {
	stop := a.state.stop
	mut left := delay
	for left > 0 {
		ms := contracts.timer_slice(left)
		select {
			_ := <-stop { return }
			ms * time.millisecond {}
		}
		left -= ms
	}
	a.claim(true, false)
}

fn (a TaskAlarm) fallback(delay i64) {
	mut state := a.state
	state.gate.lock()
	active := !state.settled
	state.native = true
	state.gate.unlock()
	if active { spawn a.wait_native(delay) }
}

fn (timers TaskTimers) schedule(fire fn (), delay i64, background bool) ?TaskAlarm {
	mut owner := timers.owner
	alarm := TaskAlarm{&TimerState{fire: fire}}
	arm := owner.host.arm or {
		alarm.fallback(delay)
		return alarm
	}
	mut failed := false
	registration := arm(fn [alarm] () { alarm.claim(false, false) }, delay, background) or {
		failed = true
		TimerRegistration{}
	}
	accepted := registration.disarm != none
	mode := contracts.timer_fallback(background, accepted, failed)
	if mode == 0 {
		mut state := alarm.state
		state.gate.lock()
		state.disarm = registration.disarm
		state.gate.unlock()
		return alarm
	}
	owner.gate.lock()
	log := contracts.timer_report(background, accepted, failed, owner.reported)
	if !background { owner.reported = true }
	owner.gate.unlock()
	// Retire the host callback before notifying the error handler.
	if mode == 1 { alarm.fallback(delay) } else { alarm.cancel() }
	if log {
		if report := owner.host.report {
			report(if failed { 'Timer host failed' } else { 'Timer host declined a required timer' })
		}
	}
	if mode == 2 { return none }
	return alarm
}

pub fn (timers TaskTimers) foreground(fire fn (), delay_ms i64) TaskAlarm {
	return timers.schedule(fire, delay_ms, false) or { panic('Required timer missing') }
}

pub fn (timers TaskTimers) background(fire fn (), delay_ms i64) ?TaskAlarm {
	return timers.schedule(fire, delay_ms, true)
}
