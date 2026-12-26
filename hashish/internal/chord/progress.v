module chord

import sync
import time

pub const progress_bytes_per_second = 100 * 1024

// ProgressSchedule owns the timing decisions. Feed poll a monotonic elapsed
// duration after each mark, timer wake-up and completed write.
pub struct ProgressSchedule {
pub:
	min_interval time.Duration
mut:
	started time.Duration
	delay   time.Duration
	dirty   bool
	writing bool
	stopped bool
}

pub fn (mut s ProgressSchedule) mark() {
	if !s.stopped {
		s.dirty = true
	}
}

// poll returns none when idle, a positive delay to recheck, or zero to
// claim the next commit. A timer firing early cannot claim a write.
pub fn (mut s ProgressSchedule) poll(now time.Duration) ?time.Duration {
	if s.stopped || s.writing || !s.dirty {
		return none
	}
	elapsed := now - s.started
	if elapsed < s.delay {
		return s.delay - elapsed
	}
	s.dirty = false
	s.writing = true
	s.started = now
	return time.Duration(0)
}

// finish measures the pause from the start of the write. A failed commit
// passes zero bytes and waits only the minimum. Round up to a nanosecond.
pub fn (mut s ProgressSchedule) finish(bytes int) {
	if !s.writing {
		return
	}
	s.writing = false
	size := if bytes > 0 { i64(bytes) } else { i64(0) }
	// Split before scaling. An int can hold more bytes than a Duration can
	// represent at this rate, especially for cumulative progress counters.
	seconds := size / progress_bytes_per_second
	remainder := size % progress_bytes_per_second
	tail := (remainder * i64(time.second) + progress_bytes_per_second - 1) / progress_bytes_per_second
	cost := if seconds > (max_i64 - tail) / i64(time.second) {
		time.Duration(max_i64)
	} else {
		time.Duration(seconds * i64(time.second) + tail)
	}
	s.delay = if cost > s.min_interval { cost } else { s.min_interval }
}

pub fn (mut s ProgressSchedule) stop() {
	s.stopped = true
}

// A waiter can be observed more than once. Closing done publishes the
// original result to all observers, even if nobody is waiting yet.
@[heap]
pub struct ProgressWaiter {
	done chan bool = chan bool{}
mut:
	gate    &sync.Mutex = sync.new_mutex()
	failure IError      = none
}

pub fn (w &ProgressWaiter) wait() ! {
	_ := <-w.done or { false }
	if w.failure !is none {
		return w.failure
	}
}

pub fn (mut w ProgressWaiter) resolve() {
	w.settle(none)
}

pub fn (mut w ProgressWaiter) reject(failure IError) {
	w.settle(failure)
}

fn (mut w ProgressWaiter) settle(failure IError) {
	w.gate.lock()
	defer { w.gate.unlock() }
	if !w.done.closed {
		w.failure = failure
		w.done.close()
	}
}

// A worker exists only while there is a timer or a commit in flight.
// The gate protects scheduling and queue ownership, never user callbacks.
@[heap]
pub struct Progress {
	write    fn () !int  @[required]
	on_error fn (IError) @[required]
	clock    time.StopWatch = time.new_stopwatch()
	cancel   chan bool      = chan bool{}
mut:
	gate     &sync.Mutex = sync.new_mutex()
	schedule ProgressSchedule
	pending  []&ProgressWaiter
	running  bool
	idle     chan bool
}

pub fn new_progress(write fn () !int, on_error fn (IError), min_interval time.Duration) &Progress {
	return &Progress{
		write:    write
		on_error: on_error
		schedule: ProgressSchedule{ min_interval: min_interval }
	}
}

pub fn (mut p Progress) mark() {
	p.enqueue(none)
}

pub fn (mut p Progress) mark_and_wait() &ProgressWaiter {
	mut waiter := &ProgressWaiter{}
	p.enqueue(waiter)
	return waiter
}

struct ProgressBatch {
	delay time.Duration
mut:
	waiters []&ProgressWaiter
}

fn (mut p Progress) take_pending() []&ProgressWaiter {
	waiters := p.pending.clone()
	p.pending = []&ProgressWaiter{}
	return waiters
}

fn (mut p Progress) next_batch() ?ProgressBatch {
	delay := p.schedule.poll(p.clock.elapsed())?
	if delay > 0 {
		return ProgressBatch{ delay: delay }
	}
	return ProgressBatch{ waiters: p.take_pending() }
}

fn (mut p Progress) enqueue(waiter ?&ProgressWaiter) {
	p.gate.lock()
	defer { p.gate.unlock() }
	if mut w := waiter {
		if p.schedule.stopped {
			w.reject(error('Progress stopped'))
			return
		}
		p.pending << w
	}
	p.schedule.mark()
	if p.running {
		return
	}
	// Claim an immediate batch before returning to the producer. A second
	// mark belongs to the next commit even if the worker has not run yet.
	work := p.next_batch() or { return }
	p.running = true
	p.idle = chan bool{}
	spawn p.run_progress(work)
}

fn (mut b ProgressBatch) commit(write fn () !int, on_error fn (IError)) int {
	size := write() or {
		for mut w in b.waiters {
			w.reject(err)
		}
		on_error(err)
		return 0
	}
	for mut w in b.waiters {
		w.resolve()
	}
	return size
}

// Keep the timer select in a direct helper so the native compiler
// retains its channel support in a binary that only spawns the worker.
@[markused]
fn (p &Progress) wait_timer(delay time.Duration) {
	select {
		_ := <-p.cancel {
		}
		delay {
		}
	}
}

fn (mut p Progress) run_progress(first ProgressBatch) {
	mut work := first
	for {
		mut size := 0
		started := p.clock.elapsed()
		if work.delay > 0 {
			// Keep conversion to native timer deadlines within range.
			delay := if work.delay > time.hour { time.hour } else { work.delay }
			p.wait_timer(delay)
		} else {
			size = work.commit(p.write, p.on_error)
		}
		p.gate.lock()
		if work.delay == 0 {
			// A newly spawned worker may start later than its reservation.
			p.schedule.started = started
			p.schedule.finish(size)
		}
		work = p.next_batch() or {
			p.running = false
			p.idle.close()
			p.gate.unlock()
			return
		}
		p.gate.unlock()
	}
}

// stop disarms the timer and waits for an in-flight commit. The owner of
// the final write must resolve or reject the returned, uncovered waiters.
// Call outside the write and error callbacks. Later marks never run.
pub fn (mut p Progress) stop() []&ProgressWaiter {
	p.gate.lock()
	if !p.schedule.stopped {
		p.schedule.stop()
		p.cancel.close()
	}
	pending := p.take_pending()
	running := p.running
	idle := p.idle
	p.gate.unlock()
	if running {
		_ := <-idle or { false }
	}
	return pending
}
