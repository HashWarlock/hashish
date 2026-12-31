module roomterminal

// Pi machine-terminals.ts Reader and MachineTerminals (MIT,
// docs/vroom/PI-LICENSE). Readers share the machine read, never a
// principal's visibility, confirmation or Chord delta base.
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import json2

@[noinit]
pub struct KeptReader {
	state &KeptSubscription
}

struct KeptSubscription {
	host      &MachineIndex
	principal string
	epoch     i64
	deadline  i64
mut:
	ended    bool
	started  bool
	busy     bool
	failures i64
	panel    KeptPanel
	before   []json2.Any
}

pub struct KeptChange {
pub:
	at     int
	remove int
	items  []KeptItem
}

pub struct KeptUpdate {
pub:
	kind    string
	next_ms i64
	view    KeptView
	// Chronological order. The grouped settings view is supplied
	// independently so a patch index never targets a grouped list.
	rows    []KeptItem
	changes []KeptChange
}

fn (m &MachineIndex) grant(principal string, closing bool) KeptGrant {
	c := m.config
	return c.authorize(KeptCheck{c.product, c.workspace, c.machine, principal, closing})
}

pub fn (h KeptHost) follow(principal string) !KeptReader {
	mut m := h.state
	if m.closed || m.busy || m.serving || !model.valid_principal(principal) || m.attached >= 32768 {
		return error(store_refused)
	}
	m.serving = true
	defer { m.serving = false }
	g := m.grant(principal, false)
	now := m.tick()!
	if m.closed || !contracts.kept_grant(g.person, g.live, g.use, g.edit, false, now, g.expires_ms, g.epoch) {
		return error(store_refused)
	}
	m.attached++
	return KeptReader{&KeptSubscription{
		host:      m
		principal: principal
		epoch:     g.epoch
		deadline:  g.expires_ms
	}}
}

pub fn (r KeptReader) detach() {
	mut sub := r.state
	if sub.ended { return }
	sub.ended = true
	sub.before = []
	sub.panel.cancel_kept()
	mut m := sub.host
	m.attached--
	if m.attached == 0 {
		m.rows = []
		m.failure = ''
		m.due = 0
	}
}

fn (r KeptReader) check(closing bool) !KeptGrant {
	s := r.state
	mut m := s.host
	if m.closed || s.ended { return error(store_refused) }
	prior := m.last
	g := m.grant(s.principal, closing)
	now := m.tick() or {
		r.detach()
		return error(store_refused)
	}
	valid := contracts.kept_grant(g.person, g.live, g.use, g.edit, false, now, g.expires_ms, g.epoch)
	if !contracts.kept_current(valid, !m.closed && !s.ended, s.epoch, g.epoch, prior, now, s.deadline) {
		r.detach()
		return error(store_refused)
	}
	if closing && !contracts.kept_grant(g.person, g.live, g.use, g.edit, true, now, g.expires_ms, g.epoch) {
		r.cancel()
		return error(store_refused)
	}
	return g
}

fn (r KeptReader) snapshot(force bool, closing bool) !KeptSnapshot {
	mut sub := r.state
	mut m := sub.host
	r.check(closing)!
	m.refresh(force) or {
		sub.panel.cancel_kept()
		r.check(closing)!
		return err
	}
	g := r.check(closing)!
	mut labels := map[string]string{}
	mut visible := []KeptProgram{cap: m.rows.len}
	for binding in m.rows {
		item := binding.row
		room := item.session
		if room != '' && !item.archived && room !in labels {
			name := m.config.name(sub.principal, room) or { return error(store_refused) }
			if !safe_label(name, 512) { return error(store_refused) }
			labels[room] = name
		}
		visible << KeptProgram{ ...item, session_name: labels[room] or { '' } }
	}
	latest := r.check(closing)!
	return KeptSnapshot{m.config.machine, sub.epoch, g.edit && latest.edit, m.config.home, visible}
}

fn (r KeptReader) begin() ! {
	mut s := r.state
	if s.busy || s.host.busy || s.host.serving || s.ended || s.host.closed {
		return error(store_refused)
	}
	s.busy = true
	mut m := s.host
	m.serving = true
}

fn (r KeptReader) leave() {
	mut s := r.state
	mut m := s.host
	m.serving = false
	s.busy = false
}

