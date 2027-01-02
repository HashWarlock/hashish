module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import hashish.internal.roomfs
import os

const tool_denied = 'Vroom tools unavailable'
const tool_invalid = 'Invalid Vroom tool settings'
pub const coding_family = 'pi.tools.coding'
pub const context_family = 'pi.context.tools'
pub const model_family = 'pi.model-tools.tools'
pub const mail_family = 'pi.agent-to-agent.messages'
const mail_prefix = 'pi__agent_to_agent__messages__'

// The trusted host binds a principal and its agent session once. Rows are
// shared by authorized users of the same product, room, kind and thing.
pub struct ToolScope {
pub:
	principal string
	product   string
	room      string
	kind      string
	thing     string
	agent     bool
}

pub struct ToolCheck {
pub:
	scope  ToolScope
	action string
	name   string
}

pub struct ToolAccess {
pub:
	role      string
	live      bool
	approved  bool
	cancelled bool
	nearest   string
	locked    bool
	loading   bool
	// Only the authenticated main conversation may use mail tools and
	// create, update or stop delegated conversations.
	main      bool
	// A trusted host may grant a child the settings namespace separately.
	// It never grants spawn, update, stop or elevation.
	subagent_namespace bool
	// A separate, current Work grant on the server's device.
	work bool
}

pub struct ToolHost {
pub:
	authorize fn (ToolCheck) ToolAccess @[required]
	// Wait for reference loading to end or for cancellation. Never invoked
	// with a SQLite writer open. A second loading response fails closed.
	settle ?fn (ToolCheck) !
}

pub struct ToolFamily {
	root  string
	scope ToolScope
	key   string
	host  ToolHost @[required]
}

pub struct ToolLimits {
pub:
	max_lines ?int
	max_bytes ?int
}

pub struct ToolSettings {
pub:
	present      bool
	disabled     []string
	max_lines    int
	max_bytes    int
	search_limit int
}

pub struct ToolOffer {
	family ToolFamily @[required]
	epoch  int
	names  []string
pub:
	settings ToolSettings
	manage   bool
}

// Bind an in-flight call to this principal and incarnation across restarts.
// The private manifest never contains the raw product or actor.
pub fn (o ToolOffer) binding() string {
	return model.sha([o.family.scope.principal, o.family.key, o.epoch.str()].join('\x00'))
}

pub fn (o ToolOffer) tools() []string {
	return o.names.clone()
}

pub fn tool_family(root string, scope ToolScope, host ToolHost) !ToolFamily {
	if root == '' || root.contains('\x00') || os.is_link(root) || !model.valid_principal(scope.principal)
		|| !roomfs.valid_product(scope.product) || !roomfs.valid_room(scope.room)
		|| (scope.kind !in [coding_family, model_family, context_family, mail_family, subagent_family, docs_family]
		&& scope.kind !in brokered_families)
		|| scope.thing.len !in 1 .. 129
		|| !scope.thing.bytes().all(it.is_alnum() || it in [45, 46, 58, 95]) {
		return error(tool_denied)
	}
	key := model.sha([scope.product, scope.room, scope.kind, scope.thing].join('\x00'))
	return ToolFamily{root, scope, key, host}
}

fn (f ToolFamily) coding() bool {
	return f.scope.kind == coding_family
}

fn (f ToolFamily) switches() []string {
	if f.scope.kind in brokered_families {
		group := switch_group(f.scope.kind) or { return []string{} }
		return group.rows.map(it.name)
	}
	if f.scope.kind == docs_family { return ['list', 'read', 'manage'] }
	if f.scope.kind == subagent_family { return ['enabled', 'manage'] }
	if f.scope.kind == mail_family { return ['send', 'answer', 'stop', 'list', 'manage'] }
	if f.scope.kind == context_family { return ['search', 'read', 'handoff', 'manage'] }
	return if f.coding() {
		['read', 'write', 'edit', 'bash', 'manage']
	} else {
		['classifiers', 'images', 'manage']
	}
}

fn (f ToolFamily) defaults() ToolSettings {
	if f.scope.kind == context_family { return ToolSettings{ search_limit: 10 } }
	return if f.coding() {
		ToolSettings{ max_lines: 2000, max_bytes: 51200 }
	} else {
		ToolSettings{}
	}
}

fn (f ToolFamily) ordered(names []string, stored bool) ![]string {
	order := f.switches()
	if names.len > 256 || names.any(it.len > 64 || (!stored && it !in order)) {
		return error(tool_invalid)
	}
	return order.filter(it in names)
}

fn (f ToolFamily) access(op int, action string, name string, managed bool, wait bool) !(bool, bool) {
	grant := f.resolve(ToolCheck{f.scope, action, name}, op == 5 && wait)!
	return f.authorized(grant, op, name, managed)!
}

fn (f ToolFamily) resolve(check ToolCheck, wait bool) !ToolAccess {
	mut grant := f.host.authorize(check)
	if wait && grant.loading && !grant.cancelled {
		settle := f.host.settle or { return error(tool_denied) }
		settle(check) or { return error(tool_denied) }
		grant = f.host.authorize(check)
	}
	return grant
}

