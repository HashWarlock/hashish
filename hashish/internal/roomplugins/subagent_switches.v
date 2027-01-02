module roomplugins

// Pi's subagents/contract.ts, server.ts and agent-tools.ts (MIT, docs/vroom/PI-LICENSE).
// The product host resolves the effective thing and the destination of
// an override. Neither the session nor the model supplies an authority.
import hashish.internal.contracts
import encoding.html

pub const subagent_family = 'pi.subagents.tools'
const sub_prefix = 'pi__subagents__tools__'
const sub_actions = ['spawn', 'send', 'answer', 'update', 'stop', 'list', 'config', 'make', 'switch']
const sub_labels = ['Start and message subagents', 'Agents pick their own tools']
const sub_lines = ['Agents can delegate work and receive reports. Queued work continues when this is off.',
	'Agents with Admin access can change these settings.']

pub fn subagent_tool_spec() ModelToolSpec {
	read := minimum_role(1, false)
	use_role := minimum_role(5, true)
	return ModelToolSpec{
		name: subagent_family
		version: 1
		override: true
		state: ['enabled', 'disabled', 'name']
		methods: ['set', 'switchTool']
		seed: 'Subagents'
		create: ModelRights{minimum_role(2, false), minimum_role(2, true)}
		ticks: [
			ModelTick{'edit', ['read', 'set', 'switchTool'], 'all', minimum_role(3, false), minimum_role(3, true)},
			ModelTick{'read', ['enabled', 'disabled'], 'all', read, minimum_role(1, true)},
			ModelTick{'use', ['read'], 'agents', use_role, use_role},
		]
	}
}

fn sub_group(name string) int {
	if !name.starts_with(sub_prefix) { return 0 }
	return match name[sub_prefix.len..] {
		'spawn', 'update', 'stop' { 1 }
		'send', 'answer', 'list' { 2 }
		'config', 'make', 'switch' { 3 }
		else { 0 }
	}
}

pub struct SubagentSwitches {
pub:
	enabled  bool = true
	disabled []string
}

pub struct SubagentInput {
pub:
	enabled  ?bool
	disabled ?[]string
}

fn sub_values(s ToolSettings) !SubagentSwitches {
	if !s.present { return error(tool_denied) }
	return SubagentSwitches{
		enabled: 'enabled' !in s.disabled
		disabled: s.disabled.filter(it == 'manage')
	}
}

fn (input SubagentInput) off(base SubagentSwitches) ![]string {
	names := input.disabled or { base.disabled }
	if names.len > 256 || names.any(it != 'manage') { return error(tool_invalid) }
	mut off := []string{}
	on := input.enabled or { base.enabled }
	if !on { off << 'enabled' }
	if 'manage' in names { off << 'manage' }
	return off
}

// Unwritten seeds are on, distinct from an explicit all-on write.
// Deleting a row leaves an epoch tombstone but no switches.
pub struct SubagentStored {
pub:
	written bool
	value   SubagentSwitches
}

pub fn (f ToolFamily) subagent_stored() !SubagentStored {
	if f.scope.kind != subagent_family || f.scope.agent { return error(tool_denied) }
	f.require(1, 'read', '', true)!
	row := f.snapshot()!
	f.require(1, 'read', '', true)!
	if !row.written { return SubagentStored{} }
	return SubagentStored{true, sub_values(row.settings)!}
}

pub fn (f ToolFamily) subagent_settings() !SubagentSwitches {
	if f.scope.kind != subagent_family || f.scope.agent { return error(tool_denied) }
	return sub_values(f.read()!)!
}

pub fn (f ToolFamily) make_subagents(input SubagentInput) !SubagentSwitches {
	if f.scope.kind != subagent_family || f.scope.agent { return error(tool_denied) }
	return sub_values(f.change(ToolChange{
		op: 2
		action: 'make'
		disabled: input.off(SubagentSwitches{})!
		explicit: input.enabled != none || input.disabled != none
	})!)!
}

pub fn (f ToolFamily) set_subagents(enabled bool) !SubagentSwitches {
	if f.scope.kind != subagent_family || f.scope.agent { return error(tool_denied) }
	return sub_values(f.switch_tool('enabled', enabled)!)!
}

pub fn (f ToolFamily) subagent_panel(read_only bool) !ModelPanel {
	if f.scope.kind != subagent_family { return error(tool_denied) }
	return f.switch_panel(read_only)!
}

pub fn (f ToolFamily) subagent_form(source ?ToolFamily, input SubagentInput) !ModelPanel {
	if f.scope.kind != subagent_family { return error(tool_denied) }
	p := f.switch_form(source, none)!
	mut v := p.visit
	v.draft = input.off(sub_values(ToolSettings{present: true, disabled: v.draft})!)!
	return p
}

pub fn (o ToolOffer) subagent_bound(root string, principal string, product string, room string) bool {
	f := o.family
	return f.scope.kind == subagent_family && f.scope.agent && f.root == root &&
		f.scope.principal == principal && f.scope.product == product && f.scope.room == room &&
		o.epoch > 0
}

