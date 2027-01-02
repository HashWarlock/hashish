module roomsearch

// The authenticated host owns one event loop and derives the caller's
// kind, principal digest and worker session. Never decode them from a query.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import hashish.internal.roomfs
import os
import rand

pub struct SearchIdentity {
pub:
	principal string
	kind      string
	session   string
}

pub struct SearchAccess {
pub:
	allowed               bool
	title                 string
	path                  []string
	archived              bool
	main                  bool
	named                 bool
	conversation_archived bool
}

struct WorkerBinding {
	identity SearchIdentity
	key      HistoryKey
	feed     durable.ConversationFeed
}

@[heap]
struct SearchState {
	index  HistoryIndex
	access fn (string, string, string, i64, string) SearchAccess @[required]
mut:
	scheduler ?RetryScheduler
	timer     string
	woke      bool
	pending   map[string]bool
	pages     u64
	attempts  u64
	failures  u64
	retries   u64
	workers   map[string]WorkerBinding
	dirty     map[string]bool
	busy      bool
	closed    bool
}

@[noinit]
pub struct SessionSearch {
	state &SearchState
}

@[noinit]
pub struct HistoryWorker {
	server SessionSearch
	token  string
}

// The caller chooses a private Durable root and a product. A running
// reload checks the existing index and cannot create a replacement.
pub fn open_sessions(root string, product string, phase string, access fn (string, string, string, i64, string) SearchAccess) !SessionSearch {
	if phase !in ['startup', 'running'] || !roomfs.valid_product(product) || root == '' || root.contains('\x00') {
		return error(search_error)
	}
	base := os.abs_path(root)
	if !os.is_dir(base) || os.is_link(base) { return error(search_error) }
	$if !windows {
		stat := os.lstat(base) or { return error(search_error) }
		if stat.mode & 0o077 != 0 { return error(search_error) }
	}
	index := new_index(base, product, phase == 'startup') or { return error(search_error) }
	return SessionSearch{&SearchState{ index: index, access: access }}
}

fn (mut s SearchState) detach(token string) {
	w := s.workers[token] or { return }
	s.workers.delete(token)
	s.pending.delete(token)
	if s.pending.len == 0 { s.timer = '' }
	s.dirty.delete(token)
	w.feed.detach()
}

fn (mut s SearchState) stop() {
	s.closed = true
	s.timer = ''
	for token in s.workers.keys() { s.detach(token) }
}

pub fn (server SessionSearch) close() {
	mut s := server.state
	s.stop()
}

fn (mut s SearchState) enter() ! {
	if s.closed || s.busy { return error(search_error) }
	s.busy = true
}

// Coalesce notifications which arrived during a callback. Never hold a
// SQLite transaction or a Durable gate across a host authorization call.
fn (mut s SearchState) leave() {
	// Bound nested host callbacks. A callback which commits forever
	// cannot hold the source writer in an unbounded cycle.
	for _ in 0 .. 2 {
		if s.dirty.len == 0 || s.closed { break }
		s.wake_pending()
		for token in s.dirty.keys() {
			s.dirty.delete(token)
			s.sync_worker(token) or { s.detach(token) }
		}
	}
	for token in s.dirty.keys() { s.detach(token) }
	s.busy = false
	s.schedule()
}

fn (server SessionSearch) changed(token string) {
	mut s := server.state
	if s.closed || token !in s.workers { return }
	s.dirty[token] = true
	if s.busy { return }
	s.busy = true
	s.leave()
}

fn (s &SearchState) worker_access(identity SearchIdentity, key HistoryKey) !SearchAccess {
	worker := identity.kind == 'worker'
	owns := identity.session == key.session && roomfs.valid_room(key.session)
	identified := model.valid_principal(identity.principal)
	if s.closed || !contracts.history_admit(worker, identified, owns, key.room, true) {
		return error(search_error)
	}
	grant := s.access(identity.principal, s.index.product, key.session, key.room, 'history')
	if s.closed || !contracts.history_admit(worker, identified, owns, key.room, grant.allowed) {
		return error(search_error)
	}
	return grant
}

