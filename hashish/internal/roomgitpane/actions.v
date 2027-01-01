module roomgitpane

import encoding.utf16
import hashish.internal.contracts
import hashish.internal.roomgit

fn (p Pane) expanded(f roomgit.Change, single bool) bool {
	if p.viewed[f.path] { return false }
	return p.opened[f.path] or { contracts.git_expanded(f.additions, f.deletions, single) }
}

fn (p Pane) active(path string) bool {
	items, mode := p.shown()
	return mode in [1, 3] && items.any(it.path == path)
}

fn (p Pane) busy(path string) bool {
	_, folder := p.find(path) or { return true }
	s := p.sections[path]
	return p.waiting(folder) || s.read != 0 || s.generation != p.generation || s.failed != '' || s.held
}

fn (mut p Pane) schedule() {
	if p.loading || p.failure != '' { return }
	items, mode := p.shown()
	if mode !in [1, 3] { return }
	mut active := 0
	for _, c in p.pending { if c.method == 'patch' { active++ } }
	for f in items {
		if active >= 4 { break }
		path := f.path
		if !p.visible[path] || !p.expanded(f, mode == 3) || f.binary { continue }
		_, folder := p.find(path) or { continue }
		if p.waiting(folder) { continue }
		mut section := p.sections[path] or { Section{} }
		if section.generation == p.generation { continue }
		section.read = p.send(Call{ method: 'patch', path: path, previous: f.previous, full: section.full })
		section.generation = p.generation
		section.failed = ''
		p.sections[path] = section
		active++
	}
}

fn (mut p Pane) receive_patch(c Call, e Event) ! {
	mut section := p.sections[c.path] or { return }
	if !contracts.git_accept_event(p.generation, c.generation, section.read, e.id) { return }
	section.read = 0
	section.failed = e.failed
	section.cut = e.patch.cut
	if e.patch.text.len > 1048576 { return error(invalid) }
	section.held = e.patch.text.len > 262144 && utf16.encode(e.patch.text).len > 262144
	// Allow a partial display. Draft delivery still requires a complete patch.
	section.patch = roomgit.Patch{ text: e.patch.text }.review() or {
		section.failed = 'Patch unavailable'
		roomgit.ReviewPatch{}
	}
	section.mode_only = section.patch.rows.len == 0 && section.failed == ''
	p.sections[c.path] = section
	p.reconcile(c.path)
}

fn (p Pane) offer(f roomgit.Change) bool {
	s := p.sections[f.path]
	return contracts.git_context_offer(f.status == 'modified', f.status == 'renamed', f.binary,
		s.generation == p.generation && s.mode_only)
}

fn (mut p Pane) file_event(e Event) {
	f, folder := p.find(e.path) or { return }
	if p.waiting(folder) { return }
	if e.op == 'pick' {
		p.selected = e.path
		p.navigating = false
		p.opened[e.path] = true
		p.viewed[e.path] = false
		p.jump = e.path
		return
	}
	if !p.active(e.path) { return }
	mut section := p.sections[e.path] or { Section{} }
	match e.op {
		'visible' { p.visible[e.path] = true }
		'viewed' { p.viewed[e.path] = !p.viewed[e.path] }
		'expand' {
			_, mode := p.shown()
			p.opened[e.path] = !p.expanded(f, mode == 3)
			p.viewed[e.path] = false
		}
		'whole' {
			if !p.offer(f) || section.read > 0 { return }
			section.full = !section.full
			section.generation = 0
			p.sections[e.path] = section
		}
		'reveal' {
			section.held = false
			p.sections[e.path] = section
		}
		else {}
	}
}

fn (mut p Pane) toggle(path string) {
	if path == '' || p.loading { return }
	for folder, batch in p.listings {
		if !batch.folders.any(it.path == path) || p.waiting(folder) { continue }
		opening := !p.open_folders[path]
		p.open_folders[path] = opening
		if opening && path !in p.listings { p.open_folder(path) }
		return
	}
}

// Callers supply events from controls in the current frame. Responses
// carry the request id. Render first, then dispatch the returned calls.
pub fn (mut p Pane) update(e Event) !Frame {
	if p.serial > 2000000000 || p.generation > 2000000000 { return error(invalid) }
	p.focus = ''
	p.jump = ''
	match e.op {
		'result' { p.receive(e)! }
		'refresh' { p.start(true) }
		'layout' {
			if e.key in ['unified', 'split'] { p.layout = e.key }
		}
		'commits' { p.all_commits = true }
		'scope' {
			if p.working() && p.stack.revisions.len > 1 && e.key in ['branch', 'uncommitted'] {
				p.branch = e.key == 'branch'
				p.first, p.last = '', ''
				p.start(false)
			}
		}
		'revision' {
			if e.key == '' || p.stack.revisions.any(it.revision == e.key) {
				if !e.shift || p.first == '' || e.key == '' { p.first = e.key }
				p.last = e.key
				p.start(false)
			}
		}
		'folder' { p.toggle(e.path) }
		'navigate' { p.navigating = !p.navigating }
		'all' { p.selected = '' }
		'visible', 'pick', 'viewed', 'expand', 'whole', 'reveal' { p.file_event(e) }
		'line', 'edit', 'reply' { p.edit(e) }
		'type', 'save', 'cancel' { p.change(e) }
		'close' { p.clear_reads('') }
		else { return error(invalid) }
	}
	p.schedule()
	frame := Frame{p.render()!, p.outbox.clone(), p.focus, p.jump}
	p.outbox.clear()
	return frame
}
