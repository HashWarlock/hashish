module roomregistry

// A native host owns one registry per principal, product, room and kind.
// Chord orders contributors and owns the live handles. Only an opaque
// serial crosses into the Chord table, never a callback or its arguments.
import crypto.rand
import hashish.internal.chord
import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import json2
import sync
import time

const refused = 'Private Vroom registry unavailable'

pub enum Kind {
	server_runtime
	worker_runners
	worker_runner_wraps
	worker_refusals
	link_opened
	page_head_scripts
	config_files
	server_commands
	worker_runtime
	worker_busy
	page_root
	components
	page_connection
	link_base
	commands
	key_rules
	command_menu
	key_log
	thing_pages
	workspace_pages
	interface_headings
	request_views
	request_types
	person_views
	group_views
	modal_routes
	pi_settings
	page_holds
	make_elsewhere
	preference_views
	preference_sections
	profile_rows
	session_parts
	composer_parts
	page_apps
}

pub struct Owner {
pub:
	plugin      string
	object_type string
}

// The host maps references to native implementations. No code is
// evaluated here. An empty reference means absent for LinkBase/KeyLog.
pub struct Item {
pub:
	key        string
	reference  string
	replaces   bool
	signed_out bool
	count      i64
	keys       []string
	order      int
	control    Control
	app        AppOptions
}

pub struct Check {
pub:
	principal string
	product   string
	room      string
	kind      Kind
	action    string
	owner     Owner
	items     []Item
}

pub struct Grant {
pub:
	member     bool
	active     bool
	approved   bool
	generation i64
	expires_ms i64
}

pub type Authorize = fn (Check) Grant

struct Lease {
	check Check
	start i64
	grant Grant
}

struct Slot {
	id     i64
	lease  Lease
	handle chord.LiveContribution
}

@[heap]
struct Core {
	instance  string
	scope     Check
	authorize Authorize @[required]
	state     chord.LiveState
	table     chord.LiveRegistry
	signal    chord.LiveSignal
	gate      &sync.Mutex = sync.new_mutex()
mut:
	busy   bool
	closed bool
	serial i64
	slots  map[string]Slot
}

@[noinit]
pub struct Registry {
	core &Core
}

@[noinit]
pub struct Registration {
	core  &Core
	owner Owner
	id    i64
}

fn sorted_table(rows []json2.Any) !json2.Any {
	return json2.Any(rows)
}

pub fn open(principal string, product string, room string, kind Kind, authorize Authorize) !Registry {
	if !model.valid_principal(principal) || !roomfs.valid_product(product)
		|| !roomfs.valid_room(room) {
		return error(refused)
	}
	state := chord.new_live_state()
	table := state.registry('pi.' + kind.str())!
	table.serve('pi', 1, sorted_table)!
	return Registry{&Core{
		instance:  rand.bytes(16)!.hex()
		scope:     Check{ principal: principal, product: product, room: room, kind: kind, action: 'read' }
		authorize: authorize
		state:     state
		table:     table
		signal:    table.view(1)!
	}}
}

// Never hold the mutex across an authorization callback. Re-entry and
// overlapping table changes are refused. A native action runs outside
// this section so another caller can revoke it before it returns.
fn (mut c Core) enter() ! {
	c.gate.lock()
	defer { c.gate.unlock() }
	if c.busy || c.closed { return error(refused) }
	c.busy = true
}

fn (mut c Core) leave() {
	c.gate.lock()
	defer { c.gate.unlock() }
	c.busy = false
}

fn copy_items(items []Item) []Item {
	// Most registry items have no app settings. Avoid copying an empty
	// path at every grant check. Nonempty paths are always detached.
	mut out := []Item{cap: items.len}
	for item in items {
		if item.app.piece.len == 0 {
			out << Item{ ...item, keys: item.keys.clone() }
		} else {
			options := AppOptions{ ...item.app, piece: item.app.piece.clone() }
			out << Item{ ...item, keys: item.keys.clone(), app: options }
		}
	}
	return out
}

fn (c &Core) check(query Check) Grant {
	return c.authorize(Check{ ...query, items: copy_items(query.items) })
}

fn (l Lease) valid(g Grant, now i64) bool {
	return contracts.facet_grant(g.member, g.active, g.approved, l.start, now,
		l.grant.generation, g.generation, l.grant.expires_ms, g.expires_ms)
}

