module roomgit

// Bounded FIFO for a Changes pane, following Pi VCS load.ts (MIT).
// The queue holds wakeups only. No repository or principal is cached.
import hashish.internal.contracts
import sync

@[heap]
struct PatchWait {
	ready chan bool = chan bool{cap: 1}
mut:
	joined    bool
	granted   bool
	running   bool
	finished  bool
	cancelled string
}

@[heap]
struct PatchQueue {
	limit int
mut:
	gate    sync.Mutex
	active  int
	waiting []&PatchWait
}

pub struct PatchSlots {
	state &PatchQueue @[required]
}

pub fn patch_slots(limit int) !PatchSlots {
	if contracts.pane_take(limit, 0, 0, false) != 1 { return error('Invalid patch limit') }
	return PatchSlots{state: &PatchQueue{limit: limit}}
}

pub fn (slots PatchSlots) counts() (int, int) {
	mut queue := slots.state
	queue.gate.lock()
	defer { queue.gate.unlock() }
	return queue.active, queue.waiting.len
}

// Caller holds the gate. Transfer ownership before waking a waiter,
// including when the previous request failed or lost authorization.
fn (mut queue PatchQueue) pass() {
	count := contracts.pane_release(queue.active, queue.waiting.len)
	if count < 0 { return }
	queue.active = count
	if queue.waiting.len > 0 {
		mut next := queue.waiting[0]
		queue.waiting.delete(0)
		next.granted = true
		next.ready <- true
	}
}

// A single-use request. The caller may cancel it before or during work.
// Only one permit is returned, even if cancellation crosses a handoff.
pub struct PatchRequest {
	queue  &PatchQueue @[required]
	ticket &PatchWait  @[required]
}

pub fn (slots PatchSlots) request() PatchRequest {
	return PatchRequest{slots.state, &PatchWait{}}
}

pub fn (request PatchRequest) cancel(reason string) {
	mut queue := request.queue
	mut ticket := request.ticket
	queue.gate.lock()
	defer { queue.gate.unlock() }
	if ticket.finished || ticket.cancelled != '' { return }
	ticket.cancelled = if reason.len in 1 .. 4097 { reason } else { 'Patch load cancelled' }
	// A running job keeps its permit until the underlying operation exits.
	if ticket.running || !ticket.joined { return }
	mut position := -1
	for i, pending in queue.waiting {
		if pending.ready == ticket.ready {
			position = i
			break
		}
	}
	match contracts.pane_cancel(position >= 0, ticket.granted) {
		1 {
			queue.waiting.delete(position)
			ticket.ready <- false
		}
		2 {
			ticket.granted = false
			queue.pass()
		}
		else {}
	}
}

fn (request PatchRequest) acquire() ! {
	mut queue := request.queue
	mut ticket := request.ticket
	queue.gate.lock()
	if ticket.joined {
		queue.gate.unlock()
		return error('Patch request already used')
	}
	ticket.joined = true
	action := contracts.pane_take(queue.limit, queue.active, queue.waiting.len, ticket.cancelled != '')
	if action == 0 {
		ticket.finished = true
		reason := ticket.cancelled
		queue.gate.unlock()
		return error(if reason == '' { 'Patch queue full' } else { reason })
	}
	if action == 1 {
		queue.active++
		ticket.granted = true
	} else {
		queue.waiting << ticket
		queue.gate.unlock()
		_ := <-ticket.ready
		queue.gate.lock()
		if !ticket.granted {
			ticket.finished = true
			reason := ticket.cancelled
			queue.gate.unlock()
			return error(reason)
		}
	}
	ticket.running = true
	queue.gate.unlock()
}

fn (request PatchRequest) finish() string {
	mut queue := request.queue
	mut ticket := request.ticket
	queue.gate.lock()
	defer { queue.gate.unlock() }
	ticket.finished = true
	ticket.granted = false
	ticket.running = false
	queue.pass()
	return ticket.cancelled
}

// A cancellation during the callback suppresses delivery. Neither a
// successful response nor a private error escapes a cancelled request.
pub fn (request PatchRequest) run(load fn () !Patch) !Patch {
	request.acquire()!
	answer := load() or {
		reason := request.finish()
		if reason != '' { return error(reason) }
		return err
	}
	reason := request.finish()
	if reason != '' { return error(reason) }
	return answer
}
