module roombackup

// V port of Pi backup/uploads.ts and streamed-upload.ts, MIT.
// See docs/vroom/PI-LICENSE. A target consumes one chunk synchronously.
// Only finish can publish. A session's next begin waits for it to settle.
import hashish.internal.contracts
import rand
import sync
import time

pub const chunk_bytes = 1048576
const upload_invalid = 'invalid'
const upload_paused = 'paused'

pub struct BatchSlot {
pub:
	after   i64
	to      i64
	archive bool
	copy    string
}

pub struct BatchResult {
pub:
	kind   string
	to     i64
	device string
	head   i64
	reason string
}

pub struct BatchStart {
pub:
	upload string
	result ?BatchResult
}

// Change revision on a new grant, target, device or credential route.
// A server must resolve this from the authenticated worker's own session.
pub struct StreamAccess {
pub:
	enabled  bool
	unlocked bool
	exists   bool
	target   string
	device   string
	revision string
}

pub struct BatchRequest {
pub:
	session string
	name    string
	slot    BatchSlot
	access  StreamAccess
}

pub struct CopyDetails {
pub:
	name    string
	copy_of string @[json: 'copyOf']
	reason  string
	from    string
	at      string
}

pub type PublishGuard = fn () bool

// push consumes or copies the input before returning. publish must call
// its guard immediately before the irreversible write. cancel must tolerate
// a failed or partially completed push or publish.
pub struct BatchWriter {
pub:
	push    fn ([]u8) !                    @[required]
	publish fn (PublishGuard) !BatchResult @[required]
	cancel  fn () !                        @[required]
}

pub struct BatchOpen {
pub:
	result ?BatchResult
	writer ?BatchWriter
}

pub struct StreamTarget {
pub:
	access   fn (string) !StreamAccess    @[required]
	open     fn (BatchRequest) !BatchOpen @[required]
	describe ?fn (CopyDetails, StreamAccess, PublishGuard) !
}

struct Transfer {
	id     string
	grant  StreamAccess
	writer BatchWriter
mut:
	last_ms i64
}

@[heap]
struct SessionLane {
	token chan bool = chan bool{cap: 1}
mut:
	users   int
	current ?Transfer
}

@[heap]
struct UploadState {
	target  StreamTarget
	clock   fn () i64 @[required]
	idle_ms int
	stop    chan bool = chan bool{cap: 1}
	drained chan bool = chan bool{cap: 1}
mut:
	gate     &sync.Mutex     = sync.new_mutex()
	shutdown &sync.Mutex     = sync.new_mutex()
	work     &sync.WaitGroup = sync.new_waitgroup()
	lanes    map[string]&SessionLane
	closed   bool
	failed   bool
}

@[noinit]
pub struct Uploads {
	state &UploadState
}

fn upload_clock() i64 {
	return i64(time.sys_mono_now() / 1000000)
}

pub fn upload_service(target StreamTarget, idle_ms int) !Uploads {
	return start_uploads(target, idle_ms, upload_clock)!
}

fn start_uploads(target StreamTarget, idle_ms int, clock fn () i64) !Uploads {
	if idle_ms !in 1 .. 60001 { return error(upload_invalid) }
	all := Uploads{&UploadState{ target: target, idle_ms: idle_ms, clock: clock }}
	spawn all.watch()
	return all
}

fn valid_session(name string) bool {
	return name.len in 1 .. 129 && name.bytes().all(it.is_alnum() || it in [45, 95])
}

fn valid_copy(id string) bool {
	return id.len == 8 && id.bytes().all(it.is_digit() || it in 97 .. 103)
}

fn (all Uploads) live() bool {
	mut s := all.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return !s.closed
}