// The host schedules the next call at next_ms while a reader is held.
// On a failure, show the error and retry at the supplied machine deadline.
// A connection error never publishes an empty list.
pub fn (r KeptReader) poll(t TerminalMessages) !KeptUpdate {
	r.begin()!
	mut s := r.state
	defer { r.leave() }
	snap := r.snapshot(false, false) or {
		s.panel.cancel_kept()
		s.started = false
		s.before = []
		return err
	}
	view := s.panel.kept_view(snap, t)!
	mut items := map[string]KeptItem{}
	for item in view.items { items[item.id] = item }
	mut rows := []KeptItem{cap: view.items.len}
	mut data := []json2.Any{cap: view.items.len}
	m := s.host
	for binding in m.rows {
		item := items[binding.row.id] or { return error(store_refused) }
		rows << item
		data << json2.Any({
			'kept':    json2.Any(binding.entry.id)
			'started': json2.Any(binding.entry.started)
			'value':   json2.Any(json2.encode(item))
		})
	}
	order := chord.RowOrder{ key: ['kept'], order: ['started', 'kept'] }
	delta := order.sorted_splices(s.before, data)!
	mode := contracts.kept_update(m.failure != '', !s.started, s.failures != m.failures, delta.ops.len != 0)
	if mode < 0 { return error(store_refused) }
	mut changes := []KeptChange{}
	if mode == 2 {
		for op in delta.ops {
			parts := op.as_array()
			at := parts[2].int()
			end := at + parts[4].as_array().len
			changes << KeptChange{at, parts[3].int(), rows[at..end].clone()}
		}
	}
	if r.check(false)!.edit != snap.editable { return error(store_refused) }
	s.started = true
	s.failures = m.failures
	s.before = delta.rows
	kind := if mode == 1 {
		'replace'
	} else if mode == 2 {
		'patch'
	} else {
		'unchanged'
	}
	return KeptUpdate{kind, m.due, view, rows, changes}
}

pub fn (r KeptReader) next_read() !i64 {
	r.begin()!
	defer { r.leave() }
	r.check(false)!
	return r.state.host.due
}

pub fn (r KeptReader) ask(id string, t TerminalMessages) !KeptView {
	r.begin()!
	mut sub := r.state
	defer { r.leave() }
	sub.panel.cancel_kept()
	if !sub.started { return error(store_refused) }
	snap := r.snapshot(false, true)!
	sub.panel.ask_kept(snap, id)!
	view := sub.panel.kept_view(snap, t)!
	r.check(true)!
	return view
}

pub fn (r KeptReader) cancel() {
	mut sub := r.state
	sub.panel.cancel_kept()
}

// An uncertain machine reply keeps the existing action reservation.
// A positive close or explicit ENOENT settles it. An explicit refusal
// only releases the reservation. No lock spans a machine round trip.
fn (mut m MachineIndex) close_device(key string) int {
	reply := m.send({
		'op':    json2.Any('ptyClose')
		'scope': json2.Any(m.scope)
		'id':    json2.Any(key)
	}) or {
		return contracts.kept_outcome(false, false, false, false)
	}
	code := model.str_field(reply.body, 'code')
	return contracts.kept_outcome(true, reply.kind == 2 && reply.body.len == 0,
		reply.kind == 3 && code == 'ENOENT', reply.kind == 3 && code in ['EACCES', 'EPERM', 'ENOTSUP',
			'EINVAL', 'EIO'])
}

fn (r KeptReader) close_held(target KeptBinding, ticket string) !int {
	mut m := r.state.host
	s := m.stores[target.store]
	call := TerminalCall{ task: 'kept-close-' + ticket, kind: 'close', terminal: target.entry.tag.terminal }
	receipt := s.reserve(call)!
	if receipt.done { return 1 }
	approved := receipt.window.kept == target.entry.id && receipt.window.row.machine == m.config.machine
		&& receipt.window.row.terminal == target.entry.tag.terminal && s.current(receipt.permit)
	if !approved {
		s.settle(receipt, TerminalOutcome{ token: receipt.token, refused: true })!
		return error(store_refused)
	}
	r.check(true) or {
		s.settle(receipt, TerminalOutcome{ token: receipt.token, refused: true })!
		return error(store_refused)
	}
	result := m.close_device(target.entry.id)
	if result >= 0 {
		s.settle(receipt, TerminalOutcome{ token: receipt.token, applied: result == 1, refused: result == 0 })!
	}
	return result
}

// Consume the ticket even on an authorization failure. Refresh before
// dispatch, then invalidate the shared cache before any new observer can
// read it. A successful close triggers a new pass immediately.
pub fn (r KeptReader) confirm(ticket string) ! {
	r.begin()!
	mut sub := r.state
	defer {
		r.leave()
		sub.panel.cancel_kept()
	}
	if ticket == '' || sub.panel.request.ticket != ticket { return error(store_refused) }
	snap := r.snapshot(true, true)!
	id := sub.panel.confirm_kept(ticket, snap)!
	mut m := sub.host
	for target in m.rows {
		if target.row.id != id { continue }
		m.busy = true
		m.due = 0
		m.rows = []
		r.check(true) or {
			m.busy = false
			return error(store_refused)
		}
		result := if target.store >= 0 {
			r.close_held(target, ticket) or {
				m.busy = false
				return err
			}
		} else {
			m.close_device(target.entry.id)
		}
		m.busy = false
		r.check(true)!
		if result < 0 { return error(store_uncertain) }
		if result == 0 { return error(terminal_kill_refused) }
		m.refresh(true)!
		r.check(true)!
		return
	}
	return error(store_refused)
}

const terminal_kill_refused = 'Machine refused to close the terminal'