fn (f ToolFamily) authorized(grant ToolAccess, op int, name string, managed bool) !(bool, bool) {
	role := ['viewer', 'participant', 'editor', 'admin'].index(grant.role) + 1
	// For an agent creating an override, the origin supplies the nearest
	// grant. The destination checks its own make permission separately.
	destination := (f.scope.kind in [subagent_family, docs_family] || f.scope.kind in brokered_families) && op == 2
	allowed := contracts.tool_family_access(op, role, f.scope.agent, grant.live && !grant.loading,
		grant.approved, grant.cancelled, destination || grant.nearest == f.scope.thing, managed)
	if f.scope.kind == subagent_family {
		if op == 5 && name != '' {
			return contracts.sub_switch_access(allowed, grant.main, grant.subagent_namespace,
				sub_group(name), true, true), grant.locked
		}
		if op in [2, 3, 4] { return allowed && !grant.locked, grant.locked }
	}
	if f.scope.kind == mail_family {
		return contracts.mail_tool_access(allowed, op, role, f.scope.agent, grant.main), grant.locked
	}
	if f.scope.kind in brokered_families && op == 5 && name != '' {
		group := switch_group(f.scope.kind)!
		plugin_operation := f.scope.kind == control_family && name.starts_with(group.prefix)
		write := name == group.management + 'make' || name == group.management + 'switch'
		return contracts.switched_access(allowed, plugin_operation, grant.work, write, role == 4), grant.locked
	}
	return allowed, grant.locked
}

fn (f ToolFamily) require(op int, action string, name string, managed bool) !bool {
	allowed, locked := f.access(op, action, name, managed, true)!
	if !allowed { return error(tool_denied) }
	return locked
}

pub fn (f ToolFamily) read() !ToolSettings {
	f.require(1, 'read', '', true)!
	row := f.snapshot()!
	f.require(1, 'read', '', true)!
	return row.settings
}

// The same guard is applied to an offered tool and to each subsequent
// invocation. A stale offer cannot regain authority by recycling a thing ID.
fn (f ToolFamily) enabled(row ToolRow, epoch int, name string, allowed bool) bool {
	off := row.settings.disabled
	if f.scope.kind in brokered_families {
		group := switch_group(f.scope.kind) or { return false }
		key := group.key(name)
		return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			key != '', key !in off, false, false)
	}
	if f.scope.kind == docs_family {
		key := docs_switch_for(name)
		return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			key != '', key !in off, false, false)
	}
	if f.scope.kind == subagent_family {
		live := contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			true, true, false, false)
		return contracts.sub_switch_access(live, true, false, sub_group(name), 'enabled' !in off,
			'manage' !in off)
	}
	if f.scope.kind == mail_family {
		verb := name.trim_string_left(mail_prefix)
		key := if verb in ['inbox', 'make', 'config', 'switch'] { 'manage' } else { verb }
		known := name.starts_with(mail_prefix) && verb != 'manage' && key in f.switches()
		return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			known, key !in off, false, false)
	}
	if f.scope.kind == context_family {
		key := match name {
			context_search { 'search' }
			context_read { 'read' }
			'handoff' { 'handoff' }
			else { '' }
		}
		return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			key != '', key !in off, false, false)
	}
	if f.coding() {
		return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
			name in ['read', 'write', 'edit', 'bash'], name !in off, false, false)
	}
	listing := name == 'pi__model_tools__tools__models'
	classify := name == 'pi__model_tools__tools__classify'
	images := name == 'pi__model_tools__tools__generate_images'
	return contracts.tool_switch_call(allowed, row.settings.present, epoch, row.epoch,
		listing || classify || images, if images { 'images' !in off } else { 'classifiers' !in off },
		listing, 'images' !in off)
}

pub fn (f ToolFamily) offer() !ToolOffer {
	f.require(5, 'offer', '', true)!
	row := f.snapshot()!
	if !row.settings.present { return error(tool_denied) }
	tools := if f.scope.kind in brokered_families {
		group := switch_group(f.scope.kind)!
		group.tools()
	} else if f.scope.kind == docs_family {
		[docs_list, docs_read, docs_prefix + 'config', docs_prefix + 'make', docs_prefix + 'switch']
	} else if f.scope.kind == subagent_family {
		sub_actions.map(sub_prefix + it)
	} else if f.scope.kind == mail_family {
		['send', 'answer', 'stop', 'list', 'inbox', 'make', 'config', 'switch'].map(mail_prefix + it)
	} else if f.scope.kind == context_family {
		[context_search, context_read, 'handoff']
	} else if f.coding() {
		['read', 'write', 'edit', 'bash']
	} else {
		['pi__model_tools__tools__models', 'pi__model_tools__tools__classify',
			'pi__model_tools__tools__generate_images']
	}
	mut names := []string{}
	for name in tools {
		if !f.enabled(row, row.epoch, name, true) { continue }
		allowed, _ := f.access(5, 'offer', name, true, false)!
		if allowed { names << name }
	}
	final, _ := f.access(5, 'offer', '', true, false)!
	if !final { return error(tool_denied) }
	return ToolOffer{f, row.epoch, names, row.settings, 'manage' !in row.settings.disabled}
}

