module roomfiles

import hashish.internal.contracts
import hashish.internal.nativefs
import sync

// The host keeps each selected file and supplies its reader to send.
// Cards contain progress only, never file bodies or URL credentials.
pub struct UploadCard {
pub:
	id     int
	folder string
	name   string
	size   i64
	state  string
	sent   i64
	status int
}

struct UploadJob {
	card      UploadCard
	path      string
	confirmed bool
	running   bool
	cancelled bool
}

struct PanelState {
mut:
	gate   &sync.Mutex = sync.new_mutex()
	jobs   map[int]UploadJob
	next   int = 1
	closed bool
}

@[noinit]
pub struct UploadPanel {
	hold  FileHold
	state &PanelState
}

pub fn (h FileHold) upload_panel() !UploadPanel {
	if !h.active()!.use_machine { return error(unavailable) }
	return UploadPanel{h, &PanelState{}}
}

fn (p UploadPanel) active() !Grant {
	grant := p.hold.active() or {
		p.close()
		return error(unavailable)
	}
	if !grant.use_machine {
		p.close()
		return error(unavailable)
	}
	return grant
}

pub fn (p UploadPanel) cards() ![]UploadCard {
	p.active()!
	state := p.state
	state.gate.lock()
	defer { state.gate.unlock() }
	if state.closed { return error(unavailable) }
	mut result := []UploadCard{}
	for _, job in state.jobs {
		if !job.cancelled { result << job.card }
	}
	return result
}

// A snapshot of the directory entry is enough to ask. Never follow the
// final name to decide that a dangling link is a free destination.
fn (p UploadPanel) exists(path string) !bool {
	h := p.hold
	machine := h.request.machine
	lease := h.server.workspace.acquire(machine, path, 'upload')!
	if !lease.grant.use_machine { return error(unavailable) }
	root := h.server.workspace.scope.mounts[machine] or { return error(unavailable) }
	names := parts(path)!
	at := nativefs.locate_under(root, names)!
	if at.count < names.len - 1 || !h.server.allowed(Access{ reader: h.reader, lease: lease }) {
		return error(unavailable)
	}
	return at.kind != 'missing'
}

fn (q PanelState) busy(path string, except int) bool {
	for id, job in q.jobs {
		if id != except && job.path == path && (job.card.state == 'sending' || (job.card.state == 'checking' && job.confirmed)) {
			return true
		}
	}
	return false
}

fn (mut q PanelState) choose(job UploadJob, exists bool, approved bool, grant Grant) ! {
	if q.closed { return error(unavailable) }
	id := job.card.id
	choice := contracts.upload_choice(!q.closed, grant.use_machine, exists, q.busy(job.path, id), approved, grant.replace_files)
	state := match choice {
		1 { 'asking' }
		2 { 'checking' }
		3 { 'sending' }
		else { return error(unavailable) }
	}
	q.jobs[id] = UploadJob{
		card:      UploadCard{ ...job.card, state: state, sent: 0, status: 0 }
		path:      job.path
		confirmed: approved
	}
}

// Pick and drop use the same action. Queue only a bounded number of
// visible cards and never reuse an ID within the panel.
pub fn (p UploadPanel) pick(parent string, name string, size i64) !int {
	id := p.enqueue(parent, name, size)!
	p.check(id) or {
		p.cancel(id)
		return error(unavailable)
	}
	return id
}

// A UI can enqueue first to display a cancellable card during a slow
// name check. A late check result cannot resurrect a cancelled ID.
pub fn (p UploadPanel) enqueue(parent string, name string, size i64) !int {
	if !component(name) || !clean(name) || size < 0 || contracts.upload_length(size) != 200 {
		return error(unavailable)
	}
	p.active()!
	dir := p.hold.folder(parent)!
	path := dir.trim_right('/') + '/' + name
	parts(path)!
	p.active()!
	mut q := p.state
	q.gate.lock()
	defer { q.gate.unlock() }
	if q.closed || q.jobs.len >= 64 || q.next == 2147483647 { return error(unavailable) }
	id := q.next
	q.next++
	q.jobs[id] = UploadJob{ path: path, card: UploadCard{ id: id, folder: dir, name: name, size: size, state: 'checking' } }
	return id
}

pub fn (p UploadPanel) check(id int) ! {
	p.check_name(id, 'checking')!
}

pub fn (p UploadPanel) replace(id int) ! {
	grant := p.active()!
	mut q := p.state
	q.gate.lock()
	defer { q.gate.unlock() }
	job := q.jobs[id] or { return error(unavailable) }
	if job.card.state != 'asking' { return error(unavailable) }
	q.choose(job, true, true, grant)!
}

