module roomplugins

import hashish.internal.contracts

// The runtime can delay a notification but cannot supply its failure list
// or a different identity. Published reports always use the current list.
@[noinit]
pub struct DeploymentNotice {
	state   &DeploymentState
	session string
pub:
	incarnation i64
	exited      bool
}

pub fn (h PluginDeployment) start_worker(session string) !DeploymentNotice {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.activate_worker(session)!
}

// A stopped incarnation retains its slot until the exit notice is
// published. A successor for the same session can reuse that slot.
fn (s &DeploymentState) worker_slot(session string) bool {
	return session in s.terms || s.terms.len < 256
}

fn (mut s DeploymentState) activate_worker(session string) !DeploymentNotice {
	s.current()!
	if !failure_label(session) || session in s.workers || s.sequence >= 9007199254740991 || !s.worker_slot(session) {
		return error(owner_invalid)
	}
	s.sequence++
	mut worker := DeploymentHost{ kind: 'worker', session: session, incarnation: s.sequence }
	s.dispatch(mut worker, s.worker_plan, '') or {
		s.closed = true
		return error(owner_unavailable)
	}
	s.terms[session] = worker.incarnation
	s.workers[session] = worker
	s.advance()!
	return DeploymentNotice{s, session, worker.incarnation, false}
}

pub fn (h PluginDeployment) stop_worker(session string, incarnation i64) !DeploymentNotice {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	worker := s.workers[session] or { return error(owner_invalid) }
	if worker.incarnation != incarnation { return error(owner_invalid) }
	s.workers.delete(session)
	s.advance()!
	return DeploymentNotice{s, session, incarnation, true}
}

pub fn (notice DeploymentNotice) publish() ! {
	mut s := notice.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	id := notice.session
	token := if notice.exited { -notice.incarnation } else { notice.incarnation }
	if !contracts.deployment_notice(s.granted(), s.terms[id], notice.incarnation, id in s.workers, notice.exited, s.notified[id] == token) {
		return
	}
	if notice.exited {
		// A delayed ready may never have arrived. Clear only a visible entry.
		generation := s.notified[id]
		if generation > 0 { s.faults.worker(id, 'exited', generation, [])! }
	} else {
		worker := s.workers[id] or { return error(owner_invalid) }
		s.faults.worker(id, 'ready', notice.incarnation, worker.failed)!
	}
	if notice.exited {
		s.terms.delete(id)
		s.notified.delete(id)
	} else {
		s.notified[id] = token
	}
	s.advance()!
}

pub fn (h PluginDeployment) start_web() ! {
	mut s := h.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.current()!
	if s.faults.started { return }
	s.boot_web() or {
		s.closed = true
		return error(owner_unavailable)
	}
	s.advance()!
}
