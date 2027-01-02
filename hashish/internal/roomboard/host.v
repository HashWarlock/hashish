module roomboard

// Native counterpart of Pi canvas/server.ts. The trusted Things host
// resolves effective roles, visibility and grants in a single revision.
// A workspace showing a linked board and the board's home are distinct.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.roomfs
import json2
import rand

pub const kind_name = 'pi.canvas.board'
const readers = ['here', 'items', 'motion', 'point', 'read', 'readItems', 'send']
const drawers = ['add', 'change', 'draw', 'erase', 'restore', 'sketch']

pub struct Authority {
pub:
	generation   i64
	kind         string
	role         string
	visible      bool
	display_name string
	title        string
	session      string
	send         bool
	share_sender bool
}

fn (a Authority) grant(s Scope, workspace string) Grant {
	rank := ['none', 'viewer', 'participant', 'editor', 'admin'].index(a.role)
	mask := contracts.board_role(rank, s.kind == 'person', s.kind == 'agent', a.visible && a.kind == kind_name
		&& a.generation > 0 && a.display_name.len <= 1024 && utf8.validate_str(a.display_name) && !a.display_name.contains('\x00'))
	return Grant{
		generation: a.generation
		read:       mask > 0
		draw:       mask >= 3
		wipe:       mask == 15
		make:       mask >= 7 && workspace == s.room
		retire:     mask == 15 && workspace == s.room
	}
}

struct Feed {
mut:
	loaded    bool
	revision  i64
	rows      map[string]Row
	projected map[string]json2.Any
	scans     int
	commits   int
}

fn (mut f Feed) clear() {
	f.loaded = false
	f.rows.clear()
	f.projected.clear()
}

fn (mut f Feed) apply(base i64, revision i64, op int, writes []Row, removed []string) {
	if !contracts.board_follow(f.revision, base, revision, f.loaded, op == 7) {
		f.clear()
		return
	}
	if op == 5 {
		f.rows.clear()
		f.projected.clear()
	}
	for id in removed {
		f.rows.delete(id)
		f.projected.delete(id)
	}
	for row in writes {
		f.rows[row.id] = row
		f.projected.delete(row.id)
	}
	f.revision = revision
	f.commits++
}

struct Hosted {
mut:
	instance string
	ended    bool
	busy     bool
	feed     &Feed = &Feed{}
	rooms    map[string]&Place
	holders  map[string]bool
}

@[noinit]
pub struct Host {
	root    string
	address string
	resolve fn (Scope, string) Authority @[required]
	clock   fn () i64                    @[required]
	state   &Hosted
}

@[noinit]
pub struct Hold {
	host      Host
	b         Board
	workspace string
	id        string
	place     &Place
}

pub struct HostStats {
pub:
	holders     int
	snapshots   int
	incremental int
	viewers     int
}

pub fn host(root string, address Scope, resolve fn (Scope, string) Authority, clock fn () i64) !Host {
	if !address.valid() || root == '' { return error(unavailable) }
	return Host{root, address.file(), resolve, clock, &Hosted{}}
}

// One serialized owner per product/home/board incarnation. Never derive
// scope, workspace, role or principal from an untrusted method payload.
pub fn (h Host) hold(s Scope, workspace string, create bool) !Hold {
	mut state := h.state
	if state.ended || state.busy || s.file() != h.address || !roomfs.valid_room(workspace)
		|| state.holders.len >= 1024 || (workspace !in state.rooms && state.rooms.len >= 256) {
		return error(unavailable)
	}
	state.busy = true
	defer { state.busy = false }
	resolve := h.resolve
	b := open(h.root, s, create, fn [resolve, workspace] (asked Scope) Grant {
		return resolve(asked, workspace).grant(asked, workspace)
	})!
	if state.ended || (state.instance != '' && state.instance != b.instance) {
		b.close()
		return error(unavailable)
	}
	state.instance = b.instance
	if workspace !in state.rooms {
		state.rooms[workspace] = &Place{}
	}
	mut handle := b.state
	handle.feed = state.feed
	id := rand.uuid_v4()
	state.holders[id] = true
	return Hold{h, b, workspace, id, state.rooms[workspace] or { return error(unavailable) }}
}

pub fn (h Host) stats() HostStats {
	mut viewers := 0
	for _, place in h.state.rooms { viewers += place.views.len }
	return HostStats{h.state.holders.len, h.state.feed.scans, h.state.feed.commits, viewers}
}

