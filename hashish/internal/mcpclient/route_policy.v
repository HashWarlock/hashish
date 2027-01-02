module mcpclient

// Pi MCP store.setTransport and recoverOn (MIT, docs/vroom/PI-LICENSE).
// The caller supplies one reviewed registration key. Only the authenticated
// host can delegate a file or sign-in source, and each rechecks at commit.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model

pub struct RouteChange {
pub:
	life       string
	revision   string
	route      string
	writer     string
	generation i64
}

fn (s ServerSettings) line_key() string {
	return model.sha([s.store.root, s.target.product, s.target.workspace, s.target.server].join('\x00'))
}

fn (s ServerSettings) make(alias string, key string, pending bool) !string {
	rights := s.rights()
	if rights.generation <= 0 || !rights.create || rights.source != '' { return error(refused) }
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	current := fn [s, rights, key] () bool { return s.admitted(key) && s.rights() == rights }
	op := if pending { durable.McpRouteOp.prepare } else { durable.McpRouteOp.make }
	row := s.store.step(durable.McpSelection{}, op, draft_trim(alias), key, false, current) or {
		return error(refused)
	}
	return row.life
}

// The product host can prepare a server while its product record is
// pending. Keep the returned life with that authoritative creation.
pub fn (s ServerSettings) prepare(alias string, key string) !string {
	return s.make(alias, key, true)!
}

pub fn (s ServerSettings) activate(life string) ! {
	rights := s.rights()
	if !rights.create || rights.generation <= 0 { return error(refused) }
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	row := s.store.inspect()!
	if row.life != life || row.phase != 1 { return error(refused) }
	s.store.step(row, .activate, '', '', false, fn [s, rights, row] () bool {
		return s.admitted(row.route) && s.rights() == rights
	}) or { return error(refused) }
}

pub fn (s ServerSettings) retire(life string) ! {
	rights := s.rights()
	if rights.generation <= 0 || !s.policy.delegate(s.target, 'retire') { return error(refused) }
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	row := s.store.inspect()!
	if life == '' { return error(refused) }
	if row.phase == 0 { return }
	if row.life != life { return error(refused) }
	if row.source != '' { return s.retire_source(row, rights) }
	s.store.step(row, .retire, '', '', false, fn [s, rights] () bool {
		return s.policy.delegate(s.target, 'retire') && s.rights() == rights
	}) or { return error(refused) }
	s.retire_account(row)
}

fn (s ServerSettings) writer(rights SettingsRights, kind int) bool {
	delegated := match kind {
		2 { s.policy.delegate(s.target, 'keeper') }
		3 { s.policy.delegate(s.target, 'source') }
		else { false }
	}
	return contracts.mcp_route_writer(kind, rights.editor, rights.inherited,
		rights.source != '', rights.kept, delegated)
}

pub fn (s ServerSettings) selection() !SettingsRequest {
	snap := s.snapshot()!
	if (!snap.rights.editor || snap.rights.inherited) && !s.policy.delegate(s.target, 'keeper')
		&& !s.policy.delegate(s.target, 'source') { return error(refused) }
	return s.request(snap)
}

// A source is bound to one life. A keeper is also bound to the exact
// mcp.json generation. Never provision a row from an edit.
pub fn (s ServerSettings) change(request RouteChange, cancel chan int) !string {
	rights := s.rights()
	kind := match request.writer {
		'caller' { 1 }
		'keeper' { 2 }
		'source' { 3 }
		else { return error(refused) }
	}
	if rights.generation <= 0 || !s.writer(rights, kind) { return error(refused) }
	row := s.store.inspect()!
	if row.phase in [0,1,4] || request.life == '' || request.life != row.life { return 'gone' }
	if request.revision != row.revision { return error(refused) }
	old := s.choices[row.route] or {
		if kind != 3 || row.source == '' { return error(refused) }
		ServerChoice{}
	}
	return s.change_route(SettingsSnapshot{rights, row, old}, request.route, kind, request.generation, cancel)!
}

fn (s ServerSettings) change_route(base SettingsSnapshot, key string, kind int, generation i64, cancel chan int) !string {
	id := s.line_key()
	s.policy.lines.enter(id, cancel)!
	defer { s.policy.lines.leave(id) }
	choice := s.choices[key] or { return error(refused) }
	row := s.store.inspect()!
	rights := base.rights
	if rights.generation <= 0 || rights != s.rights() || !s.writer(rights, kind) { return error(refused) }
	if row.life != base.row.life || row.phase in [0, 1, 4] { return 'gone' }
	if !s.source_writer(row, kind, key, generation) { return error(refused) }
	same := row.route == key && row.fact == key && row.phase == 3
	allowed := same || (row == base.row && s.admitted(key))
	plan := contracts.mcp_route_plan(row.phase, row.life == base.row.life, row.route == key, row.fact == key, allowed)
	if plan == 0 { return 'gone' }
	if plan == 1 { return 'unchanged' }
	if plan != 2 || cancel.closed { return error(refused) }
	// Only a move judged admissible may close a healthy server.
	marked := s.store.step(row, .mark, '', '', false, fn [s, rights, kind, key, generation, row, cancel] () bool {
		return !cancel.closed && s.writer(rights, kind) && s.source_writer(row, kind, key, generation) && s.rights() == rights
	}) or { return error(refused) }
	// Settlement is bound to the committed document, independent of the
	// caller's lifetime. Failure here never invites replay of the write.
	mut committed := marked
	defer {
		s.settle(committed) or { s.policy.pending(s.target) }
	}
	previous := base.choice.transport
	next := choice.transport
	keep := contracts.mcp_route_keep(previous.kind == 'http', next.kind == 'http', previous.url == next.url)
	committed = s.store.step(marked, .commit, '', key, keep,
		fn [s, rights, key, kind, generation, cancel, marked] () bool {
			allowed_now := s.writer(rights, kind) && s.admitted(key)
				&& s.source_writer(marked, kind, key, generation)
			file := if kind == 2 { s.policy.file(s.target) } else { i64(0) }
			return contracts.mcp_route_commit(marked.phase, !cancel.closed && s.rights() == rights, allowed_now,
				kind == 2, generation, file)
		}) or { return error(refused) }
	if !keep { s.retire_account(row) }
	return 'written'
}

fn (s ServerSettings) settle(row durable.McpSelection) ! {
	// A later recovery or a competing writer may have replaced this mark.
	// The store checks both revision and life under the writer transaction.
	s.store.step(row, .settle, '', '', false, fn () bool { return true })!
}

// Call when activating the registered server and in a pending recovery
// round. A failed settlement or an unregistered route remains closed.
pub fn (s ServerSettings) recover() !bool {
	rights := s.rights()
	if rights.generation <= 0 || !s.policy.delegate(s.target, 'recover') { return error(refused) }
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	old := s.store.inspect()!
	s.collect_accounts() or { s.policy.pending(s.target) }
	action := contracts.mcp_route_recovery(old.phase, old.route == old.fact)
	if action == 0 { return true }
	if action == 1 { return false }
	if old.route !in s.choices { return error(refused) }
	row := s.store.step(old, .mark, '', '', false, fn [s, rights] () bool {
		return s.policy.delegate(s.target, 'recover') && s.rights() == rights
	}) or { return error(refused) }
	s.settle(row) or { return error(refused) }
	return true
}
