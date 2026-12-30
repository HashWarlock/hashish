module testing

import hashish.internal.contracts

fn (p &SessionPass) intact_wraps() bool {
	mut seen := map[string]bool{}
	for store in p.hooks.wraps {
		if !contracts.session_wrap_admit(store.host == p.d.host, store.owner != '',
			p.d.host.allows_hooks(store.owner), store.intact(), store.owner in seen, seen.len) {
			return false
		}
		seen[store.owner] = true
	}
	return true
}

fn (p &SessionPass) stores() []WorkerFiles {
	mut stores := [p.files]
	stores << p.hooks.wraps
	return stores
}

// Finish the full listing before deleting anything. Keep the owning
// store with each id, including when two stores hold the same session.
fn (p &SessionPass) sweep() {
	stores := p.stores()
	mut lists := [][]string{}
	for store in stores {
		list := store.stored(p.ctx) or {
			p.notify('list_failed', '')
			return
		}
		lists << list
	}
	for i, names in lists {
		store := stores[i]
		files := WorkerFiles{
			...store
			guard: fn [p] (session string) bool {
				return p.orphan(session) or { false }
			}
		}
		for id in names {
			if !p.live() { return }
			gone := p.orphan(id) or {
				p.notify('sweep_failed', id)
				continue
			}
			if !gone { continue }
			files.remove(id, p.ctx) or {
				p.notify('sweep_failed', id)
				continue
			}
			p.notify('swept', id)
		}
	}
}

// The route may follow a replacement while its listing is in flight.
// A missing or failed runner lookup is never a start authorization.
fn (p &SessionPass) mark_resolved() ! {
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	mut runners := p.d.sessions
	current := runners.pass or { return error(unavailable) }
	if current != p || !p.live() { return error(unavailable) }
	runners.resolved = true
}

fn (p &SessionPass) successor(id string, agent string) ?&SessionPass {
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	runners := p.d.sessions
	next := runners.pass or { return none }
	if next == p || p.d.registry.closed { return none }
	v := p.d.load(false) or { return none }
	row := v.session_record(id) or { return none }
	if !contracts.session_retry_route(true, next != p, runners.resolved, next.live(), row.agent == agent) {
		return none
	}
	return next
}

// Count direct and retried starts together on the selected runner.
// Recheck the durable row after acquiring a slot, including on a retry.
fn (p &SessionPass) admitted_start(session string, agent string, slot int) !bool {
	mut ctx := p.ctx
	done := ctx.done()
	select {
		p.slots <- true {
		}
		_ := <-done {
			return false
		}
	}
	defer { _ := <-p.slots }
	v := p.snapshot() or { return false }
	row := v.session_record(session) or { return false }
	if !contracts.session_resume(p.live() && row.agent == agent, v.live_place(session) && !v.session_absent,
		row.retiring, row.work.pending(), slot) {
		return false
	}
	p.hooks.start(session, p.ctx)!
	return true
}

fn (p &SessionPass) resume(session string, slot int, finished chan bool) {
	defer { finished <- true }
	v := p.snapshot() or { return }
	row := v.session_record(session) or { return }
	mut cursor := ?&SessionPass(p)
	for {
		active := cursor or { return }
		started := active.admitted_start(session, row.agent, slot) or {
			cursor = active.successor(session, row.agent)
			if cursor == none { active.notify('start_failed', session) }
			continue
		}
		if started { active.notify('started', session) }
		return
	}
}
