module testing

import hashish.internal.contracts

// Keep exclusive ownership across runner handoffs, outside the storage
// lock. A hook may read the row or call other host APIs while it runs.
fn (p &SessionPass) claim_cleanup(id string, agent string) ! {
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	mut runners := p.d.sessions
	if id in runners.busy || !p.approved() { return error(unavailable) }
	row := p.d.load(false)!.session_record(id)!
	if !row.retiring || row.agent != agent { return error(unavailable) }
	runners.busy[id] = true
}

fn (p &SessionPass) release_cleanup(id string) {
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	mut runners := p.d.sessions
	runners.busy.delete(id)
}

fn (p &SessionPass) detached(id string, agent string) bool {
	v := p.snapshot() or { return false }
	row := v.session_record(id) or { return false }
	return row.retiring && row.agent == agent && !v.known(id)
}

fn (p &SessionPass) retire(id string, agent string) ! {
	p.claim_cleanup(id, agent)!
	defer { p.release_cleanup(id) }
	// Drain outer stores first. A failure keeps the row for a complete,
	// idempotent retry. The local runner must also be stopped.
	for store in p.stores().reverse() {
		files := WorkerFiles{
			...store
			guard: fn [p, agent] (session string) bool {
				return p.approved() && p.detached(session, agent)
			}
		}
		files.remove(id, p.ctx)!
	}
	mut completed := 0
	for step in p.hooks.cleanup {
		if !contracts.session_cleanup_step(p.live(), p.detached(id, agent), true, true,
			p.d.host.allows_hooks(step.owner)) {
			return error(unavailable)
		}
		step.run(id, p.ctx)!
		completed++
	}
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	mut v := p.d.load(false)!
	row := v.session_record(id)!
	ready := contracts.session_cleanup_step(p.live(), row.retiring && !v.known(id), row.agent == agent,
		true, p.approved())
	if !contracts.session_retire_finish(ready, p.hooks.cleanup.map(it.owner) == v.config.session_cleanups,
		v.config.session_cleanups.len, completed) {
		return error(unavailable)
	}
	v.docs.delete(work_prefix + id)
	v.finishing = p
	v.validate()!
	p.d.publish(v, p.ctx)!
}

fn (p &SessionPass) clean_pass() ! {
	v := p.snapshot()!
	mut failed := false
	for key in v.docs.keys().sorted() {
		if !key.starts_with(work_prefix) { continue }
		id := key.all_after('/')
		row := v.session_record(id)!
		if !row.retiring { continue }
		if !p.live() { return error(unavailable) }
		p.retire(id, row.agent) or {
			p.notify('cleanup_failed', id)
			failed = true
			continue
		}
		p.notify('retired', id)
	}
	if failed { return error(unavailable) }
}