// Hold the map lock only while attaching a caller. Remote I/O on one
// session never runs under a process-wide lock.
fn (all Uploads) take(session string, wait bool) !&SessionLane {
	if !valid_session(session) { return error(upload_invalid) }
	mut s := all.state
	s.gate.lock()
	if s.closed || (session !in s.lanes && (!wait || s.lanes.len >= 1024)) {
		s.gate.unlock()
		return error(upload_invalid)
	}
	if session !in s.lanes {
		new_lane := &SessionLane{}
		new_lane.token <- true
		s.lanes[session] = new_lane
	}
	mut lane := s.lanes[session] or {
		s.gate.unlock()
		return error(upload_invalid)
	}
	if !wait && lane.users != 0 {
		s.gate.unlock()
		return error(upload_invalid)
	}
	lane.users++
	s.work.add(1)
	s.gate.unlock()
	_ := <-lane.token
	if !all.live() {
		all.leave(session, mut lane)
		return error(upload_invalid)
	}
	return lane
}

fn (all Uploads) leave(session string, mut lane SessionLane) {
	mut s := all.state
	s.gate.lock()
	lane.users--
	if lane.users == 0 && lane.current == none {
		s.lanes.delete(session)
	}
	lane.token <- true
	s.gate.unlock()
	s.work.done()
}

fn (mut lane SessionLane) discard() ! {
	if current := lane.current {
		lane.current = none
		current.writer.cancel()!
	}
}

fn (all Uploads) access(session string) !StreamAccess {
	if !all.live() { return error(upload_paused) }
	current := all.state.target.access(session)!
	match contracts.upload_permission(current.enabled, current.unlocked, current.exists,
		current.target != '', current.revision != '') {
		0 { return error(upload_paused) }
		1 { return error('gone') }
		2 { return error('no_target') }
		else {}
	}
	if current.device == '' { return error('invalid_target') }
	return current
}

pub fn (all Uploads) admission(session string) !StreamAccess {
	if !valid_session(session) { return error(upload_invalid) }
	return all.access(session)!
}

pub fn (all Uploads) allowed(session string, expected StreamAccess) bool {
	now := all.access(session) or { return false }
	return expected == now && all.live()
}

fn (all Uploads) guard(session string, expected StreamAccess) PublishGuard {
	return fn [all, session, expected] () bool {
		return all.allowed(session, expected)
	}
}

fn (r BatchResult) valid() bool {
	return match r.kind {
		'created' { true }
		'exists' { r.to >= 0 && r.device != '' }
		'not_head' { r.head >= 0 }
		'refused' { r.reason in ['content_mismatch', 'next_id_regression', 'protocol_too_old'] }
		else { false }
	}
}

pub fn (all Uploads) begin(session string, slot BatchSlot) !BatchStart {
	return all.begin_as(session, slot, none)!
}

pub fn (all Uploads) begin_as(session string, slot BatchSlot, expected ?StreamAccess) !BatchStart {
	if !contracts.backup_range(slot.after, slot.to, slot.copy == '' || valid_copy(slot.copy)) {
		return error(upload_invalid)
	}
	mut lane := all.take(session, true)!
	defer { all.leave(session, mut lane) }
	grant := all.access(session)!
	if prior := expected {
		if prior != grant { return error(upload_paused) }
	}
	lane.discard()!
	if !all.allowed(session, grant) { return error(upload_paused) }
	name := if slot.copy == '' { session } else { session + '.' + slot.copy }
	opened := all.state.target.open(BatchRequest{session, name, slot, grant})!
	if result := opened.result {
		if writer := opened.writer {
			writer.cancel()!
			return error(upload_invalid)
		}
		if !result.valid() || !all.allowed(session, grant) { return error(upload_invalid) }
		return BatchStart{ result: result }
	}
	writer := opened.writer or { return error(upload_invalid) }
	if !all.allowed(session, grant) {
		writer.cancel()!
		return error(upload_paused)
	}
	id := rand.uuid_v7()
	lane.current = Transfer{id, grant, writer, all.state.clock()}
	return BatchStart{ upload: id }
}

// An old upload ID never drops a newer transfer. Recheck target and
// session before each chunk and on acknowledgement from the target.
fn (all Uploads) taking(session string, id string, size int, mut lane SessionLane) !Transfer {
	current := lane.current or { return error(upload_invalid) }
	expired := contracts.upload_expired(current.last_ms, all.state.clock(), all.state.idle_ms)
	allowed := id == current.id && all.allowed(session, current.grant)
	match contracts.upload_action(true, id == current.id, allowed, expired, size) {
		2 { return current }
		1 {
			lane.discard()!
			if !allowed { return error(upload_paused) }
		}
		else {}
	}
	return error(upload_invalid)
}