fn (c &Core) allowed(l Lease) bool {
	g := c.check(l.check)
	return l.valid(g, time.now().unix_milli())
}

fn (c &Core) begin(query Check) !Lease {
	start := time.now().unix_milli()
	g := c.check(query)
	l := Lease{query, start, g}
	if !l.valid(g, time.now().unix_milli()) { return error(refused) }
	return l
}

fn (o Owner) name() string {
	return o.plugin + '\x00' + o.object_type
}

fn (mut c Core) withdraw(name string, id i64) ! {
	old := c.slots[name] or { return }
	if contracts.registry_remove(old.id, id, false) {
		old.handle.remove()!
		c.slots.delete(name)
	}
}

fn (mut c Core) publish(owner Owner, requested i64, items []Item) !Registration {
	c.enter()!
	defer { c.leave() }
	kind := c.scope.kind
	if !valid_owner(owner) || !valid_items(kind, items) { return error(refused) }
	name := owner.name()
	mut current := i64(0)
	if old := c.slots[name] {
		if c.allowed(old.lease) {
			current = old.id
		} else {
			c.withdraw(name, old.id)!
		}
	}
	lease := c.begin(Check{ ...c.scope, action: 'register', owner: owner, items: prepared_items(kind, items) })!
	next := c.serial + 1
	if !contracts.facet_publish(kind in [.server_runtime, .worker_runtime], c.allowed(lease), current,
		requested, next, items.len) {
		return error(refused)
	}
	value := json2.Any(next.str())
	handle := if old := c.slots[name] {
		// A replacement is a change by the existing owner. A new
		// approval generation must obtain a new registration.
		if old.lease.grant.generation != lease.grant.generation || !c.allowed(old.lease) {
			return error(refused)
		}
		old.handle.set(value)!
		old.handle
	} else {
		c.table.contribute(owner.plugin, owner.object_type, 1, value) or { return error(refused) }
	}
	c.serial = next
	c.slots[name] = Slot{next, lease, handle}
	return Registration{c, owner, next}
}

pub fn (r Registry) register(owner Owner, items []Item) !Registration {
	mut c := r.core
	return c.publish(owner, 0, items)!
}

// A successful update rotates the ticket. Failure leaves any live
// previous declaration intact.
pub fn (t Registration) replace(items []Item) !Registration {
	mut c := t.core
	return c.publish(t.owner, t.id, items)!
}

pub fn (t Registration) remove() ! {
	mut c := t.core
	c.enter()!
	defer { c.leave() }
	c.withdraw(t.owner.name(), t.id)!
}

pub fn (r Registry) close() ! {
	mut c := r.core
	c.enter()!
	defer { c.leave() }
	c.state.close()!
	c.slots.clear()
	c.closed = true
}

// Validate every row against its real owner. A withdrawn approval
// permanently retires its ticket, including when a role is later restored.
fn (mut c Core) snapshot() !View {
	reader := c.begin(c.scope)!
	raw := c.signal.read()!
	if c.signal.failed()! || raw.as_array().len != c.slots.len { return error(refused) }
	mut rows := []Entry{}
	mut until := reader.grant.expires_ms
	for item in raw.as_array() {
		row := item.as_map()
		owner := Owner{model.str_field(row, 'plugin'), model.str_field(row, 'type')}
		name := owner.name()
		slot := c.slots[name] or { return error(refused) }
		if slot.id.str() != model.str_field(row, 'value') { return error(refused) }
		grant := c.check(slot.lease.check)
		if !slot.lease.valid(grant, time.now().unix_milli()) {
			c.withdraw(name, slot.id)!
			continue
		}
		if grant.expires_ms < until { until = grant.expires_ms }
		if slot.lease.grant.expires_ms < until { until = slot.lease.grant.expires_ms }
		for i, spec in copy_items(slot.lease.check.items) {
			rows << Entry{ instance: c.instance, owner: owner, item: spec, place: i, ticket: slot.id }
		}
	}
	view := compose(c.scope.kind, rows)!
	if !c.allowed(reader) || time.now().unix_milli() >= until { return error(refused) }
	return view
}

pub fn (r Registry) read() !View {
	mut c := r.core
	c.enter()!
	defer { c.leave() }
	return c.snapshot()!
}