// A retry does not reuse the signed address or previous confirmation.
// Recheck outside the lock, then discard an answer if the job went away.
pub fn (p UploadPanel) retry(id int) ! {
	p.check_name(id, 'failed')!
}

fn (p UploadPanel) check_name(id int, phase string) ! {
	p.active()!
	mut q := p.state
	q.gate.lock()
	old := q.jobs[id] or {
		q.gate.unlock()
		return error(unavailable)
	}
	q.gate.unlock()
	if old.card.state != phase || old.confirmed { return error(unavailable) }
	exists := p.exists(old.path) or {
		q.gate.lock()
		defer { q.gate.unlock() }
		if id in q.jobs && q.jobs[id].card.state == phase && !q.jobs[id].confirmed {
			q.jobs[id] = UploadJob{ path: old.path, card: UploadCard{ ...old.card, state: 'failed', status: 403 } }
		}
		return error(unavailable)
	}
	grant := p.active()!
	q.gate.lock()
	defer { q.gate.unlock() }
	current := q.jobs[id] or { return error(unavailable) }
	if current.card.state != phase || current.confirmed { return error(unavailable) }
	q.choose(current, exists, false, grant)!
}

// The first confirmed replacement waits for a preceding stream to
// settle. Additional replacements stay queued in pick order.
fn (mut q PanelState) advance(path string) {
	mut next := 0
	for id, job in q.jobs {
		if job.path != path { continue }
		if job.card.state == 'sending' { return }
		if job.card.state == 'checking' && job.confirmed && next == 0 { next = id }
	}
	if next == 0 { return }
	waiting := q.jobs[next] or { return }
	q.jobs[next] = UploadJob{ ...waiting, card: UploadCard{ ...waiting.card, state: 'sending' } }
}

pub fn (p UploadPanel) cancel(id int) {
	mut q := p.state
	q.gate.lock()
	defer { q.gate.unlock() }
	job := q.jobs[id] or { return }
	if job.running {
		q.jobs[id] = UploadJob{ ...job, cancelled: true }
	} else {
		q.jobs.delete(id)
		q.advance(job.path)
	}
}

pub fn (p UploadPanel) close() {
	mut q := p.state
	q.gate.lock()
	q.closed = true
	q.jobs.clear()
	q.gate.unlock()
}

fn (p UploadPanel) progress(id int, bytes i64) bool {
	mut q := p.state
	q.gate.lock()
	defer { q.gate.unlock() }
	job := q.jobs[id] or { return false }
	sent := if bytes == -1 { job.card.sent } else { bytes }
	if !contracts.upload_continue(!q.closed, id in q.jobs, job.running, job.cancelled,
		job.card.sent, job.card.size, sent) {
		return false
	}
	if bytes >= 0 {
		q.jobs[id] = UploadJob{ ...job, card: UploadCard{ ...job.card, sent: sent } }
	}
	return true
}

fn (p UploadPanel) settle(id int, outcome UploadOutcome) UploadOutcome {
	mut q := p.state
	q.gate.lock()
	defer { q.gate.unlock() }
	job := q.jobs[id] or { return outcome }
	if outcome.committed || job.cancelled {
		q.jobs.delete(id)
	} else {
		state := if outcome.status == 409 && !job.confirmed { 'asking' } else { 'failed' }
		q.jobs[id] = UploadJob{
			path: job.path
			card: UploadCard{ ...job.card, state: state, status: outcome.status }
		}
	}
	q.advance(job.path)
	return outcome
}

// The adapter drives each ready card once. Releasing the lock before
// issuing a ticket lets callbacks close the pane or cancel another card.
pub fn (p UploadPanel) send(id int, receive fn (int) ![]u8) UploadOutcome {
	p.active() or { return upload_error(403) }
	mut q := p.state
	q.gate.lock()
	job := q.jobs[id] or {
		q.gate.unlock()
		return upload_error(409)
	}
	if q.closed || job.running || job.card.state != 'sending' {
		q.gate.unlock()
		return upload_error(409)
	}
	q.jobs[id] = UploadJob{ ...job, running: true }
	q.gate.unlock()
	h := p.hold
	url := h.server.prepare_upload(h.reader.sign_in, h.request.machine, job.path, job.confirmed, true) or {
		return p.settle(id, upload_error(if err.code() == 409 { 409 } else { 403 }))
	}
	result := h.server.put_stream(url, '', job.card.size, receive,
		cancelled: fn [p, id] () bool { return !p.progress(id, -1) }
		progress:  fn [p, id] (sent i64) { p.progress(id, sent) }
	)
	return p.settle(id, result)
}
