module testing

import context
import hashish.internal.contracts
import rand
import sync

// One count per busy ID, owned by the server. Only an active watch needs
// a start counter. Replacing code and reloading a job store keep this table.
@[heap]
struct RunningCalls {
	gate &sync.Mutex = sync.new_mutex()
mut:
	stopped bool
	active  map[string]int
	watched map[string]&ObservedThing
}

@[heap]
struct ObservedThing {
mut:
	watchers int
	starts   i64
	idle     []chan bool
}

fn (mut obs ObservedThing) wake() {
	for ch in obs.idle { ch.close() }
	obs.idle.clear()
}

fn (mut book RunningCalls) stop() {
	book.gate.lock()
	defer { book.gate.unlock() }
	book.stopped = true
	for _, mut obs in book.watched { obs.wake() }
	book.watched.clear()
	book.active.clear()
}

fn (book &RunningCalls) accepts(id string) bool {
	if obs := book.watched[id] {
		return contracts.thing_call_enter(book.active[id], true, obs.starts)
	}
	return contracts.thing_call_enter(book.active[id], false, 0)
}

fn (mut book RunningCalls) enter(id string) {
	book.active[id]++
	if mut obs := book.watched[id] { obs.starts++ }
}

fn (mut book RunningCalls) leave(id string) {
	left := contracts.thing_call_leave(book.active[id])
	if left > 0 {
		book.active[id] = left
	} else if left == 0 {
		book.active.delete(id)
		if mut obs := book.watched[id] { obs.wake() }
	}
}

fn (mut book RunningCalls) begin(thing string, workspace string) ! {
	book.gate.lock()
	defer { book.gate.unlock() }
	if book.stopped || !thing_text(thing) || !thing_text(workspace)
		|| !book.accepts(thing) || !book.accepts(workspace) {
		return error(unavailable)
	}
	book.enter(thing)
	if thing != workspace { book.enter(workspace) }
}

fn (mut book RunningCalls) end(thing string, workspace string) {
	book.gate.lock()
	defer { book.gate.unlock() }
	if book.stopped { return }
	book.leave(thing)
	if thing != workspace { book.leave(workspace) }
}

@[noinit]
pub struct ThingCalls {
	host &Instance
}

pub fn (h Host) thing_calls() !ThingCalls {
	if !h.instance.allows_hooks('pi.things') { return error(unavailable) }
	return ThingCalls{h.instance}
}

// The closure carries the method's arguments and context. Its reply or
// error reaches the trusted test caller. Both paths release both counts.
pub fn (calls ThingCalls) run(thing string, workspace string, call fn () !string) !string {
	if !calls.host.allows_hooks('pi.things') { return error(unavailable) }
	mut book := calls.host.thing_activity
	book.begin(thing, workspace)!
	defer { book.end(thing, workspace) }
	response := call()!
	if !calls.host.allows_hooks('pi.things') { return error(unavailable) }
	return response
}

pub fn (calls ThingCalls) size() !int {
	book := calls.host.thing_activity
	book.gate.lock()
	defer { book.gate.unlock() }
	if book.stopped { return error(unavailable) }
	mut n := book.active.len
	for key, _ in book.watched {
		if key !in book.active { n++ }
	}
	return n
}

@[heap]
struct CallSubscription {
	id     string
	ticket string
mut:
	ended bool
}

@[noinit]
pub struct ThingWatch {
	book &RunningCalls
	sub  &CallSubscription
}

@[noinit]
pub struct ThingCallMark {
	ticket string
pub:
	running int
	starts  i64
}

fn (mut book RunningCalls) observe(id string) !ThingWatch {
	book.gate.lock()
	defer { book.gate.unlock() }
	if !thing_text(id) || book.stopped { return error(unavailable) }
	if mut obs := book.watched[id] {
		if obs.watchers == max_int { return error(unavailable) }
		obs.watchers++
	} else {
		book.watched[id] = &ObservedThing{ watchers: 1 }
	}
	return ThingWatch{book, &CallSubscription{ id: id, ticket: rand.uuid_v4() }}
}

pub fn (calls ThingCalls) watch(id string) !ThingWatch {
	if !calls.host.allows_hooks('pi.things') { return error(unavailable) }
	mut book := calls.host.thing_activity
	return book.observe(id)
}

pub fn (w ThingWatch) mark() !ThingCallMark {
	b := w.book
	b.gate.lock()
	defer { b.gate.unlock() }
	if w.sub.ended || b.stopped { return error(unavailable) }
	obs := b.watched[w.sub.id] or { return error(unavailable) }
	return ThingCallMark{w.sub.ticket, b.active[w.sub.id], obs.starts}
}

pub fn (w ThingWatch) quiet_since(mark ThingCallMark) !bool {
	now := w.mark()!
	action := contracts.thing_call_quiet(now.ticket == mark.ticket, mark.running, now.running,
		mark.starts, now.starts)
	if action == 0 { return error(unavailable) }
	return action == 1
}

pub fn (w ThingWatch) release() {
	mut b := w.book
	b.gate.lock()
	defer { b.gate.unlock() }
	mut sub := w.sub
	if sub.ended { return }
	sub.ended = true
	mut obs := b.watched[sub.id] or { return }
	obs.wake()
	obs.watchers--
	if obs.watchers == 0 { b.watched.delete(sub.id) }
}

fn (w ThingWatch) when_idle() ![]chan bool {
	b := w.book
	b.gate.lock()
	defer { b.gate.unlock() }
	if w.sub.ended || b.stopped { return error(unavailable) }
	if b.active[w.sub.id] == 0 { return []chan bool{} }
	mut obs := b.watched[w.sub.id] or { return error(unavailable) }
	if obs.idle.len == 0 { obs.idle << chan bool{} }
	return obs.idle.clone()
}

pub fn (w ThingWatch) idle(ctx context.Context) ! {
	mut current := ctx
	cancelled := current.done()
	for {
		if thing_cancelled(current) { return error(unavailable) }
		signals := w.when_idle()!
		if signals.len == 0 { return }
		signal := signals[0]
		select {
			_ := <-signal {
			}
			_ := <-cancelled {
				return error(unavailable)
			}
		}
	}
}

pub fn (calls ThingCalls) until_quiet(id string, ctx context.Context, cleanup fn () !) ! {
	w := calls.watch(id)!
	defer { w.release() }
	mut retry := false
	for {
		if retry { w.idle(ctx)! }
		sample := w.mark()!
		if !contracts.thing_call_ready(calls.host.allows_hooks('pi.things'), thing_cancelled(ctx),
			retry, sample.running) {
			if retry && sample.running > 0 && !thing_cancelled(ctx) { continue }
			return error(unavailable)
		}
		if retry {
			mut host := calls.host
			host.count('pi.things.cleanup-reruns')
		}
		cleanup()!
		if w.quiet_since(sample)! { return }
		retry = true
	}
}
