module roomcoding

import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import json2
import os
import sync

const scope = 'vroom:coding:v1'

@[noinit]
pub struct Workspace {
	owner &Runner
}

struct Runner {
	binding Binding
	root    string
	key     string
mut:
	gate    &sync.Mutex     = sync.new_mutex()
	drained &sync.WaitGroup = sync.new_waitgroup()
	lease   chord.WorkerLock
	state   State
	busy    map[string]bool
	closing bool
	closed  bool
}

fn (b Binding) check(s Conversation, action string, target string) bool {
	a := s.address
	// Mutating calls and retries return session views too.
	if action != 'view' && !b.ok(a, 'view', '') { return false }
	g := b.host.grant(a, action, target)
	if !b.permitted(g, action, false) || !b.available(a, s.pin)
		|| (action == 'start' && a.defaults.shared && !g.share) {
		return false
	}
	for slot in s.files {
		if !b.ok(a, 'read_upload', slot.file.name) { return false }
	}
	if s.files.len > 0 && !b.ok(a, 'tool', 'read_upload') { return false }
	if s.reads.len > 0 {
		if !b.ok(a, 'tool', 'read') { return false }
		env := b.environment(a.defaults) or { return false }
		for path in s.reads {
			if !b.ok(a, 'read', path) || !env.can_read(path) { return false }
		}
	}
	return true
}

fn (r &Runner) active() bool {
	b := r.binding
	return !r.closing && b.ok(b.address('', Defaults{}), 'open', b.id)
}

fn (r &Runner) approved(s State, e Event) bool {
	if !r.active() { return false }
	b := r.binding
	if e.op in ['create', 'edit'] {
		a := b.address('', e.settings)
		grant := b.host.grant(a, e.op, b.id)
		if !b.permitted(grant, e.op, e.private_place) || !b.available(a, e.pin) { return false }
		if e.op == 'edit' && !b.ok(b.address('', s.project.defaults), 'project', b.id) {
			return false
		}
		if e.op == 'edit' && !b.ok(b.address('', r.state.project.defaults), 'edit', b.id) {
			return false
		}
		if !r.state.project.defaults.shared && e.settings.shared && e.op == 'edit' && !grant.share {
			return false
		}
		return true
	}
	session := s.get(e.session) or { return false }
	if !b.check(session, e.op, e.name) { return false }
	if session.placed && e.op in ['start', 'upload', 'resume'] && !b.ok(session.address, 'send', '') {
		return false
	}
	if e.op == 'step' {
		if !b.ok(session.address, 'tool', 'read') { return false }
		if session.files.len > 0 && !b.ok(session.address, 'tool', 'read_upload') { return false }
	}
	return true
}

// Every Chord write repeats authorization after acquiring the SQLite
// writer lock. Reject concurrent or uncertain writes until a fresh open.
fn (mut r Runner) publish(e Event) ! {
	if !r.active() { return error(unavailable) }
	text := json2.encode(e)
	if text.len > 131072 { return error(unavailable) }
	fingerprint := model.sha(text)
	if e.request != '' {
		prior := r.state.receipts[e.request] or { '' }
		match contracts.coding_retry(e.request in r.state.receipts, prior == e.intent(),
			r.active(), r.state.revision < 4096) {
			0 { return error(unavailable) }
			1 {
				if !r.approved(r.state, e) { return error(unavailable) }
				return
			}
			else {}
		}
	}
	next := r.state.reduce(r.binding, e) or { return error(unavailable) }
	if !r.approved(next, e) { return error(unavailable) }
	owner := r
	saved := chord.commit_checked(r.root, scope, r.key, r.state.revision, next.revision.str(), fingerprint,
		{
			'event': json2.Any(text)
		}, [], fn [owner, next, e] () ! {
			if !owner.approved(next, e) { return error(unavailable) }
		}) or {
		r.closing = true
		r.release()
		return error(unavailable)
	}
	if saved.duplicate || saved.revision != next.revision {
		r.closing = true
		r.release()
		return error(unavailable)
	}
	r.state = next
}

fn (mut r Runner) restore(create bool) ! {
	mut view := chord.read_view(r.root)!
	defer { view.close() }
	for {
		page := view.watch(scope, r.key, r.state.revision, 32)!
		if page.len == 0 { break }
		if create { return error(unavailable) }
		for row in page {
			if row.put.len != 1 || row.remove.len > 0 { return error(unavailable) }
			text := model.str_field(row.put, 'event')
			if text.len > 131072 { return error(unavailable) }
			e := json2.decode[Event](text)!
			prior := view.lookup(scope, r.key, row.revision.str(), model.sha(text))!
			if !contracts.coding_replay(r.state.revision, row.revision, prior.duplicate
				&& prior.revision == row.revision, e.op == 'create', text == json2.encode(e)) {
				return error(unavailable)
			}
			r.state = r.state.reduce(r.binding, e)!
		}
	}
	if !create && (r.state.revision == 0 || !r.active()) { return error(unavailable) }
}

fn (mut r Runner) initialize(create ?Create) ! {
	if input := create {
		r.restore(true)!
		b := r.binding
		base := b.host.inherited
		settings, pin := b.place(Defaults{
			...base
			folder: input.folder
			model:  if input.model == '' { base.model } else { input.model }
		})!
		r.publish(Event{
			op:            'create'
			settings:      settings
			pin:           pin
			name:          input.name
			private_place: input.private_project
			data:          b.manifest
		})!
	} else {
		r.restore(false)!
	}
}

// Keep the private journal outside the machine root, even if a
// project grants a model permission to read all its source files.
fn overlap(parent string, child string) bool {
	left := parent.trim_right('/\\').to_lower()
	right := child.trim_right('/\\').to_lower()
	return left == right || right.starts_with(left + os.path_separator)
}

// Projects belong to a product, room and principal. The host resolves
// effective sharing permissions. This private store has one local writer.
pub fn open(root string, id string, host Host, create ?Create) !Workspace {
	if root == '' || root.contains_u8(0) || !os.is_dir(root) || os.is_link(root) {
		return error(unavailable)
	}
	base := os.real_path(root)
	$if !windows {
		info := os.lstat(base) or { return error(unavailable) }
		if info.mode & 0o077 != 0 { return error(unavailable) }
	}
	mount := os.real_path(host.selection.root)
	storage := os.join_path(base, '.hashstack')
	if !os.is_abs_path(host.selection.root) || mount == '' || !os.is_dir(mount)
		|| overlap(storage, mount) || overlap(mount, storage) {
		return error(unavailable)
	}
	b := bind(host, id)!
	key := model.sha(json2.encode([host.selection.product, host.selection.room,
		host.selection.principal, id]))
	lease := chord.lock_worker(base, 'coding', key, 'workspace', 'local') or { return error(unavailable) }
	mut r := &Runner{ binding: b, root: base, key: key, lease: lease }
	r.drained.add(1)
	p := Workspace{r}
	r.initialize(create) or {
		p.close()
		return error(unavailable)
	}
	return p
}

fn (mut r Runner) release() {
	if r.closing && !r.closed && r.busy.len == 0 {
		r.closed = true
		r.lease.release()
		r.drained.done()
	}
}

pub fn (p Workspace) request_close() {
	mut r := p.owner
	r.gate.lock()
	defer { r.gate.unlock() }
	r.closing = true
	r.release()
}

pub fn (p Workspace) close() {
	p.request_close()
	p.owner.drained.wait()
}
