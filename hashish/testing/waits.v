module testing

import context
import hashish.internal.contracts
import sync

// Give each running case its own handle, including identically named siblings.
// No global current case, thread-local storage or process-wide test hooks.
pub struct CaseWaits {
	book &WaitBook @[required]
}

@[heap]
struct WaitBook {
	name string
mut:
	gate   &sync.Mutex = sync.new_mutex()
	ended  bool
	serial i64
	slots  map[i64]WaitSlot
	pages  []PageErrors
	servers []&ServerJournal
}

struct WaitSlot {
	what    fn () string            @[required]
	cancel  context.CancelCauseFunc @[required]
	pending bool
	links   []PageLink
}

pub struct CaseWait {
	book &WaitBook @[required]
	id   i64
pub:
	ctx context.Context @[required]
}

pub struct WaitReport {
pub:
	name  string
	waits []string
	diagnostics CaseDiagnostics
}

pub fn (r WaitReport) summary() string {
	if r.waits.len == 0 { return '' }
	return r.name + ': the waits it began, the last where it stopped:\n  ' + r.waits.join('\n  ')
}

// All labels are public synthetic test descriptions. They are evaluated
// outside locks and only on cancellation or failure.
pub fn new_case_waits(name string) CaseWaits {
	return CaseWaits{ book: &WaitBook{ name: name } }
}

pub fn (c CaseWaits) active() bool {
	mut b := c.book
	b.gate.lock()
	defer { b.gate.unlock() }
	return !b.ended
}

pub fn (w CaseWait) aborted() bool {
	mut ctx := w.ctx
	return ctx.err() !is none
}

pub fn (c CaseWaits) begin(what fn () string) !CaseWait {
	mut bg := context.background()
	return c.register(what, mut bg, false, false)
}

// within inherits caller cancellation and values. It sets no local timer.
pub fn (c CaseWaits) within(what string, mut parent context.Context) !CaseWait {
	return c.register(fn [what] () string { return what }, mut parent, false, false)
}

pub fn (c CaseWaits) pending(what fn () string) !CaseWait {
	mut bg := context.background()
	return c.register(what, mut bg, true, false)
}

// page_wait watches only the pages this case was using at registration.
pub fn (c CaseWaits) page_wait(where fn () string) !CaseWait {
	mut bg := context.background()
	return c.register(where, mut bg, true, true)
}

fn (c CaseWaits) register(what fn () string, mut parent context.Context, pending bool, watch bool) !CaseWait {
	ctx, cancel := context.with_cancel_cause(mut parent)
	mut b := c.book
	b.gate.lock()
	action := contracts.wait_admit(b.ended, pending, b.slots.len, b.serial)
	if action != 1 {
		b.gate.unlock()
		if action == 0 {
			cancel(none)
			return error('Vroom case wait limit reached')
		}
		if action == 3 { cancel(error(what() + ': begun after its case ended')) }
		return CaseWait{ book: b, ctx: ctx }
	}
	b.serial++
	w := CaseWait{ book: b, id: b.serial, ctx: ctx }
	mut links := []PageLink{}
	mut crashed := false
	if watch {
		for p in b.pages {
			link, prior := p.listen(w)
			links << link
			crashed = crashed || prior
		}
	}
	b.slots[w.id] = WaitSlot{what, cancel, pending, links}
	b.gate.unlock()
	if crashed { w.page_failed() }
	return w
}

// Compete with timeout and page failure for ownership of one pending slot.
// The winner alone unregisters its listeners and may publish a cancellation.
fn (w CaseWait) take() ?WaitSlot {
	mut b := w.book
	b.gate.lock()
	slot := b.slots[w.id] or {
		b.gate.unlock()
		return none
	}
	if !contracts.wait_remove(b.ended, true, slot.pending) {
		b.gate.unlock()
		return none
	}
	b.slots.delete(w.id)
	b.gate.unlock()
	for link in slot.links { link.stop() }
	return slot
}

pub fn (w CaseWait) settle() {
	w.take() or { return }
}

// end drains the case once. Normal teardown stops only pending waits.
// On timeout or teardown failure the caller receives a diagnostic in start
// order, including named waits that already answered. Nothing is logged.
pub fn (c CaseWaits) end(abort_case bool) WaitReport {
	mut b := c.book
	b.gate.lock()
	if b.ended {
		b.gate.unlock()
		return WaitReport{ name: b.name }
	}
	b.ended = true
	mut ids := b.slots.keys()
	ids.sort()
	mut slots := []WaitSlot{cap: ids.len}
	for id in ids { slots << b.slots[id] or { continue } }
	b.slots.clear()
	journals := b.servers.clone()
	pages := b.pages.clone()
	b.servers.clear()
	b.pages.clear()
	b.gate.unlock()
	mut names := []string{}
	for slot in slots {
		for link in slot.links { link.stop() }
		action := contracts.wait_end(abort_case, slot.pending)
		if action == 0 { continue }
		description := slot.what()
		slot.cancel(error(description + ': the case ended'))
		if action == 2 { names << description }
	}
	return WaitReport{b.name, names, case_diagnostics(journals,pages)}
}
