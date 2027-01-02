module roomsecrets

// Port of Pi's vault-migration.ts. See docs/vroom/PI-LICENSE.
// A single store owns both binding and handle. There is no unbound
// source row to decrypt. Interrupted writes are collected by Journal.
import crypto.subtle
import hashish.internal.contracts

// Only explicit host setup can create the first key. A missing key on a
// later open must never result in a new registration for that vault.
pub fn (h Host) initialize() !Position {
	s := h.session(h.admit('initialize', '')!)!
	defer { s.close() }
	row := s.selection_row()!
	mut id := ''
	if row.len == 0 || row[0] == 'new' {
		// Existing bindings must never be stranded by provisioning a new
		// initial key after a partial restore or a missing selection row.
		if s.rows('SELECT 1 FROM items LIMIT 1', [], 1)!.len != 0 { return refusal(denied) }
	}
	if row.len == 0 {
		id = opaque()!
		s.begin()!
		s.one("INSERT INTO selection VALUES(1,'new',?,'','','','')", [id])!
		s.publish()!
	} else if row[0] == 'new' {
		if !digest(row[1]) || row[2..].any(it != '') { return refusal(denied) }
		id = row[1]
	} else {
		state := s.selection()!
		h.backend.verify(state.primary)!
		h.check(s.grant)!
		return state.position()
	}
	state := Selection{ primary: h.backend.register(id)! }
	s.save(state)!
	return state.position()
}

pub fn (h Host) position() !Position {
	s := h.session(h.admit('position', '')!)!
	defer { s.close() }
	state := s.selection()!
	h.check(s.grant)!
	return state.position()
}

// A retry must name the same source. A lost response can never silently
// rotate a later generation. Never reprovision an already verified key.
pub fn (h Host) prepare(primary string) !Position {
	s := h.session(h.admit('prepare', '')!)!
	defer { s.close() }
	return s.prepare_target(primary)!
}

fn (s &Journal) prepare_target(primary string) !Position {
	h := s.host
	mut state := s.selection()!
	if state.stage == transferring {
		if state.other.vault != primary { return refusal(denied) }
		h.backend.verify(state.primary)!
	} else {
		if state.primary.vault != primary { return refusal(denied) }
		if state.stage == idle {
			state = state.advance(1, Registration{ vault: opaque()! }, false)!
			s.save(state)!
		}
		if state.stage == reserved {
			target := h.backend.register(state.other.vault)!
			state = state.advance(2, target, false)!
			s.save(state)!
		} else {
			h.backend.verify(state.other)!
		}
	}
	h.check(s.grant)!
	return state.position()
}

pub fn (h Host) cancel(primary string, target string) ! {
	s := h.session(h.admit('cancel', '')!)!
	defer { s.close() }
	state := s.selection()!
	if state.primary.vault != primary || (state.stage != idle && state.other.vault != target) {
		return refusal(denied)
	}
	s.save(state.advance(4, Registration{}, false)!)!
}

// All writers hold the same journal guard through publication. A put
// queued behind the switch therefore sees the new primary.
pub fn (h Host) switch_vault(primary string, target string) !Position {
	s := h.session(h.admit('switch', '')!)!
	defer { s.close() }
	return s.cutover(primary, target)!
}

fn (s &Journal) cutover(primary string, target string) !Position {
	h := s.host
	state := s.selection()!
	if state.stage == transferring && state.primary.vault == target && state.other.vault == primary {
		h.check(s.grant)!
		return state.position()
	}
	if state.primary.vault != primary || state.other.vault != target { return refusal(denied) }
	next := state.advance(3, Registration{}, false)!
	h.backend.verify(next.primary)!
	s.save(next)!
	return next.position()
}

fn (s &Journal) mark(token string) ! {
	s.one("UPDATE selection SET cursor=? WHERE id=1 AND stage='3'", [token])!
}

fn (s &Journal) transfer(state Selection, item Item) ! {
	if !s.host.bound(item.binding)! {
		if item.vault != state.primary.vault { s.discard(item)! }
		return
	}
	mut value := s.open_item(state, item)!
	defer { subtle.secure_zero(mut value) }
	step := contracts.vault_move(state.role(item.vault), true, s.host.live(s.grant))
	match step {
		1 {
			s.begin()!
			s.mark(item.binding.token)!
			s.publish()!
		}
		2 { s.write_item(item, state.primary, value, true)! }
		else { return refusal(denied) }
	}
}

// Authenticate at most one page. A committed cursor and its row are
// inseparable. A concurrent new put or replacement always uses primary.
// Releasing the guard between pages allows normal reads and replacements.
pub fn (h Host) finish_page(primary string) !bool {
	return h.page(h.admit('finish', '')!, primary)!
}

fn (h Host) page(g Grant, primary string) !bool {
	s := h.session(g)!
	defer { s.close() }
	state := s.selection()!
	if state.primary.vault != primary { return refusal(denied) }
	if state.stage == idle { return true }
	if state.stage != transferring { return refusal(failed) }
	after := s.selection_row()![5]
	rows := s.rows('SELECT token,thing,vault,slot,parts FROM items WHERE token>? ORDER BY token LIMIT 17',
		[after], 17)!
	for i, row in rows {
		if i == 16 { return false }
		s.transfer(state, item_from(row)!)!
	}
	remaining := s.rows('SELECT 1 FROM items WHERE vault<>? LIMIT 1', [primary], 1)!
	next := state.advance(5, Registration{}, remaining.len == 0)!
	s.save(next)!
	return true
}

pub fn (h Host) finish(primary string) ! {
	g := h.admit('finish', '')!
	for {
		if h.page(g, primary)! { return }
	}
}

// Owner settings. The position comes from the confirmed screen. Compare
// every field under the same guard used to commit a transition. Check
// the current key before even reserving a new primary for this action.
fn (h Host) change_selection(g Grant, at Position, action string) !Position {
	s := h.session(g)!
	defer { s.close() }
	state := s.selection()!
	step := contracts.vault_settings_action(state.stage, state.position() == at, action == 'start',
		action == 'resume', action == 'cancel')
	match step {
		-2 { return refusal('pi.secrets.vault-changed') }
		0 {
			next := state.advance(4, Registration{}, false)!
			s.save(next)!
			return next.position()
		}
		1 {
			h.backend.verify(state.primary)!
			h.check(g)!
			ready := s.prepare_target(at.primary)!
			return s.cutover(at.primary, ready.target)!
		}
		2 { return state.position() }
		else { return refusal('pi.secrets.migration-failed') }
	}
}

pub fn (h Host) change(at Position, action string) !Position {
	g := h.admit('change', '')!
	next := h.change_selection(g, at, action) or {
		if err.msg() in [denied, 'pi.secrets.vault-changed'] { return err }
		return refusal('pi.secrets.migration-failed')
	}
	if next.kind == 'idle' { return next }
	for {
		done := h.page(g, next.primary) or {
			if err.msg() == denied { return err }
			return refusal('pi.secrets.migration-failed')
		}
		if done { return Position{'idle', next.primary, '', ''} }
	}
}
