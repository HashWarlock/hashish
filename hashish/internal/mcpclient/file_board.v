module mcpclient

// Pi file-board and file-report (MIT, docs/vroom/PI-LICENSE). Keep only
// the most recent report for each session. A second worker's presence
// cannot keep a departed worker's last report visible.
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import rand
import sync

pub struct FileStatus {
pub:
	kind         string = 'missing'
	machine_file bool
	project_file bool
	locked       bool
	refused      int
}

struct FileObservation {
	ticket   string
	revision string
	policy   string
	grant    i64
	source   i64
	status   FileStatus
}

fn (mut h FileHost) observed() ?FileObservation {
	h.gate.lock()
	defer { h.gate.unlock() }
	if h.closed || h.busy || h.revision == '' { return none }
	run := h.run or { return none }
	s := run.settings
	return FileObservation{h.ticket, h.revision, s.revision, s.grant, run.source, FileStatus{'known', s.machine_file, s.project_file, s.locked, run.rejected}}
}

// Reporting has no transport side effects. A missing or retired
// publication stays missing until the worker explicitly reports again.
fn (s FileSession) observation() ?FileObservation {
	mut h := s.host
	before := h.observed()?
	settings := h.policy.read() or { return none }
	source := h.generation()
	after := h.observed()?
	if !contracts.mcp_file_live(before == after, settings.revision == before.policy, before.grant,
		settings.grant, before.source, source) {
		return none
	}
	return before
}

@[noinit]
pub struct FileBoard {
	board &FileBoardState
}

@[noinit]
pub struct FileReporter {
	board   &FileBoardState
	session string
	worker  string
	key     string
	epoch   i64
	runtime FileSession
}

struct FilePublication {
	owner   FileReporter
	view    FileObservation
	version string
}

struct FileBoardState {
	product string
	access  fn (string, string, string, string) i64 @[required]
mut:
	gate    &sync.Mutex = sync.new_mutex()
	held    map[string]bool
	last    map[string]FilePublication
	version string
}

// The trusted host supplies a grant generation for the exact product,
// session, role and identity. Only an assigned worker may report. The
// host authenticates the reader as a person or server before calling read.
pub fn file_board(product string, access fn (string, string, string, string) i64) !FileBoard {
	if !roomfs.valid_product(product) { return error(refused) }
	return FileBoard{&FileBoardState{ product: product, access: access, version: rand.uuid_v4() }}
}

pub fn (b FileBoard) attach(session string, worker string, runtime FileSession) !FileReporter {
	mut board := b.board
	_, product := runtime.host.policy.scope()
	if board.product != product || !model.valid_uuid(session) || !model.valid_uuid(worker) {
		return error(refused)
	}
	epoch := board.access(product, session, 'worker', worker)
	if epoch <= 0 { return error(refused) }
	key := rand.uuid_v4()
	board.gate.lock()
	defer { board.gate.unlock() }
	if board.held.len >= 512 { return error(refused) }
	board.held[key] = true
	return FileReporter{board, session, worker, key, epoch, runtime}
}

pub fn (r FileReporter) close() {
	mut b := r.board
	b.gate.lock()
	defer { b.gate.unlock() }
	b.held.delete(r.key)
	if last := b.last[r.session] {
		if last.owner.key == r.key { b.last.delete(r.session) }
	}
}

pub fn (b FileBoard) reset() {
	mut state := b.board
	state.gate.lock()
	defer { state.gate.unlock() }
	state.last.clear()
	state.version = rand.uuid_v4()
}

fn (r FileReporter) assigned() bool {
	current := r.board.access(r.board.product, r.session, 'worker', r.worker)
	return contracts.mcp_file_role(true, true, false, current > 0, r.epoch, current)
}

pub fn (r FileReporter) report() ! {
	mut b := r.board
	b.gate.lock()
	held := b.held[r.key]
	version := b.version
	b.gate.unlock()
	if !held || !r.assigned() { return error(refused) }
	view := r.runtime.observation() or { return error(refused) }
	if !r.assigned() { return error(refused) }
	mut h := r.runtime.host
	current := h.observed() or { return error(refused) }
	b.gate.lock()
	defer { b.gate.unlock() }
	if !contracts.mcp_file_report(b.held[r.key], held, view == current, version == b.version, true) {
		return error(refused)
	}
	b.last[r.session] = FilePublication{r, view, rand.uuid_v4()}
}

pub fn (b FileBoard) read(session string, role string, identity string) !FileStatus {
	mut state := b.board
	if role !in ['server', 'person'] || !model.valid_principal(identity) || !model.valid_uuid(session) {
		return error(refused)
	}
	granted := state.access(state.product, session, role, identity)
	if granted <= 0 { return error(refused) }
	state.gate.lock()
	last := state.last[session] or {
		state.gate.unlock()
		return FileStatus{}
	}
	state.gate.unlock()
	r := last.owner
	if !r.assigned() { return FileStatus{} }
	snapshot := r.runtime.observation() or { return FileStatus{} }
	assigned := r.assigned()
	next := state.access(state.product, session, role, identity)
	if !contracts.mcp_file_role(false, false, true, false, granted, next) { return error(refused) }
	mut h := r.runtime.host
	view := h.observed() or { return FileStatus{} }
	state.gate.lock()
	defer { state.gate.unlock() }
	now := state.last[session] or { return FileStatus{} }
	if !contracts.mcp_file_report(state.held[r.key], now.owner.key == r.key, view == snapshot && view == last.view,
		now.version == last.version, assigned) {
		return FileStatus{}
	}
	return view.status
}
