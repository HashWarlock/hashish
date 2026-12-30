module roomplugins

import hashish.internal.contracts

// A local override is a draft until Make. Nothing is written to the
// inherited row. The host owns each visit and serializes UI actions.
@[noinit]
pub struct ContextForm {
	target       ToolFamily @[required]
	epoch        int
	source       ?ToolFamily
	source_epoch int
mut:
	off    []string
	limit  int
	closed bool
}

fn (f ToolFamily) context_row(form bool) !ToolRow {
	if f.scope.kind != context_family || f.scope.agent { return error(tool_denied) }
	op := if form { 2 } else { 1 }
	action := if form { 'make' } else { 'read' }
	f.require(op, action, '', true)!
	row := f.snapshot()!
	locked := f.require(op, action, '', true)!
	if row.settings.present == form || (form && locked) { return error(tool_denied) }
	return row
}

pub fn (f ToolFamily) context_form(overrides ?ToolFamily) !ContextForm {
	target := f.context_row(true)!
	mut fields := f.defaults()
	mut epoch := 0
	if source := overrides {
		if source.root != f.root || source.scope.principal != f.scope.principal
			|| source.scope.product != f.scope.product || source.scope.room != f.scope.room
			|| source.key == f.key {
			return error(tool_denied)
		}
		row := source.context_row(false)!
		fields = row.settings
		epoch = row.epoch
	}
	return ContextForm{
		target:       f
		epoch:        target.epoch
		source:       overrides
		source_epoch: epoch
		off:          fields.disabled.clone()
		limit:        fields.search_limit
	}
}

fn (form &ContextForm) ready() ! {
	if form.closed || form.target.context_row(true)!.epoch != form.epoch {
		return error(tool_denied)
	}
	if origin := form.source {
		if origin.context_row(false)!.epoch != form.source_epoch { return error(tool_denied) }
	}
}

pub fn (form &ContextForm) fields() !ToolSettings {
	form.ready()!
	return ToolSettings{ disabled: form.off.clone(), search_limit: form.limit }
}

pub fn (mut form ContextForm) pick(name string, on bool) ! {
	form.ready()!
	if name !in form.target.switches() { return error(tool_invalid) }
	if on {
		form.off = form.off.filter(it != name)
	} else if name !in form.off {
		form.off << name
	}
}

pub fn (mut form ContextForm) count(limit int) ! {
	form.ready()!
	if contracts.history_search_limit(limit, false, 0) == 0 { return error(tool_invalid) }
	form.limit = limit
}

pub fn (mut form ContextForm) close() {
	form.closed = true
	form.off.clear()
}

pub fn (mut form ContextForm) submit() !ToolSettings {
	form.ready()!
	source := form.source
	version := form.source_epoch
	result := form.target.change(ToolChange{
		op:           2
		action:       'make'
		expected:     form.epoch
		disabled:     form.target.ordered(form.off, false)!
		search_limit: form.limit
		current:      fn [source, version] () bool {
			if original := source {
				row := original.context_row(false) or { return false }
				return row.epoch == version
			}
			return true
		}
	})!
	form.close()
	return result
}
