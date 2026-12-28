module roomcoding

import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomenv
import hashish.internal.roomfs
import json2
import time

const unavailable = 'Coding workspace unavailable'

// Keep this boundary native. A prompt cannot select a mount, set
// authorization, provide credentials or submit executable code.
pub struct Host {
pub:
	selection roomenv.Selection
	version   int
	models    []string
	inherited Defaults
	authorize fn (Check) Grant                   @[required]
	machine   fn (roomenv.Request) roomenv.Grant @[required]
	generate  fn (Address, json2.Any) !json2.Any @[required]
}

pub struct Defaults {
pub:
	folder     string
	model      string
	shared     bool
	opens_with string
}

pub struct Project {
pub:
	name            string
	private_project bool
	defaults        Defaults
	revision        int
}

pub struct Create {
pub:
	name            string
	folder          string
	model           string
	private_project bool
}

pub struct Address {
pub:
	project  string
	session  string
	machine  string
	defaults Defaults
}

pub struct Check {
pub:
	principal string
	product   string
	room      string
	address   Address
	action    string
	target    string
}

pub struct Grant {
pub:
	member     bool
	live       bool
	approved   bool
	edit       bool
	admin      bool
	make       bool
	share      bool
	generation i64
	expires_ms i64
}

// The start screen can resolve role, location and provider data at
// different times. Never use the previous location during a refresh.
pub struct Readiness {
pub:
	workspace string
	make      bool
	present   bool
	known     bool
	offered   bool
	defaults  string
	models    string
}

pub fn (v Readiness) state() string {
	if v.workspace !in ['ready', 'loading', 'failed', 'unavailable']
		|| v.defaults !in ['ready', 'loading', 'failed']
		|| v.models !in ['ready', 'loading', 'failed', 'unavailable'] {
		return 'error'
	}
	code := contracts.coding_screen(v.workspace == 'unavailable', v.workspace == 'failed',
		v.workspace == 'loading', v.make, v.present, v.known, v.offered, v.defaults == 'failed',
		v.models in ['failed', 'unavailable'], v.defaults == 'loading', v.models == 'loading')
	return ['role', 'error', 'waiting', 'ready'][code]
}

struct Binding {
	host     Host
	id       string
	manifest string
	issued   i64
	initial  Grant
}

fn label(text string) bool {
	return text.len in 1 .. 129 && text.bytes().all(it.is_alnum() || it in [45, 46, 58, 95])
}

fn title(text string) bool {
	return text.len in 1 .. 129 && utf8.validate_str(text) && text.trim_space() == text
		&& !text.bytes().any(it < 32 || it == 127)
}

fn (h Host) grant(a Address, action string, target string) Grant {
	s := h.selection
	return h.authorize(Check{s.principal, s.product, s.room, a, action, target})
}

fn bind(h Host, id string) !Binding {
	s := h.selection
	if !model.valid_principal(s.principal) || !roomfs.valid_room(s.room) || !roomfs.valid_product(s.product)
		|| !model.plan_id(s.machine) || !label(id) || h.version <= 0 || h.models.len > 32 {
		return error(unavailable)
	}
	mut seen := map[string]bool{}
	for m in h.models {
		if !label(m) || m in seen { return error(unavailable) }
		seen[m] = true
	}
	// No process capabilities are needed for the two read-only tools.
	selection := roomenv.Selection{ ...s, programs: map[string]string{}, shell: '', variables: map[string]string{} }
	host := Host{ ...h, selection: selection, models: h.models.clone() }
	manifest := model.sha(json2.encode([s.principal, s.product, s.room, s.machine, id, h.version.str()]))
	grant := host.grant(Address{ project: id, machine: s.machine }, 'open', id)
	b := Binding{host, id, manifest, time.now().unix_milli(), grant}
	if !b.permitted(grant, 'open', false) { return error(unavailable) }
	return b
}

fn (b Binding) permitted(g Grant, op string, private_project bool) bool {
	active := contracts.coding_access(g.member, g.live, g.approved, g.edit, g.admin,
		op in ['create', 'edit'], op == 'create' && private_project, g.make, op == 'start')
	return contracts.coding_lease(active, b.initial.generation, g.generation, b.issued,
		time.now().unix_milli(), b.initial.expires_ms, g.expires_ms)
}

fn (b Binding) ok(a Address, action string, target string) bool {
	return b.permitted(b.host.grant(a, action, target), action, false)
}

fn (b Binding) address(session string, settings Defaults) Address {
	return Address{b.id, session, b.host.selection.machine, settings}
}

fn (b Binding) environment(settings Defaults) !roomenv.Environment {
	selection := roomenv.Selection{ ...b.host.selection, folder: settings.folder }
	return roomenv.select_machine(selection, b.host.machine) or { return error(unavailable) }
}

fn (b Binding) place(settings Defaults) !(Defaults, string) {
	path := roomenv.project_folder(b.host.selection, settings.folder) or { return error(unavailable) }
	normalized := Defaults{ ...settings, folder: path }
	env := b.environment(normalized)!
	pin := env.placement() or { return error(unavailable) }
	return normalized, pin
}

fn (b Binding) offered(a Address) bool {
	return a.defaults.model == '' || (a.defaults.model in b.host.models && b.ok(a, 'model', a.defaults.model))
}

fn (b Binding) available(a Address, pin string) bool {
	if !b.offered(a) { return false }
	env := b.environment(a.defaults) or { return false }
	observed := env.placement() or { return false }
	return observed == pin
}
