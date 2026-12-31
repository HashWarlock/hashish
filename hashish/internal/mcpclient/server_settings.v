module mcpclient

// Pi ConfigurationEditor (MIT, docs/vroom/PI-LICENSE). A setting selects a
// host registration. A typed command is a lookup key, never a shell request.
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2

pub struct SettingsTarget {
pub:
	principal string
	product   string
	workspace string
	server    string
}

pub struct ServerChoice {
pub:
	peer      Peer
	transport Transport
}

pub fn (_ ServerChoice) str() string { return '[private server registration]' }

pub fn (c ServerChoice) key() !string {
	kind := c.peer.kind()!
	t := c.transport
	if t.draft().checked()! != t || (kind == 1) != (t.kind == 'http') || t.url != c.peer.url
		|| c.peer.alias != '' || c.peer.name == '' || c.peer.name.len > 128 {
		return error(refused)
	}
	return model.sha(json2.encode([c.peer.id, c.peer.worker, c.peer.worker_digest,
		c.peer.timeout_ms.str(), c.peer.allow_loopback.str(), json2.encode(t)]))
}

// The host must change generation when membership or the governing policy
// changes. Registration and Work are checked independently for each route.
pub struct SettingsRights {
pub:
	generation i64
	editor     bool
	inherited  bool
	source     string
	kept       bool
	account    bool
	create     bool
}

fn (r SettingsRights) fields() int {
	return contracts.mcp_settings_fields(r.editor, r.inherited, r.source != '', r.kept)
}

pub struct SettingsPolicy {
pub:
	rights  fn (SettingsTarget) SettingsRights @[required]
	approve fn (SettingsTarget, string) bool @[required]
	work    fn (SettingsTarget, string) bool @[required]
	// The authenticated host supplies these callbacks, never a settings form.
	lines    RouteLines
	provider fn (SettingsTarget) SourceState = fn (_ SettingsTarget) SourceState { return SourceState{} }
	gone     fn (SettingsTarget, string) ! = fn (_ SettingsTarget, _ string) ! { return error(refused) }
	delegate fn (SettingsTarget, string) bool = fn (_ SettingsTarget, _ string) bool { return false }
	file     fn (SettingsTarget) i64 = fn (_ SettingsTarget) i64 { return 0 }
	pending  fn (SettingsTarget) = fn (_ SettingsTarget) {}
}

@[noinit]
pub struct ServerSettings {
	target  SettingsTarget
	store   durable.McpSettingsStore
	choices map[string]ServerChoice
	policy  SettingsPolicy
}

pub fn (_ ServerSettings) str() string { return '[private server settings]' }

pub fn server_settings(root string, target SettingsTarget, choices []ServerChoice, policy SettingsPolicy) !ServerSettings {
	if !model.valid_principal(target.principal) || choices.len !in 1 .. 65 { return error(refused) }
	mut registry := map[string]ServerChoice{}
	for c in choices {
		key := c.key()!
		if c.peer.id != target.server || key in registry { return error(refused) }
		for _, known in registry {
			if known.transport == c.transport { return error(refused) }
		}
		registry[key] = c
	}
	store := durable.McpSettingsStore{root, target.product, target.workspace, target.server}
	return ServerSettings{target, store, registry, policy}
}

fn (s ServerSettings) admitted(key string) bool {
	choice := s.choices[key] or { return false }
	local := choice.transport.kind == 'stdio'
	approved := s.policy.approve(s.target, key)
	work := approved && local && s.policy.work(s.target, key)
	return contracts.mcp_settings_registered(1, approved, local, work)
}

fn (s ServerSettings) rights() SettingsRights {
	return s.policy.rights(s.target)
}

// Only a trusted provisioner can start a new life. Opening never creates
// a server and creation cannot replace or repair an existing row.
pub fn (s ServerSettings) provision(alias string, key string) ! {
	s.make(alias, key, false)!
}

struct SettingsSnapshot {
	rights SettingsRights
	row    durable.McpSelection
	choice ServerChoice
}

