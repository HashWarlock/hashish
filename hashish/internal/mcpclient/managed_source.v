module mcpclient

// Pi McpSignIns and McpSignInSources (MIT, docs/vroom/PI-LICENSE).
// A provider is resolved by trusted server code, never from the editor.
// Version changes on rotation, withdrawal, sign-in, sign-out and moves.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model

pub struct SourceState {
pub:
	id         string
	maker      string
	route      string
	version    i64
	signed_in  bool
	archived   bool
}

pub fn (_ SourceState) str() string { return '[private MCP sign-in source]' }

fn source_name(name string) bool {
	return name.len in 1 .. 201 && name.bytes().all(it.is_alnum() || it in [45,46,95])
}

fn (v SourceState) owner() string {
	if !source_name(v.id) || !source_name(v.maker) || v.version <= 0 { return '' }
	return model.sha([v.id, v.maker].join('\x00'))
}

fn (s ServerSettings) source_web(key string) bool {
	choice := s.choices[key] or { return false }
	return choice.transport.kind == 'http'
}

fn (s ServerSettings) source_can_make(rights SettingsRights, provider SourceState, by string, key string) bool {
	granted := rights.generation > 0 && rights.create && !rights.inherited && !rights.kept
		&& rights.source != '' && !provider.archived
	return contracts.mcp_source_make(granted, s.policy.delegate(s.target, 'source'), provider.owner() != '',
		provider.maker == by, s.source_web(key), provider.route == key, provider.version)
}

// The maker name must come from the authenticated plugin invocation.
pub fn (s ServerSettings) provision_source(by string, alias string, key string) !string {
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	rights := s.rights()
	provider := s.policy.provider(s.target)
	if !s.source_can_make(rights, provider, by, key) { return error(refused) }
	row := s.store.make_source(draft_trim(alias), key, provider.owner(),
		fn [s, rights, provider, by, key] () bool {
			return s.admitted(key) && s.source_can_make(rights, provider, by, key)
				&& s.rights() == rights && provider == s.policy.provider(s.target)
		}) or { return error(refused) }
	return row.life
}

fn (s ServerSettings) source_writer(row durable.McpSelection, kind int, key string, generation i64) bool {
	managed := row.source != ''
	provider := if managed { s.policy.provider(s.target) } else { SourceState{} }
	return contracts.mcp_source_write(managed, kind == 3, !provider.archived && row.source == provider.owner(),
		s.source_web(key), provider.route == key, generation, provider.version)
}

fn (s ServerSettings) source_session(base SettingsSnapshot, generation i64) bool {
	provider := s.policy.provider(s.target)
	return contracts.mcp_source_session(base.row.source != '' && provider.owner() == base.row.source,
		!provider.archived && base.rights.generation > 0 && base.rights.source != '',
		base.choice.transport.kind == 'http', provider.route == base.row.route,
		provider.signed_in, provider.version, generation)
}

// Bind the completed source sign-in to the exact request, current maker,
// approved address and current generation. The user editor cannot do this.
pub fn (s ServerSettings) source_sign_in(req SettingsRequest, by string, version i64, token string) ! {
	if by == '' || token == '' || version <= 0 { return error(refused) }
	s.write_account(req, token, by, version)!
}

fn (s ServerSettings) account_allowed(base SettingsSnapshot, req SettingsRequest, by string,
	version i64, clearing bool) bool {
	if by == '' { return base.row.source == '' && s.signable(base, req) }
	provider := s.policy.provider(s.target)
	if base.row.source == '' || base.row.source != provider.owner() || provider.maker != by
		|| provider.version != version || provider.archived || !s.policy.delegate(s.target, 'source')
		|| s.request(base) != req { return false }
	allowed := if clearing { !provider.signed_in } else {
		s.source_session(base, version) && s.admitted(base.row.route)
	}
	return allowed && s.rights() == base.rights && s.policy.provider(s.target) == provider
}

// Follow on activation and on source, policy or workspace changes. A move
// never needs a live connection, even when the old address is now denied.
pub fn (s ServerSettings) follow_source(life string) !string {
	rights := s.rights()
	if rights.generation <= 0 || !s.policy.delegate(s.target, 'source') { return error(refused) }
	row := s.store.inspect()!
	if row.source == '' && row.phase != 0 { return error(refused) }
	provider := s.policy.provider(s.target)
	owner := row.source != '' && row.source == provider.owner()
	same := provider.route == row.route
	live := !provider.archived && s.writer(rights, 3)
	current := life != '' && row.life == life
	allowed := current && row.phase == 3 && live && owner && !same
		&& s.source_web(provider.route) && s.admitted(provider.route)
	if s.rights() != rights || s.policy.provider(s.target) != provider { return error(refused) }
	plan := contracts.mcp_source_plan(row.phase, current, live, owner, provider.route != '', same, allowed)
	if plan in [3,4] && !provider.signed_in {
		if s.store.account(s.target.principal, row)! !in ['', 'out'] {
			req := SettingsRequest{s.target, rights.generation, row.life, row.revision, row.route}
			s.write_account(req, '', provider.maker, provider.version)!
		}
		return 'signed-out'
	}
	if plan != 6 {
		return match plan {
			0 { 'gone' }
			1 { 'waiting' }
			2 { 'unavailable' }
			3 { 'signed-out' }
			4 { 'unchanged' }
			else { 'refused' }
		}
	}
	return s.change(RouteChange{row.life, row.revision, provider.route, 'source', provider.version}, chan int{})!
}

// Host supplies change signals, including archive restoration and policy
// relaxation. Closing the input ends the subscription. A deleted server
// has no watch left to affect the next life at its id.
pub fn (s ServerSettings) watch_source(life string, changes chan int, observe fn (string)) ! {
	for {
		state := s.follow_source(life)!
		observe(state)
		if state == 'gone' { return }
		_ := <-changes or { return }
	}
}

// The caller holds the server's line. Do not hold a database transaction
// across a provider notification. Retry uses the same idempotency key.
fn (s ServerSettings) retire_source(old durable.McpSelection, rights SettingsRights) ! {
	current := fn [s, rights] () bool {
		return s.policy.delegate(s.target, 'retire') && s.rights() == rights
	}
	row := if old.phase == 4 { old } else {
		s.store.step(old, .removing, '', '', false, current)!
	}
	if !current() { return error(refused) }
	provider := s.policy.provider(s.target)
	if provider.id != '' {
		if provider.owner() != row.source { return error(refused) }
		s.policy.gone(s.target, row.life) or { return error(refused) }
	}
	s.store.step(row, .finish, '', '', false, current)!
	s.retire_account(row)
}
