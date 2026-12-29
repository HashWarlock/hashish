module roomplugins

// Native projection of Pi's control/plugin-states.ts. See docs/vroom/PI-LICENSE.
// This is an inspection API. It never installs, enables or restarts a plugin.
import hashish.internal.contracts

pub struct ControlFolder {
pub:
	plugin   string
	root     string
	folder   string
	name     string
	verdict  string = 'chosen'
	disabled bool
	requires []string
}

pub struct RunningFolder {
pub:
	plugin string
	root   string
	folder string
}

pub struct ControlSwitch {
pub:
	name string
	take string
}

pub struct OwedSource {
pub:
	repository string
	source     string
}

pub struct ControlInput {
pub:
	folders      []ControlFolder
	running      []RunningFolder
	failed       []string
	dirty        []string
	install      []string
	restart      []string
	base         bool
	projected    map[string]bool // disabled by the committed projection
	switches     []ControlSwitch
	repositories []OwedSource
	policy       string = 'same'
	updates      int
}

pub struct ControlRow {
pub:
	plugin string
	kind   string
	next   string
	since  bool
	needs  []string
}

pub struct ApplyChange {
pub:
	kind       string
	plugin     string
	name       string
	repository string
	source     string
	why        []string
}

pub struct ControlReport {
pub:
	rows    []ControlRow
	changes []ApplyChange
	kind    string
	count   int
}

struct ChangeSet {
mut:
	list  []ApplyChange
	slots map[string]int
}

fn (mut c ChangeSet) add(key string, change ApplyChange, reason string) {
	holder := c.slots[key] or { -1 }
	known := holder >= 0
	repository := known && c.list[holder].kind == 'repository'
	repeated := known && reason in c.list[holder].why
	match contracts.control_add(known, repository, repeated) {
		1 {
			c.slots[key] = c.list.len
			c.list << change
		}
		2 {
			prev := c.list[holder]
			mut reasons := prev.why.clone()
			reasons << reason
			c.list[holder] = ApplyChange{...prev, why: reasons}
		}
		else {}
	}
}

fn (mut c ChangeSet) folder(path string, name string, reason string) {
	c.add(path, ApplyChange{kind: 'plugin', plugin: path, name: name, why: [reason]}, reason)
}

fn (d ControlInput) disabled(row ControlFolder) bool {
	if row.verdict == 'chosen' && row.name != '' && row.name in d.projected {
		return d.projected[row.name]
	}
	return row.disabled
}

fn (d ControlInput) inspect_row(row ControlFolder, owed map[string]string,
	shown map[string]bool, failures map[string]bool) !ControlRow {
	name := row.plugin
	verdict := ['refused','shadowed','chosen'].index(row.verdict) + 1
	same := RunningFolder{name, row.root, row.folder} in d.running
	pending := owed[row.name]
	published := d.repositories.any(name == it.repository || name.starts_with(it.repository + '/'))
	dirty := name in d.dirty
	id := contracts.control_entry(verdict, same, pending == 'off', d.disabled(row),
		pending == 'on' || published, name in d.install, name in failures, dirty)
	if id == 0 { return error('Unknown plugin verdict') }
	kind := ['', 'refused', 'refused_running', 'shadowed', 'off_pending', 'off', 'on_pending',
		'needs_install','failed','changed','loaded'][id]
	mut needs := []string{}
	for required in row.requires {
		if required !in shown || shown[required] { needs << required }
	}
	mut next := ''
	if kind == 'needs_install' { next = if name in d.restart { 'restart' } else { 'apply' } }
	return ControlRow{name, kind, next, kind == 'failed' && dirty, needs}
}

// Use the complete folder list, independently of the visible page. A
// removed plugin can still have outstanding work and no display name.
pub fn control_report(d ControlInput) !ControlReport {
	if d.folders.len > 1024 || d.running.len > 4096 || d.failed.len > 4096
		|| d.dirty.len > 1024 || d.install.len > 1024 || d.restart.len > 1024
		|| d.switches.len > 1024 || d.repositories.len > 1024 || d.updates < 0
		|| d.policy !in ['same','invalid','changed'] {
		return error('Invalid plugin status')
	}
	mut by_path := map[string]string{}
	mut by_name := map[string]string{}
	mut shown := map[string]bool{}
	mut owed := map[string]string{}
	mut failures := map[string]bool{}
	for path in d.failed { failures[path] = true }
	for row in d.folders {
		if row.plugin == '' || row.requires.len > 1024 { return error('Invalid plugin folder') }
		if row.verdict == 'chosen' && row.name != '' {
			by_path[row.plugin] = row.name
			by_name[row.name] = row.plugin
			shown[row.name] = d.disabled(row)
		}
	}
	mut changes := ChangeSet{}
	for path in d.dirty { changes.folder(path, by_path[path], 'files') }
	for path in d.install {
		if path !in d.restart { changes.folder(path, by_path[path], 'install') }
	}
	for item in d.switches {
		if item.name == '' || item.name in owed || item.take !in ['on','off'] {
			return error('Invalid pending switch')
		}
		owed[item.name] = item.take
		if path := by_name[item.name] {
			changes.folder(path, item.name, item.take)
		} else {
			changes.add('name:' + item.name, ApplyChange{kind: 'named', name: item.name,
				why: [item.take]}, item.take)
		}
	}
	for changed in d.repositories {
		mut found := false
		for row in d.folders {
			if row.plugin.all_before('/') == changed.repository {
				changes.folder(row.plugin, by_path[row.plugin], 'source')
				found = true
			}
		}
		if !found {
			changes.add('repository:' + changed.repository, ApplyChange{kind: 'repository',
				repository: changed.repository, source: changed.source}, 'source')
		}
	}
	mut rows := []ControlRow{}
	for folder in d.folders { rows << d.inspect_row(folder, owed, shown, failures)! }
	restart := d.base || d.restart.len > 0 || d.policy == 'changed'
	status := contracts.control_priority(failures.len, d.policy == 'invalid', restart, changes.list.len, d.updates)
	kind := ['none','failed','policy','restart','changed','updates'][status]
	count := [0,failures.len,0,0,changes.list.len,d.updates][status]
	return ControlReport{rows, changes.list, kind, count}
}
