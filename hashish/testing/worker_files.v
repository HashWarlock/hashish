module testing

import context
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.nativefs
import os
import rand
import sync

// The fixture host supplies the two queue operations. Both callbacks
// receive a session id, never a path. The latter waits for any queued start.
pub struct WorkerStops {
pub:
	stop  fn (string) ! @[required]
	drain fn (string) ! @[required]
}

@[heap]
struct FileQueue {
	serial &sync.Mutex = sync.new_mutex()
mut:
	pending int
	tails   map[string]&FileTurn
}

@[heap]
struct FileTurn {
	done chan bool = chan bool{cap: 1}
}

struct FileOrder {
	key   string
	turn  &FileTurn
	prior ?&FileTurn
}

@[noinit]
pub struct WorkerFiles {
	host     &Instance
	stops    WorkerStops
	root     string
	identity nativefs.LocalIdentity
	// Test seams for blocking an OS operation before it returns.
	before_list ?fn ()
	after_claim ?fn () !
}

fn (s &Instance) runner_allowed() bool {
	if s.plan.tier != 3 || !s.live() { return false }
	for plugin in s.plan.plugins {
		if plugin.name != 'pi.runner' { continue }
		if check := plugin.approved { return check() }
		return true
	}
	return false
}

// Bind only the test server's private workers directory. No caller path
// or production workspace may be supplied.
pub fn (h Host) worker_files(stops WorkerStops) !WorkerFiles {
	mut s := h.instance
	s.enter()!
	defer { s.work.done() }
	if !s.runner_allowed() { return error(unavailable) }
	s.file_queue.serial.lock()
	defer { s.file_queue.serial.unlock() }
	if !s.tree.intact() { return error(unavailable) }
	root := os.join_path(s.tree.dirs.data, 'workers')
	if !os.exists(root) { os.mkdir(root, mode: 0o700) or { return error(unavailable) } }
	nativefs.check_service_dir(root) or { return error(unavailable) }
	id := nativefs.environment_directory(root) or { return error(unavailable) }
	return WorkerFiles{ host: s, stops: stops, root: root, identity: id }
}

struct FileResult {
	ok    bool
	names []string
}

fn (f WorkerFiles) intact() bool {
	if !f.host.tree.intact() { return false }
	current := nativefs.environment_directory(f.root) or { return false }
	return current == f.identity
}

fn (f WorkerFiles) entries() ![]string {
	if !f.intact() { return error(unavailable) }
	names := os.ls(f.root) or { return error(unavailable) }
	if names.len > 4096 || !f.intact() { return error(unavailable) }
	return names
}

struct FileTarget {
	exists   bool
	identity nativefs.LocalIdentity
}

fn (f WorkerFiles) target(session string) !FileTarget {
	names := f.entries()!
	// Do not follow a case-insensitive alias or a dangling link.
	if session !in names {
		if names.any(it.to_lower_ascii() == session.to_lower_ascii()) { return error(unavailable) }
		return FileTarget{}
	}
	path := os.join_path(f.root, session)
	id := nativefs.environment_directory(path) or { return error(unavailable) }
	return FileTarget{true, id}
}

fn (f WorkerFiles) list(ctx context.Context) ![]string {
	if before := f.before_list { before() }
	mut valid := []string{}
	for name in f.entries()! {
		if !chord.runner_session_name(name) { continue }
		if _ := nativefs.environment_directory(os.join_path(f.root, name)) { valid << name }
	}
	if !f.intact() || !f.host.runner_allowed() || thing_cancelled(ctx) { return error(unavailable) }
	return valid.sorted()
}

fn (f WorkerFiles) retire(session string, ctx context.Context, mut pass chord.RunnerFilePass) ! {
	target := f.target(session)!
	if thing_cancelled(ctx) || !f.host.runner_allowed() { return error(unavailable) }
	f.stops.stop(session) or { return error(unavailable) }
	if thing_cancelled(ctx) || !f.host.runner_allowed() { return error(unavailable) }
	f.stops.drain(session) or { return error(unavailable) }
	allowed := f.host.runner_allowed()
	same := target == f.target(session)!
	cancelled := fn [ctx] () bool { return thing_cancelled(ctx) }
	if !pass.claim(cancelled, allowed && f.host.live(), true, true, same) {
		return error(unavailable)
	}
	if hook := f.after_claim { hook() or { return error(unavailable) } }
	if !target.exists { return }
	// Detach the exact directory under a name no session can claim.
	// An identity mismatch never authorizes a recursive removal.
	if target != f.target(session)! { return error(unavailable) }
	staging := '.retiring-' + rand.uuid_v4()
	nativefs.move_recovery_directory(f.root, session, staging) or { return error(unavailable) }
	path := os.join_path(f.root, staging)
	id := nativefs.environment_directory(path) or { return error(unavailable) }
	if id != target.identity || !f.intact() { return error(unavailable) }
	os.rmdir_all(path) or { return error(unavailable) }
}

fn (f WorkerFiles) execute(session string, ctx context.Context, mut pass chord.RunnerFilePass) ![]string {
	if thing_cancelled(ctx) || !f.host.runner_allowed() { return error(unavailable) }
	if session == '' { return f.list(ctx)! }
	f.retire(session, ctx, mut pass)!
	return []string{}
}

fn (f WorkerFiles) perform(session string, ctx context.Context, mut pass chord.RunnerFilePass, result chan FileResult, order FileOrder) {
	mut s := f.host
	if prior := order.prior { _ := <-prior.done }
	defer {
		s.gate.lock()
		if last := s.file_queue.tails[order.key] {
			if last == order.turn { s.file_queue.tails.delete(order.key) }
		}
		s.file_queue.pending--
		s.gate.unlock()
		order.turn.done <- true
		s.work.done()
	}
	names := f.execute(session, ctx, mut pass) or {
		result <- FileResult{}
		return
	}
	result <- FileResult{true, names}
}

fn (f WorkerFiles) request(session string, ctx context.Context) ![]string {
	mut s := f.host
	mut current := ctx
	cancelled := current.done()
	allowed := s.plan.tier == 3 && s.plan.plugins.any(it.name == 'pi.runner')
	aborted := current.err() !is none
	s.gate.lock()
	if !contracts.runner_storage_enter(s.active, allowed, aborted, s.file_queue.pending) {
		s.gate.unlock()
		return error(unavailable)
	}
	// Enqueue in admission order for this session only. A slow stop must
	// not stall storage operations belonging to a different session.
	key := session.to_lower_ascii()
	mut previous := ?&FileTurn(none)
	if tail := s.file_queue.tails[key] { previous = tail }
	turn := &FileTurn{}
	s.file_queue.tails[key] = turn
	order := FileOrder{key, turn, previous}
	s.file_queue.pending++
	s.work.add(1)
	s.gate.unlock()
	mut pass := &chord.RunnerFilePass{}
	result := chan FileResult{cap: 1}
	spawn f.perform(session, ctx, mut pass, result, order)
	mut reply := FileResult{}
	select {
		done := <-result {
			reply = done
		}
		_ := <-cancelled {
			if pass.abandon() { return error(unavailable) }
			reply = <-result
		}
	}
	if !reply.ok { return error(unavailable) }
	return reply.names
}

pub fn (f WorkerFiles) stored(ctx context.Context) ![]string {
	return f.request('', ctx)!
}

pub fn (f WorkerFiles) remove(session string, ctx context.Context) ! {
	if !chord.runner_session_name(session) { return error(unavailable) }
	f.request(session, ctx)!
}