fn (s ServerSettings) snapshot() !SettingsSnapshot {
	rights := s.rights()
	if rights.generation <= 0 { return error(refused) }
	row := s.store.read()!
	if row.source != '' && rights.source == '' { return error(refused) }
	choice := s.choices[row.route] or { return error(refused) }
	if s.rights() != rights { return error(refused) }
	return SettingsSnapshot{rights, row, choice}
}

fn (s ServerSettings) active(base SettingsSnapshot) bool {
	allowed := s.admitted(base.row.route)
	now := s.snapshot() or { return false }
	admitted := contracts.mcp_route_active(now.row.phase, now.row.route == now.row.fact,
		now.rights.generation, base.rights.generation, allowed)
	return contracts.mcp_selection_current(base.rights.generation, now.rights.generation,
		base.row.life == now.row.life, base.row == now.row, admitted && base.rights == now.rights)
}

// Keep server Use and per-tool expiry checks in the existing channel.
// Recheck selection around the host callback, including on an A-B-A switch.
pub fn (s ServerSettings) connect(expiry fn (string, string, string, string, string) i64) !durable.McpCatalog {
	base := s.snapshot()!
	if !s.active(base) { return error(refused) }
	peer := Peer{...base.choice.peer, alias: base.row.alias}
	scope := s.account_scope(base) or { return error(refused) }
	return scoped_channels(s.target.principal, s.target.product, [peer], map[string]FileLogin{}, scope,
		fn [s, base, expiry, scope] (principal string, product string, server string, binding_id string, tool string) i64 {
			if !s.active(base) || (s.account_scope(base) or { return 0 }) != scope { return 0 }
			until := expiry(principal, product, server, binding_id, tool)
			if !s.active(base) || (s.account_scope(base) or { return 0 }) != scope { return 0 }
			return until
		})!
}

struct SettingsChange {
	alias bool
	route bool
	issue string
}

fn (s ServerSettings) registered(t Transport) !string {
	mut found := ''
	mut matches := 0
	for key, choice in s.choices {
		if t == choice.transport { found = key; matches++ }
	}
	if matches != 1 { return error(refused) }
	return found
}

fn (s ServerSettings) save(base SettingsSnapshot, raw string, draft TransportDraft) SettingsChange {
	conflict := SettingsChange{issue: 'conflict'}
	now := s.snapshot() or { return conflict }
	rights := base.rights
	live := now.rights == rights && now.row.life == base.row.life
	if !live || rights.fields() < 2 { return conflict }
	alias := draft_trim(raw)
	if !durable.valid_mcp_alias(alias) { return SettingsChange{issue: 'badAlias'} }
	transport := draft.checked() or { return SettingsChange{issue: err.msg()} }
	key := s.registered(transport) or { return SettingsChange{issue: 'registration'} }
	if rights.kept && key != base.row.route { return conflict }
	a := contracts.mcp_settings_field(alias != base.row.alias, alias == now.row.alias,
		base.row.alias == now.row.alias)
	b := contracts.mcp_settings_field(key != base.row.route, key == now.row.route,
		base.row.route == now.row.route)
	plan := contracts.mcp_settings_plan(rights.fields(), live, true, a, b)
	if plan < 0 { return conflict }
	mut row := now.row
	first := plan == 1 || plan == 3
	if first {
		row = s.update_alias(row, alias, rights) or { return conflict }
	}
	if plan < 2 { return SettingsChange{alias: first} }
	pending := SettingsChange{alias: first, issue: 'retry'}
	latest := s.snapshot() or { return pending }
	if !contracts.mcp_settings_second(plan, first, latest.rights == rights, latest.row == row) {
		return SettingsChange{alias: first, issue: 'conflict'}
	}
	result := s.change_route(latest, key, 1, 0, chan int{}) or { return pending }
	if result != 'written' { return pending }
	return SettingsChange{alias: first, route: true}
}

fn (s ServerSettings) update_alias(old durable.McpSelection, alias string, rights SettingsRights) !durable.McpSelection {
	id := s.line_key()
	s.policy.lines.enter(id, chan int{})!
	defer { s.policy.lines.leave(id) }
	return s.store.step(old, .alias, alias, '', false, fn [s, rights] () bool {
		return s.rights() == rights
	})!
}