// Never wait for a settings reload holding a durable writer.
pub fn (o ToolOffer) subagent_permits(root string, principal string, product string, room string,
	action string) bool {
	if !o.subagent_bound(root, principal, product, room) { return false }
	name := sub_prefix + action
	if sub_group(name) !in [1, 2] { return false }
	o.checked(name, false) or { return false }
	return true
}

fn (o ToolOffer) sub_target(target ToolFamily) bool {
	f := o.family
	return f.scope.kind == subagent_family && target.scope.kind == subagent_family &&
		f.scope.agent && target.scope.agent && f.scope.principal == target.scope.principal &&
		f.scope.product == target.scope.product && f.scope.room == target.scope.room &&
		f.root == target.root
}

pub fn (o ToolOffer) subagent_config(target ToolFamily) !SubagentSwitches {
	if !o.sub_target(target) { return error(tool_denied) }
	o.check(sub_prefix + 'config')!
	row := target.read()!
	o.checked(sub_prefix + 'config', false)!
	return sub_values(row)!
}

pub fn (o ToolOffer) subagent_switch(tool string, on bool) !SubagentSwitches {
	if !o.sub_target(o.family) || tool !in ['', 'subagent', 'manage'] { return error(tool_denied) }
	o.check(sub_prefix + 'switch')!
	return sub_values(o.family.change(ToolChange{
		op: 3
		action: 'switch'
		name: if tool == 'manage' { 'manage' } else { 'enabled' }
		on: on
		expected: o.epoch
		origin: o
	})!)!
}

// The destination may be off the current path. It still needs its own
// Admin grant and must belong to this product, principal and session.
pub fn (o ToolOffer) subagent_override(target ToolFamily, source ?ToolFamily,
	input SubagentInput) !SubagentSwitches {
	if !o.sub_target(target) || o.family.key == target.key { return error(tool_denied) }
	o.check(sub_prefix + 'make')!
	mut base := SubagentSwitches{}
	if parent := source {
		if !o.sub_target(parent) || parent.key == target.key { return error(tool_denied) }
		readable, _ := parent.access(1, 'read', '', true, false)!
		if readable { base = sub_values(parent.read()!)! }
	}
	row := target.snapshot()!
	return sub_values(target.change(ToolChange{
		op: 2
		action: 'make'
		disabled: input.off(base)!
		expected: row.epoch
		explicit: true
		origin: o
	})!)!
}

fn (o ToolOffer) check_sub_write(target ToolFamily, op int, before ToolRow, db ToolQuery) ! {
	method := sub_prefix + if op == 2 { 'make' } else { 'switch' }
	if op !in [2, 3] || method !in o.names || (op == 3) != (target.key == o.family.key) {
		return error(tool_denied)
	}
	source := if op == 3 { before } else { o.family.stored(db)! }
	granted, _ := o.family.access(5, 'invoke', method, true, false)!
	if !contracts.sub_switch_origin(o.sub_target(target), source.settings.present, o.epoch,
		source.epoch, granted, 'manage' !in source.settings.disabled) {
		return error(tool_denied)
	}
}

// Render inside the host's authenticated POST form. Button values are
// requests only. A mutation always returns through this visit's checks.
pub fn (p ModelPanel) subagent_html() !string {
	if p.visit.family.scope.kind != subagent_family { return error(tool_denied) }
	v := p.view()!
	source := if p.visit.unavailable { ' data-subagents-override-source="unavailable"' } else { '' }
	mut parts := ['<section aria-label="Subagents" data-subagents-settings aria-busy="${v.busy}"${source}><ul>']
	role := if v.form { 'checkbox' } else { 'switch' }
	for row in v.rows {
		mark := if row.name == 'enabled' { ' data-subagents-switch' } else { '' }
		check := if row.checked { ' data-checked' } else { ' data-unchecked' }
		block := if row.disabled { ' disabled data-disabled' } else { '' }
		status := if row.checked { 'On' } else { 'Off' }
		parts << '<li><button type="submit" role="${role}" aria-checked="${row.checked}"' +
			' data-switch="${row.name}" name="${row.name}" value="${!row.checked}"${mark}${check}${block}>' +
			html.escape(row.label) + '<span aria-hidden="true">${status}</span></button><p>' +
			html.escape(row.description) + '</p></li>'
		if row.problem != '' {
			parts << '<li><p data-error-line role="alert">' + html.escape(row.problem) + '</p></li>'
		}
	}
	parts << '</ul>'
	if v.form {
		block := if v.submitting || v.made || v.rows.any(it.disabled) { ' disabled' } else { '' }
		parts << '<button type="submit" name="make" value="true" data-things-make-go${block}>Make</button>'
		if v.problem != '' { parts << '<p role="alert">' + html.escape(v.problem) + '</p>' }
	}
	parts << '</section>'
	return parts.join('')
}
