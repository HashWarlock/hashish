module roomplugins

// Pi model-tools/switches.tsx and web/action.ts (MIT, docs/vroom/PI-LICENSE).
// The host owns a panel per authenticated visit. Callbacks never run
// under the panel mutex. Every active write rechecks its visit at commit.
import hashish.internal.contracts
import sync

@[heap]
struct ModelVisit {
	family    ToolFamily
	unavailable bool
	epoch     int
	form      bool
	read_only bool
	words ?SwitchCopy
	submit int
	gate      &sync.Mutex = sync.new_mutex()
mut:
	closed bool
	draft  []string
	states []int
	serial []int
}

@[noinit]
pub struct ModelPanel {
	visit &ModelVisit
}

@[noinit]
pub struct ModelEdit {
	visit  &ModelVisit
	slot   int
	key    int
	change ToolChange
}

pub struct ModelSwitchRow {
pub:
	name        string
	label       string
	description string
	checked     bool
	disabled    bool
	problem     string
}

pub struct ModelScreen {
pub:
	rows       []ModelSwitchRow
	busy       bool
	form       bool
	submitting bool
	made       bool
	problem    string
}

const switch_labels = ['Classify text and images', 'Generate images', 'Agents pick their own tools']
const switch_lines = ['Returns a label, a score or a yes-or-no answer.',
	"Saves generated images on the session's machine.",
	'Where a person made them Admin, agents can switch these tools on or off, including ones turned off here.']

fn (f ToolFamily) panel_row(form bool) !ToolRow {
	if f.scope.kind !in page_kinds || f.scope.agent { return error(tool_denied) }
	op := if form { 2 } else { 1 }
	verb := if form { 'make' } else { 'read' }
	f.require(op, verb, '', true)!
	row := f.snapshot()!
	f.require(op, verb, '', true)!
	if row.settings.present == form { return error(tool_denied) }
	return row
}

pub fn (f ToolFamily) model_settings(read_only bool) !ModelPanel {
	if f.scope.kind != model_family { return error(tool_denied) }
	return f.switch_panel(read_only)!
}

// A permanent refusal or a missing parent uses the kind's defaults. A
// pending hold or a failed snapshot must never become an all-on draft.
fn (f ToolFamily) can_inherit(wait bool) !bool {
	grant := f.resolve(ToolCheck{f.scope, 'read', ''}, wait)!
	if grant.loading || grant.cancelled { return error(tool_denied) }
	allowed, _ := f.authorized(grant, 1, '', true)!
	return allowed
}

fn (f ToolFamily) switch_panel(read_only bool) !ModelPanel {
	return f.new_panel(read_only, false, none, none, none)!
}

fn (f ToolFamily) new_panel(read_only bool, form bool, overrides ?ToolFamily, prefill ?[]string,
	words ?SwitchCopy) !ModelPanel {
	if (f.scope.kind in brokered_families || f.scope.kind == mail_family) && words == none {
		return error(tool_denied)
	}
	row := f.panel_row(form)!
	n := contracts.switch_slot(f.switches().len, 0, true)
	if n < 0 { return error(tool_denied) }
	mut draft := []string{}
	mut unavailable := false
	if source := overrides {
		if source.root != f.root || source.scope.principal != f.scope.principal
			|| source.scope.product != f.scope.product || source.scope.room != f.scope.room
			|| source.scope.kind != f.scope.kind || source.scope.agent || source.key == f.key {
			return error(tool_denied)
		}
		unavailable = true
		if source.can_inherit(true)! {
			inherited := source.snapshot()!
			if source.can_inherit(false)! && inherited.settings.present {
				draft = inherited.settings.disabled.clone()
				unavailable = false
			}
		}
		f.require(2, 'make', '', true)!
	}
	if names := prefill { draft = f.ordered(names, false)! }
	return ModelPanel{&ModelVisit{
		family:f
		epoch:row.epoch
		read_only:read_only
		form:form
		draft:draft
		unavailable:unavailable
		submit:n
		states:[]int{len:n+1}
		serial:[]int{len:n+1}
		words:words
	}}
}

// Read the inherited choices once. Never use an unrelated product, user,
// session or storage root as the source. The host resolves the ancestor.
pub fn (f ToolFamily) model_form(overrides ?ToolFamily, prefill ?[]string) !ModelPanel {
	if f.scope.kind != model_family { return error(tool_denied) }
	return f.switch_form(overrides, prefill)!
}

fn (f ToolFamily) switch_form(overrides ?ToolFamily, prefill ?[]string) !ModelPanel {
	return f.new_panel(false, true, overrides, prefill, none)!
}

pub fn (p ModelPanel) close() {
	mut visit := p.visit
	visit.gate.lock()
	defer { visit.gate.unlock() }
	visit.closed = true
	visit.draft.clear()
}

fn (v &ModelVisit) row() !ToolSettings {
	if v.form {
		// Once made, only show the frozen choices to a current reader.
		v.gate.lock()
		done := v.states[v.submit] == 4
		v.gate.unlock()
		if done {
			row := v.family.panel_row(false)!
			if row.epoch - 1 != v.epoch { return error(tool_denied) }
			return row.settings
		}
	}
	row := v.family.panel_row(v.form)!
	if !contracts.model_panel_epoch(v.epoch, row.epoch, v.form, row.settings.present) {
		return error(tool_denied)
	}
	return row.settings
}

