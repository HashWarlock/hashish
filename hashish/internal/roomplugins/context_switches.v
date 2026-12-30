module roomplugins

import hashish.internal.contracts
import hashish.internal.model
import os

pub const context_prefix = 'pi__context__tools__'
pub const context_search = context_prefix + 'search'
pub const context_read = context_prefix + 'read'

fn (f ToolFamily) valid_search_limit(limit int) bool {
	if f.scope.kind != context_family { return limit == 0 }
	return contracts.history_search_limit(limit, false, 0) != 0
}

// Values and switches share a single SQLite transaction. Neither a
// change of limit nor a single flip replaces the other settings.
pub fn (f ToolFamily) make_context(disabled []string, limit int) !ToolSettings {
	if f.scope.kind != context_family { return error(tool_invalid) }
	return f.change(ToolChange{ op: 2, action: 'make', disabled: f.ordered(disabled, false)!, search_limit: limit })!
}

pub fn (f ToolFamily) context_limit(limit int) !ToolSettings {
	if f.scope.kind != context_family { return error(tool_invalid) }
	return f.change(ToolChange{ op: 3, action: 'configure', search_limit: limit })!
}

pub fn (o ToolOffer) context_scope() !ToolScope {
	if o.family.scope.kind != context_family || !o.family.scope.agent || o.epoch <= 0 {
		return error(tool_denied)
	}
	return o.family.scope
}

// Compare trusted roots without providing their paths to a tool.
pub fn (o ToolOffer) context_source() !string {
	scope := o.context_scope()!
	return model.sha(os.real_path(o.family.root) + '\x00' + scope.room)
}

pub fn (o ToolOffer) context_management(method string) !ToolSettings {
	o.context_scope()!
	if !o.manage { return error(tool_denied) }
	op := match method {
		'config' { 1 }
		'make' { 2 }
		'switch', 'configure' { 3 }
		else { return error(tool_denied) }
	}
	f := o.family
	name := context_prefix + method
	f.require(5, 'invoke', name, true)!
	row := f.snapshot()!
	managed := 'manage' !in row.settings.disabled
	f.require(op, if op == 1 { 'read' } else { method }, name, managed)!
	allowed, _ := f.access(5, 'invoke', name, managed, false)!
	if !contracts.tool_switch_call(allowed, row.settings.present, o.epoch, row.epoch, true, managed, false, false) {
		return error(tool_denied)
	}
	return row.settings
}

pub fn (o ToolOffer) context_switch(name string, on bool) !ToolSettings {
	o.context_management('switch')!
	if name !in o.family.switches() { return error(tool_invalid) }
	return o.family.change(ToolChange{ op: 3, action: 'switch', name: name, on: on, expected: o.epoch })!
}

pub fn (o ToolOffer) context_configure(limit int) !ToolSettings {
	o.context_management('configure')!
	return o.family.change(ToolChange{ op: 3, action: 'configure', search_limit: limit, expected: o.epoch })!
}

// One pending choice. A replacement or losing Edit invalidates any old
// answer, even when the replacement has the same numeric value.
@[noinit]
pub struct ContextChoice {
mut:
	generation u64
	pending    int
	saved      int
	editable   bool
	opened     bool
	failed     bool
	refocus    bool
}

pub fn context_choice(limit int, edit bool) !ContextChoice {
	mut view := ContextChoice{}
	view.replace(limit, edit)!
	return view
}

pub fn (v &ContextChoice) value() int { return v.saved }

pub fn (v &ContextChoice) waiting() bool { return v.pending != 0 }

pub fn (v &ContextChoice) expanded() bool { return v.opened && v.pending == 0 }

pub fn (v &ContextChoice) rejected() bool { return v.failed }

pub fn (v &ContextChoice) can_edit() bool { return v.editable }

pub fn (v &ContextChoice) text() string {
	return if v.saved == 1 { '1 result' } else { v.saved.str() + ' results' }
}

pub fn (v &ContextChoice) options() []int {
	mut values := [5, 10, 20]
	if v.saved !in values {
		values << v.saved
		values.sort()
	}
	return values
}

// On a writer replacement the previous option can disappear. A shell
// returns focus once, without treating the new selection as a write.
pub fn (mut v ContextChoice) restore_focus() bool {
	restore := v.refocus && v.editable
	v.refocus = false
	return restore
}

pub fn (mut v ContextChoice) replace(limit int, edit bool) ! {
	v.refocus = v.opened && edit
	v.failed = false
	v.generation++
	v.pending = 0
	v.opened = false
	v.editable = false
	if contracts.history_search_limit(limit, false, 0) == 0 { return error(tool_invalid) }
	v.saved = limit
	v.editable = edit
}

pub fn (mut v ContextChoice) expand() ! {
	if !v.editable || v.pending != 0 { return error(tool_denied) }
	v.refocus = false
	v.opened = true
}

pub fn (mut v ContextChoice) choose(limit int) !u64 {
	if limit == v.saved || limit !in v.options() || v.pending != 0 || contracts.history_pick(v.editable, v.opened, true, limit, true, false) != 1 {
		return error(tool_denied)
	}
	v.generation++
	v.failed = false
	v.pending = limit
	return v.generation
}

pub fn (mut v ContextChoice) finish(ticket u64, accepted bool) bool {
	outcome := contracts.history_pick(v.editable, v.opened, ticket == v.generation, v.pending, false, accepted)
	if outcome == 0 { return false }
	v.failed = outcome == 2
	v.refocus = true
	if outcome == 3 { v.saved = v.pending }
	v.pending = 0
	v.opened = false
	return outcome == 3
}
