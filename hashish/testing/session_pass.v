module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import time

pub struct SessionCleanup {
pub:
	owner string
	run   fn (string, context.Context) ! @[required]
}

// Trusted callbacks. Only current and plugin approval checks run under
// the directory lock. They read the host's worker table synchronously.
// Start and cleanup must honor cancellation and tolerate another attempt.
pub struct SessionHooks {
pub:
	// An absent runner waits for a new registration. A failed lookup
	// retries on this one. Neither permits a sweep or cleanup.
	resolve ?fn (context.Context) !bool
	current fn (string) string             @[required]
	start   fn (string, context.Context) ! @[required]
	notice  fn (string, string)            @[required]
	cleanup []SessionCleanup
}

@[heap]
struct SessionRunners {
mut:
	pass ?&SessionPass
	busy map[string]bool
}

@[heap]
struct SessionPass {
	d     &PeopleDirectory
	files WorkerFiles
	hooks SessionHooks
	ctx   context.Context
	wake  chan bool = chan bool{cap: 1}
}

fn (p &SessionPass) live() bool {
	return !thing_cancelled(p.ctx) && p.d.host.runner_allowed()
		&& p.d.host.allows_hooks('pi.sessions') && p.files.intact()
}

fn (p &SessionPass) approved() bool {
	if !p.live() { return false }
	for step in p.hooks.cleanup {
		if !p.d.host.allows_hooks(step.owner) { return false }
	}
	return true
}

// Attaching or replacing a runner triggers one sweep and start pass.
// An ordinary work report never starts a second worker. Removal signals
// the retry loop independently of runner changes.
pub fn (t TestThings) serve_sessions(files WorkerFiles, hooks SessionHooks) ! {
	d := t.service.directory or { return error(unavailable) }
	if files.host != d.host || !d.config.session_agents || hooks.cleanup.map(it.owner) != d.config.session_cleanups {
		return error(unavailable)
	}
	mut bg := context.background()
	ctx, cancel := context.with_cancel(mut bg)
	p := &SessionPass{ d: d, files: files, hooks: SessionHooks{ ...hooks, cleanup: hooks.cleanup.clone() }, ctx: ctx }
	d.gate.lock()
	defer { d.gate.unlock() }
	if d.registry.closed || d.settings.head == 0 || !p.approved() {
		cancel()
		return error(unavailable)
	}
	mut host := d.host
	host.gate.lock()
	if !host.active {
		host.gate.unlock()
		cancel()
		return error(unavailable)
	}
	if stop := host.cancel_sessions { stop() }
	host.cancel_sessions = fn [cancel] () { cancel() }
	host.work.add(1)
	host.gate.unlock()
	mut runners := d.sessions
	runners.pass = p
	spawn p.run()
}

pub fn (t TestThings) unserve_sessions() ! {
	d := t.service.directory or { return error(unavailable) }
	d.gate.lock()
	defer { d.gate.unlock() }
	mut host := d.host
	host.gate.lock()
	defer { host.gate.unlock() }
	if !host.active { return error(unavailable) }
	if stop := host.cancel_sessions { stop() }
	host.cancel_sessions = none
	mut runners := d.sessions
	runners.pass = none
}

fn (p &SessionPass) signal() {
	select {
		p.wake <- true {
		}
		else {
		}
	}
}

fn (p &SessionPass) notify(kind string, id string) {
	if !thing_cancelled(p.ctx) { p.hooks.notice(kind, id) }
}

fn (p &SessionPass) run() {
	mut host := p.d.host
	defer { host.work.done() }
	mut ctx := p.ctx
	ended := ctx.done()
	mut starting := true
	mut delay := 0
	for !thing_cancelled(p.ctx) {
		mut failed := false
		if starting {
			if resolve := p.hooks.resolve {
				present := resolve(p.ctx) or {
					failed = true
					false
				}
				if !failed && !present {
					p.notify('absent', '')
					return
				}
			}
			if !failed {
				p.start_pass() or { failed = true }
			}
			if !failed {
				starting = false
				p.notify('ready', '')
			}
		}
		if !starting {
			p.clean_pass() or { failed = true }
		}
		if failed {
			if !thing_cancelled(p.ctx) { p.notify('retry', '') }
			delay = contracts.session_retry_delay(delay)
			select {
				_ := <-ended {
					return
				}
				delay * time.millisecond {
				}
			}
		} else {
			delay = 0
			select {
				_ := <-ended {
					return
				}
				_ := <-p.wake {
				}
			}
		}
	}
}

fn (p &SessionPass) snapshot() !PeopleView {
	p.d.gate.lock()
	defer { p.d.gate.unlock() }
	if !p.live() || p.d.registry.closed { return error(unavailable) }
	return p.d.load(false)!
}

// Use the full private directory, never a principal's filtered workspace
// list. Refuse case aliases on every OS. Revalidate after stop and drain.
fn (p &SessionPass) orphan(session string) !bool {
	v := p.snapshot()!
	key := session.to_lower_ascii()
	workspace := v.workspace_ids().any(it.to_lower_ascii() == key) || v.config.pi.to_lower_ascii() == key
	mut agent := false
	mut retiring := false
	if work_prefix + key in v.docs {
		row := v.session_record(key)!
		retiring = row.retiring
		agent = !retiring
	}
	return contracts.session_orphan(p.live(), chord.runner_session_name(session), true, workspace, agent, retiring)
}

fn (p &SessionPass) sweep() {
	names := p.files.stored(p.ctx) or {
		p.notify('list_failed', '')
		return
	}
	files := WorkerFiles{
		...p.files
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

fn (p &SessionPass) resume(session string, slot int, finished chan bool) {
	defer { finished <- true }
	v := p.snapshot() or { return }
	row := v.session_record(session) or { return }
	if !contracts.session_resume(p.live(), v.live_place(session) && !v.session_absent,
		row.retiring, row.work.pending(), slot) {
		return
	}
	p.hooks.start(session, p.ctx) or {
		p.notify('start_failed', session)
		return
	}
	p.notify('started', session)
}

fn (p &SessionPass) start_pass() ! {
	if !p.live() { return error(unavailable) }
	p.sweep()
	v := p.snapshot()!
	mut pending := map[string]string{}
	for key, _ in v.docs {
		if !key.starts_with(work_prefix) { continue }
		id := key.all_after('/')
		row := v.session_record(id)!
		if contracts.session_resume(true, v.live_place(id) && !v.session_absent, row.retiring, row.work.pending(), 0) {
			pending[row.agent] = id
		}
	}
	complete := chan bool{cap: 4}
	mut running := 0
	for agent in pending.keys().sorted() {
		if running == 4 {
			_ := <-complete
			running--
		}
		if !p.live() { break }
		spawn p.resume(pending[agent], running, complete)
		running++
	}
	for _ in 0 .. running { _ := <-complete }
	if !p.live() { return error(unavailable) }
}