pub fn (o ToolOffer) check(name string) !ToolSettings {
	return o.checked(name, true)!
}

fn (o ToolOffer) checked(name string, wait bool) !ToolSettings {
	if name !in o.names { return error(tool_denied) }
	f := o.family
	first, _ := f.access(5, 'invoke', name, true, wait)!
	if !first { return error(tool_denied) }
	row := f.snapshot()!
	allowed, _ := f.access(5, 'invoke', name, true, false)!
	if !f.enabled(row, o.epoch, name, allowed) { return error(tool_denied) }
	return row.settings
}

// A management tool must have been offered from the same incarnation.
// Its read or change permission is independent of the agent's use grant.
pub fn (o ToolOffer) model_scope() !ToolScope {
	if o.family.scope.kind != model_family || !o.family.scope.agent || o.epoch <= 0 {
		return error(tool_denied)
	}
	return o.family.scope
}

pub fn (o ToolOffer) model_management(name string) !ToolSettings {
	o.model_scope()!
	if !o.manage { return error(tool_denied) }
	op := match name {
		'pi__model_tools__tools__config' { 1 }
		'pi__model_tools__tools__make' { 2 }
		'pi__model_tools__tools__switch' { 3 }
		else { return error(tool_denied) }
	}
	f := o.family
	f.require(5, 'invoke', name, true)!
	row := f.snapshot()!
	managed := 'manage' !in row.settings.disabled
	f.require(op, ['', 'read', 'make', 'switch'][op], name, managed)!
	allowed, _ := f.access(5, 'invoke', name, true, false)!
	if !contracts.tool_switch_call(allowed, row.settings.present, o.epoch, row.epoch,
		true, managed, false, false) {
		return error(tool_denied)
	}
	return row.settings
}

pub fn (o ToolOffer) model_switch(name string, on bool) !ToolSettings {
	o.model_management('pi__model_tools__tools__switch')!
	if name !in o.family.switches() { return error(tool_invalid) }
	return o.family.change(ToolChange{ op: 3, action: 'switch', name: name, on: on, expected: o.epoch })!
}

pub fn (o ToolOffer) mail_switch(name string, on bool) !ToolSettings {
	if o.family.scope.kind != mail_family || name !in o.family.switches() { return error(tool_denied) }
	o.check(mail_prefix + 'switch')!
	return o.family.change(ToolChange{ op: 3, action: 'switch', name: name, on: on, expected: o.epoch })!
}

struct ToolChange {
	origin       ?ToolOffer
	explicit     bool
	search_limit ?int
	expected     ?int
	current      ?fn () bool
	op           int
	action       string
	name         string
	on           bool
	disabled     []string
	limits       ToolLimits
}

pub fn (f ToolFamily) make(disabled []string, limits ToolLimits) !ToolSettings {
	return f.change(ToolChange{ op: 2, action: 'make', disabled: f.ordered(disabled, false)!, limits: limits })!
}

pub fn (f ToolFamily) set(disabled []string, limits ToolLimits) !ToolSettings {
	return f.change(ToolChange{ op: 3, action: 'set', disabled: f.ordered(disabled, false)!, limits: limits })!
}

pub fn (f ToolFamily) switch_tool(name string, on bool) !ToolSettings {
	if name !in f.switches() { return error(tool_invalid) }
	return f.change(ToolChange{ op: 3, action: 'switch', name: name, on: on })!
}

pub fn (f ToolFamily) configure(limits ToolLimits) !ToolSettings {
	if !f.coding() { return error(tool_invalid) }
	return f.change(ToolChange{ op: 3, action: 'configure', limits: limits })!
}

pub fn (f ToolFamily) remove() ! {
	f.change(ToolChange{ op: 4, action: 'remove' })!
}

fn (f ToolFamily) updated(before ToolSettings, c ToolChange) !ToolSettings {
	if c.op == 4 { return f.defaults() }
	if (c.op == 2) == before.present || (!f.coding() && (c.limits.max_lines != none
		|| c.limits.max_bytes != none)) {
		return error(tool_invalid)
	}
	mut disabled := []string{}
	if c.action == 'switch' {
		for name in f.switches() {
			if contracts.tool_switch_member(name in before.disabled, name == c.name, c.on) {
				disabled << name
			}
		}
	} else if c.action == 'configure' {
		disabled = before.disabled.clone()
	} else {
		disabled = c.disabled.clone()
	}
	lines := c.limits.max_lines or { before.max_lines }
	bytes := c.limits.max_bytes or { before.max_bytes }
	if !contracts.tool_change_commit(true, false, false, f.coding(), lines, bytes) {
		return error(tool_invalid)
	}
	search_limit := c.search_limit or { before.search_limit }
	if !f.valid_search_limit(search_limit) { return error(tool_invalid) }
	return ToolSettings{true, disabled, lines, bytes, search_limit}
}