pub fn (h Host) reload() ! {
	mut state := h.state
	if state.ended || state.busy { return error(unavailable) }
	state.feed.clear()
	for _, mut place in state.rooms { place.reset() }
}

pub fn (h Host) close() {
	mut state := h.state
	state.ended = true
	state.holders.clear()
	state.feed.clear()
	for _, mut place in state.rooms { place.reset() }
	state.rooms.clear()
}

fn (s Hold) live() bool {
	return !s.host.state.ended && s.id in s.host.state.holders && s.b.state.open
}

pub fn (s Hold) release() {
	mut state := s.host.state
	if s.id !in state.holders { return }
	state.holders.delete(s.id)
	s.b.close()
	mut place := s.place
	place.drop(s.id)
	if state.holders.len == 0 { state.feed.clear() }
}

fn (s Hold) access() !Authority {
	if !s.live() { return error(unavailable) }
	a := s.host.resolve(s.b.scope, s.workspace)
	if !a.grant(s.b.scope, s.workspace).read || !s.live() { return error(unavailable) }
	return a
}

pub fn (s Hold) members() ![]string {
	a := s.access()!
	s.b.active() or { return error(unavailable) }
	s.b.finish(0, a.generation)!
	g := a.grant(s.b.scope, s.workspace)
	mut result := readers.clone()
	if g.draw { result << drawers }
	if g.wipe { result << ['clear', 'wipe'] }
	result.sort()
	return result
}

pub fn (s Hold) read(args Read) !Page {
	if !s.live() { return error(unavailable) }
	return s.b.read(args)!
}

pub fn (s Hold) edit(action string, values []json2.Any, expected i64) !Receipt {
	if !s.live() { return error(unavailable) }
	return s.b.edit(action, values, expected)!
}

pub fn (s Hold) undo(expected i64) !Receipt {
	if !s.live() { return error(unavailable) }
	return s.b.undo(expected)!
}

pub fn (s Hold) redo(expected i64) !Receipt {
	if !s.live() { return error(unavailable) }
	return s.b.redo(expected)!
}

// Cache only validated rows. Return private maps and arrays, including the
// author and point lists, so a reader cannot change another reader's view.
fn copy_projection(value json2.Any) json2.Any {
	match value {
		map[string]json2.Any {
			mut out := map[string]json2.Any{}
			for k, child in value { out[k] = copy_projection(child) }
			return out
		}
		[]json2.Any { return value.map(copy_projection(it)) }
		else { return value }
	}
}

// Read one metadata row to catch external writers, replaced files and
// retirement. Steady-state local commits do not requery the items table.
fn (s Hold) current() !Page {
	b := s.b
	epoch := b.enter(0)!
	defer { b.leave() }
	mut db := b.connect(false, false)!
	defer { db.close() }
	meta := b.meta(db, false)!
	mut feed := s.host.state.feed
	if !feed.loaded || meta.revision != feed.revision {
		mut rows := map[string]Row{}
		for r in db.query_limited(by_z, [], 5000, 67108864)! {
			row := decode_row(r)!
			if row.z >= meta.next_z { return error(unavailable) }
			rows[row.id] = row
		}
		feed.rows = rows.move()
		feed.projected.clear()
		feed.revision = meta.revision
		feed.loaded = true
		feed.scans++
	}
	mut ordered := feed.rows.values()
	ordered.sort(a.z < b.z)
	mut items := []json2.Any{cap: ordered.len}
	for row in ordered {
		if row.id !in feed.projected { feed.projected[row.id] = row.expose()! }
		items << copy_projection(feed.projected[row.id] or { return error(unavailable) })
	}
	b.finish(0, epoch)!
	if !s.live() { return error(unavailable) }
	return Page{meta.revision, items, 0}
}

pub fn (s Hold) items() !Page {
	if !s.live() { return error(unavailable) }
	return s.current() or { return error(unavailable) }
}

fn (s Hold) events() !Relay {
	if !s.live() { return error(unavailable) }
	return Relay{s.b.root, s.b.instance, s.b.scope.file(), s.host.clock, s.place.channel}
}

pub fn (s Hold) motion(event json2.Any) !bool {
	r := s.events()!
	return r.send(s.b, event)!
}

pub fn (s Hold) poll(after i64) !Update {
	r := s.events()!
	return r.poll(s.b, after)!
}
