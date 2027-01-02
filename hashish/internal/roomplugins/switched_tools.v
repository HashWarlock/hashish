module roomplugins

// Pi harness/tool-switches-worker.ts and tool-switches-server.ts (MIT).
// A plugin command and a management command can have the same last name.
import hashish.internal.contracts

fn (s SwitchGroup) key(name string) string {
	if name in [s.management + 'config', s.management + 'switch', s.management + 'make'] {
		return 'manage'
	}
	if !name.starts_with(s.prefix) { return '' }
	command := name[s.prefix.len..]
	if command != 'manage' && s.rows.any(it.name == command) { return command }
	return ''
}

fn (s SwitchGroup) tools() []string {
	mut names := s.rows.filter(it.name != 'manage').map(s.prefix + it.name)
	for method in ['make', 'config', 'switch'] { names << s.management + method }
	return names
}

fn (o ToolOffer) managed_prefix() !string {
	kind := o.family.scope.kind
	if !o.family.scope.agent || !o.manage || (kind !in brokered_families && kind != docs_family) {
		return error(tool_denied)
	}
	return switch_group(kind)!.management
}

pub fn (o ToolOffer) group_switch(name string, on bool) !ToolSettings {
	prefix := o.managed_prefix()!
	if name !in o.family.switches() { return error(tool_denied) }
	o.check(prefix + 'switch')!
	return o.family.change(ToolChange{ op: 3, action: 'switch', expected: o.epoch, name: name, on: on, origin: o })!
}

fn (o ToolOffer) group_target(target ToolFamily) bool {
	f := o.family
	return f.scope.kind == target.scope.kind && f.scope.agent && target.scope.agent
		&& f.scope.principal == target.scope.principal && f.scope.product == target.scope.product
		&& f.scope.room == target.scope.room && f.root == target.root
}

pub fn (o ToolOffer) group_override(target ToolFamily, disabled []string) !ToolSettings {
	prefix := o.managed_prefix()!
	if !o.group_target(target) || target.key == o.family.key { return error(tool_denied) }
	o.check(prefix + 'make')!
	row := target.snapshot()!
	return target.change(ToolChange{
		op:       2
		action:   'make'
		disabled: target.ordered(disabled, false)!
		expected: row.epoch
		origin:   o
	})!
}

// Re-check the previous effective row under the destination's write lock.
fn (o ToolOffer) group_write(target ToolFamily, op int, previous ToolRow, db ToolQuery) ! {
	prefix := o.managed_prefix()!
	name := prefix + if op == 2 { 'make' } else { 'switch' }
	if op !in [2, 3] || name !in o.names || (op == 3) != (target.key == o.family.key) {
		return error(tool_denied)
	}
	source := if op == 3 { previous } else { o.family.stored(db)! }
	allowed, _ := o.family.access(5, 'invoke', name, true, false)!
	if !contracts.sub_switch_origin(o.group_target(target), source.settings.present, o.epoch,
		source.epoch, allowed, 'manage' !in source.settings.disabled) {
		return error(tool_denied)
	}
}

pub fn (o ToolOffer) group_config() !ToolSettings {
	prefix := o.managed_prefix()!
	o.check(prefix + 'config')!
	o.family.require(1, 'read', '', true)!
	return o.checked(prefix + 'config', false)!
}