fn (s &SearchState) binding(token string) !WorkerBinding {
	w := s.workers[token] or { return error(search_error) }
	if !w.feed.active() { return error(search_error) }
	grant := s.worker_access(w.identity, w.key)!
	if !contracts.history_visible(w.feed.owned, grant.main, grant.named, grant.conversation_archived)
		|| s.closed || token !in s.workers {
		return error(search_error)
	}
	return w
}

// A broken index retires this server and all its subscriptions. An expired
// grant or a tombstone retires only the affected worker. Neither can turn
// an already acknowledged transcript append into a failed operation.
fn (mut s SearchState) sync_worker(token string) ! {
	s.pending.delete(token)
	w := s.binding(token)!
	mut held := s.index.lookup(w.key) or {
		s.stop()
		return error(search_error)
	}
	for !held.removed {
		page := w.feed.page(held.through, held.marker) or { return error(search_error) }
		s.binding(token)!
		if !page.aligned {
			tail, tag := w.feed.local_boundary()!
			cut := s.index.surviving(w.key, held, tail, tag) or {
				s.stop()
				return error(search_error)
			}
			s.binding(token)!
			held = s.index.trim(w.key, held, cut, if cut > 0 { tag } else { '' }) or {
				s.stop()
				return error(search_error)
			}
			continue
		}
		if page.entries.len == 0 { return }
		s.pages++
		last := model.field(page.entries.last().as_map(), 'id').i64()
		mut offset := 0
		for offset < page.entries.len {
			batch, next := history_batch(held, page, offset)
			s.binding(token)!
			s.attempts++
			ack := s.index.publish(w.key, batch) or {
				s.interrupted(token, held)!
				return
			}
			code := contracts.search_receipt(held.through, batch.through, ack.through, last, page.more,
				!ack.removed && ack.generation == held.generation && ack.opening == held.opening)
			if code == 0 { return error(search_error) }
			if code == 3 { return }
			held = ack
			if code == 2 { break }
			offset = next
		}
	}
	return error(search_error)
}

// Bind both interfaces to the same open source. A worker receives only
// this handle, with no session, conversation or batch fields on its queries.
pub fn (server SessionSearch) attach(identity SearchIdentity, source durable.ConversationSession, conversation i64) !HistoryWorker {
	mut s := server.state
	s.enter()!
	defer { s.leave() }
	key := HistoryKey{identity.session, conversation}
	s.worker_access(identity, key)!
	token := rand.uuid_v4()
	feed := source.follow_local(s.index.root, key.session, conversation, fn [server, token] () {
		server.changed(token)
	}) or { return error(search_error) }
	if s.closed {
		feed.detach()
		return error(search_error)
	}
	s.workers[token] = WorkerBinding{identity, key, feed}
	s.woke = true
	s.sync_worker(token) or {
		s.detach(token)
		return error(search_error)
	}
	return HistoryWorker{server, token}
}

pub fn (worker HistoryWorker) close() {
	mut s := worker.server.state
	s.detach(worker.token)
}

pub fn (worker HistoryWorker) stopped() bool {
	s := worker.server.state
	w := s.workers[worker.token] or { return true }
	return s.closed || !w.feed.active()
}

// Trusted SessionRemoved event. Archiving only changes the live grant's
// place metadata. It does not send this event or delete source records.
pub fn (server SessionSearch) removed(principal string, session string) ! {
	mut s := server.state
	s.enter()!
	defer { s.leave() }
	if !model.valid_principal(principal) || !roomfs.valid_room(session)
		|| !s.access(principal, s.index.product, session, 0, 'remove').allowed || s.closed {
		return error(search_error)
	}
	s.index.remove(session) or {
		s.stop()
		return error(search_error)
	}
	for token in s.workers.keys() {
		w := s.workers[token] or { continue }
		if w.key.session == session { s.detach(token) }
	}
}