pub fn (all Uploads) append(session string, id string, bytes []u8) ! {
	mut lane := all.take(session, true)!
	defer { all.leave(session, mut lane) }
	current := all.taking(session, id, bytes.len, mut lane)!
	current.writer.push(bytes) or {
		lane.discard()!
		return err
	}
	if !all.allowed(session, current.grant) {
		lane.discard()!
		return error(upload_paused)
	}
	lane.current = Transfer{ ...current, last_ms: all.state.clock() }
}

pub fn (all Uploads) finish(session string, id string) !BatchResult {
	mut lane := all.take(session, true)!
	defer { all.leave(session, mut lane) }
	current := all.taking(session, id, 0, mut lane)!
	// The lane token prevents a later begin, abort or drain from
	// canceling a finish that already owns the target write.
	result := current.writer.publish(all.guard(session, current.grant)) or {
		lane.discard()!
		return err
	}
	lane.current = none
	if !result.valid() || !all.allowed(session, current.grant) { return error(upload_invalid) }
	return result
}

pub fn (all Uploads) abort(session string, id string) ! {
	mut lane := all.take(session, true) or {
		// Closing the host already drains every transfer. A later socket
		// release may repeat that cleanup, but can never start new work.
		if !all.live() { return }
		return err
	}
	defer { all.leave(session, mut lane) }
	if current := lane.current {
		if current.id == id { lane.discard()! }
	}
}

pub fn (all Uploads) drain(session string) ! {
	mut lane := all.take(session, true)!
	defer { all.leave(session, mut lane) }
	lane.discard()!
}

pub fn (all Uploads) describe(session string, copy string, at string) ! {
	all.describe_as(session, copy, at, none)!
}

pub fn (all Uploads) describe_as(session string, copy string, at string, expected ?StreamAccess) ! {
	if !valid_copy(copy) || at.len !in 1 .. 129 || at.bytes().any(it < 32) {
		return error(upload_invalid)
	}
	record_copy := all.state.target.describe or { return error(upload_invalid) }
	mut lane := all.take(session, true)!
	defer { all.leave(session, mut lane) }
	grant := all.access(session)!
	if prior := expected {
		if prior != grant { return error(upload_paused) }
	}
	details := CopyDetails{session + '.' + copy, session, 'diverged', grant.device, at}
	record_copy(details, grant, all.guard(session, grant))!
}

fn (all Uploads) inspect(session string) ! {
	mut lane := all.take(session, false) or { return }
	defer { all.leave(session, mut lane) }
	if current := lane.current {
		if contracts.upload_expired(current.last_ms, all.state.clock(), all.state.idle_ms)
			|| !all.allowed(session, current.grant) {
			lane.discard()!
		}
	}
}

// Also callable by the policy host immediately after a role, target or
// lock change. Busy sessions recheck access at their own I/O boundaries.
pub fn (all Uploads) sweep() ! {
	mut s := all.state
	s.gate.lock()
	names := s.lanes.keys()
	s.gate.unlock()
	for session in names { all.inspect(session)! }
}

fn (all Uploads) watch() {
	mut s := all.state
	defer { s.drained <- true }
	ms := if s.idle_ms < 250 { s.idle_ms } else { 250 }
	for {
		select {
			_ := <-s.stop {
				return
			}
			ms * time.millisecond {
				all.sweep() or {
					s.gate.lock()
					s.failed = true
					s.gate.unlock()
				}
			}
		}
	}
}

pub fn (all Uploads) close() ! {
	mut s := all.state
	s.shutdown.lock()
	defer { s.shutdown.unlock() }
	s.gate.lock()
	if s.closed {
		s.gate.unlock()
		if s.failed { return error(upload_invalid) }
		return
	}
	s.closed = true
	s.gate.unlock()
	s.stop <- true
	_ := <-s.drained
	s.work.wait()
	for _, mut lane in s.lanes {
		lane.discard() or { s.failed = true }
	}
	s.lanes.clear()
	if s.failed { return error(upload_invalid) }
}