fn (v &ModelVisit) enabled(name string) bool {
	if v.read_only { return false }
	op := if v.form { 2 } else { 3 }
	action := if v.form { 'make' } else { 'switch' }
	allowed, locked := v.family.access(op, action, if v.form { '' } else { name }, true, false) or {
		return false
	}
	return allowed && !locked
}

pub fn (p ModelPanel) view() !ModelScreen {
	v := p.visit
	names := v.family.switches()
	mut allowed := []bool{}
	for name in names { allowed << v.enabled(name) }
	stored := v.row()!
	v.gate.lock()
	defer { v.gate.unlock() }
	if v.closed { return error(tool_denied) }
	off := if v.form { v.draft } else { stored.disabled }
	mut rows := []ModelSwitchRow{}
	// A pending row and a pending Make are distinct Pi states.
	mut busy := false
	for i, name in names {
		state := v.states[i]
		if state in [1, 2] { busy = true }
		ready := contracts.model_panel_ready(allowed[i], v.read_only, v.form, v.states[v.submit], state)
		sub := v.family.scope.kind == subagent_family
		docs := v.family.scope.kind == docs_family
		label := if text := v.words { text.rows[i].label } else if sub { sub_labels[i] } else if docs { docs_labels[i] } else { switch_labels[i] }
		line := if text := v.words { text.rows[i].line } else if sub { sub_lines[i] } else if docs && i < 2 { '' } else { switch_lines[i] }
		rows << ModelSwitchRow{name, label, line, name !in off, !ready, if state == 3 {
			'Refused'
		} else {
			''
		}}
	}
	return ModelScreen{rows, busy, v.form, v.states[v.submit] in [1, 2], v.states[v.submit] == 4, if v.states[v.submit] == 3 {
		'Refused'
	} else {
		''
	}}
}

// A draft change is local. No durable row is created before submission.
pub fn (p ModelPanel) pick(name string, on bool) ! {
	mut v := p.visit
	if !v.form || name !in v.family.switches() { return error(tool_denied) }
	v.row()!
	allowed := v.enabled(name)
	v.gate.lock()
	defer { v.gate.unlock() }
	if v.closed || !contracts.model_panel_ready(allowed, false, true, v.states[v.submit], 0) {
		return error(tool_denied)
	}
	mut draft := []string{}
	for key in v.family.switches() {
		if contracts.tool_switch_member(key in v.draft, key == name, on) { draft << key }
	}
	v.draft = draft
}

pub fn (p ModelPanel) start(name string, on bool) !ModelEdit {
	if p.visit.form { return error(tool_denied) }
	return p.queue(name, on, none)!
}

pub fn (p ModelPanel) submit() !ModelEdit {
	if !p.visit.form { return error(tool_denied) }
	return p.queue('', false, none)!
}

fn (p ModelPanel) queue(name string, on bool, replacement ?[]string) !ModelEdit {
	mut v := p.visit
	i := contracts.switch_slot(v.submit, v.family.switches().index(name), v.form)
	if i < 0 { return error(tool_invalid) }
	v.row()!
	allowed := v.enabled(name)
	v.gate.lock()
	defer { v.gate.unlock() }
	if v.closed || v.serial[i] == 2147483647
		|| !contracts.model_panel_ready(allowed, v.read_only, v.form, v.states[v.submit], v.states[i]) {
		return error(tool_denied)
	}
	next := contracts.model_panel_step(v.states[i], 1, true, v.form)
	if next != 1 { return error(tool_denied) }
	if proposed := replacement { v.draft = proposed.clone() }
	v.states[i] = next
	v.serial[i]++
	change := if v.form {
		ToolChange{ op: 2, action: 'make', disabled: v.draft.clone(), expected: v.epoch, explicit: true }
	} else {
		ToolChange{ op: 3, action: 'switch', name: name, on: on, expected: v.epoch }
	}
	return ModelEdit{v, i, v.serial[i], change}
}

fn (e ModelEdit) advance(action int) bool {
	mut v := e.visit
	v.gate.lock()
	defer { v.gate.unlock() }
	current := !v.closed && v.serial[e.slot] == e.key
	next := contracts.model_panel_step(v.states[e.slot], action, current, v.form)
	if next < 0 { return false }
	v.states[e.slot] = next
	return true
}

fn (e ModelEdit) current() bool {
	v := e.visit
	v.gate.lock()
	defer { v.gate.unlock() }
	return !v.closed && v.serial[e.slot] == e.key && v.states[e.slot] == 2
}

// A queued action is single-use across aliases. Independent switches
// merge against the latest committed row inside SQLite.
pub fn (e ModelEdit) apply() !ToolSettings {
	if !e.advance(2) { return error(tool_denied) }
	change := ToolChange{ ...e.change, current: fn [e] () bool { return e.current() } }
	row := e.visit.family.change(change) or {
		e.advance(4)
		return error(tool_denied)
	}
	if !e.advance(3) { return error(tool_denied) }
	return row
}

pub fn (e ModelEdit) cancel() bool {
	return e.advance(4)
}
