module roomgitpane

// Pi Changes pane (MIT, docs/vroom/PI-LICENSE). The native host owns
// admission and executes requests. This controller never opens a path.
import hashish.internal.contracts
import hashish.internal.roomgit

const invalid = 'Invalid Git pane update'

pub struct Note {
pub:
	id     string
	parent string
	body   string
	path   string
	mine   bool
}

pub struct Event {
pub:
	op     string
	path   string
	key    string
	value  string
	shift  bool
	id     int
	stack  roomgit.Stack
	files  roomgit.Files
	patch  roomgit.Patch
	notes  []Note
	failed string
}

pub struct Call {
pub:
	id         int
	generation int
	method     string
	range      roomgit.Range
	folder     string
	path       string
	previous   string
	full       bool
	comment    string
	side       string
	line       int
	end_line   int
	quote      []string
	body       string
	form       int
}

pub struct Frame {
pub:
	markup string
	calls  []Call
	focus  string
	jump   string
}

struct Section {
mut:
	read       int
	generation int
	full       bool
	held       bool
	cut        bool
	mode_only  bool
	failed     string
	patch      roomgit.ReviewPatch
}

@[noinit]
pub struct Pane {
mut:
	stack         roomgit.Stack
	span          roomgit.Range
	notes         []Note
	layout        string = 'unified'
	branch        bool
	all_commits   bool
	first         string
	last          string
	generation    int
	serial        int
	pending       map[int]Call
	outbox        []Call
	loading       bool
	switched      bool
	failure       string
	listings      map[string]roomgit.Files
	folder_reads  map[string]int
	folder_errors map[string]string
	open_folders  map[string]bool
	selected      string
	navigating    bool = true
	opened        map[string]bool
	viewed        map[string]bool
	sections      map[string]Section
	visible       map[string]bool
	forms         []Form
	focus         string
	jump          string
}

pub fn create() Pane {
	return Pane{}
}

fn (mut p Pane) send(c Call) int {
	p.serial++
	req := Call{ ...c, id: p.serial, generation: p.generation, range: p.span }
	p.pending[req.id] = req
	p.outbox << req
	return req.id
}

fn (p Pane) working() bool {
	return p.stack.revisions.len > 0 && p.stack.revisions[0].kind == 'working'
}

fn (p Pane) range() roomgit.Range {
	ids := p.stack.revisions.map(it.revision)
	if ids.len == 0 { return roomgit.Range{} }
	mut a, mut b := ids.index(p.first), ids.index(p.last)
	if p.working() && (!p.branch || ids.len == 1) {
		a, b = 0, 0
	} else if a < 0 || b < 0 {
		a, b = ids.len - 1, 0
	}
	return roomgit.Range{p.stack.review, ids[int_max(a, b)], ids[int_min(a, b)]}
}

fn (mut p Pane) start(refresh bool) {
	p.generation++
	p.loading = true
	p.failure = ''
	p.folder_reads.clear()
	for id, old in p.pending.clone() {
		if old.form == 0 { p.pending.delete(id) }
	}
	if refresh {
		p.send(Call{ method: 'stack' })
	} else {
		p.read_root()
	}
}

fn (mut p Pane) reset_selection() {
	p.selected = ''
	p.navigating = true
	p.open_folders.clear()
	p.viewed.clear()
	p.opened.clear()
	p.switched = true
}

fn (mut p Pane) read_root() {
	selected := p.range()
	if p.span.from != selected.from || p.span.to != selected.to { p.reset_selection() }
	p.span = selected
	if selected.from == '' {
		p.listings.clear()
		p.sections.clear()
		p.forms.clear()
		p.loading = false
		p.switched = false
		return
	}
	p.folder_reads[''] = p.send(Call{ method: 'files' })
}

fn (p Pane) find(path string) ?(roomgit.Change, string) {
	mut folder := ''
	for _ in 0 .. 65 {
		batch := p.listings[folder] or { return none }
		for item in batch.files {
			if item.path == path { return item, folder }
		}
		mut child := ''
		for f in batch.folders {
			if path.starts_with(f.path + '/') {
				child = f.path
				break
			}
		}
		if child == '' { return none }
		folder = child
	}
	return none
}

fn (p Pane) waiting(folder string) bool {
	if p.loading { return true }
	for name, _ in p.folder_reads {
		if folder == name || folder.starts_with(name + '/') { return true }
	}
	return false
}

fn (p Pane) shown() ([]roomgit.Change, int) {
	batch := p.listings[''] or { return []roomgit.Change{}, 0 }
	if item, folder := p.find(p.selected) {
		mode := contracts.git_visible_mode(batch.files.len, true, folder != '', !p.switched)
		if mode == 3 { return [item], mode }
	}
	return batch.files, contracts.git_visible_mode(batch.files.len, false, false, true)
}

fn (mut p Pane) open_folder(path string) {
	if path in p.folder_reads { return }
	p.folder_errors.delete(path)
	p.folder_reads[path] = p.send(Call{ method: 'files', folder: path })
}

fn (mut p Pane) receive_files(folder string, e Event) ! {
	p.folder_reads.delete(folder)
	if e.failed != '' {
		if folder == '' {
			p.clear_reads(e.failed)
			return
		}
		p.folder_errors[folder] = e.failed
		p.listings.delete(folder)
		if p.selected.starts_with(folder + '/') {
			p.selected = ''
			p.navigating = true
		}
		return
	}
	e.files.tree(folder)!
	if e.files.files.any(it.additions < 0 || it.deletions < 0) { return error(invalid) }
	if folder == '' {
		p.loading = false
		p.folder_errors.clear()
		if p.switched {
			p.listings.clear()
			p.switched = false
		}
	}
	p.listings[folder] = e.files
	for f in e.files.folders {
		if p.open_folders[f.path] || p.selected.starts_with(f.path + '/') { p.open_folder(f.path) }
	}
	if p.selected != '' && (folder == '' || p.selected.starts_with(folder + '/'))
		&& !e.files.files.any(it.path == p.selected) && !e.files.folders.any(p.selected.starts_with(it.path + '/')) {
		p.selected = ''
		p.navigating = true
	}
}

fn (mut p Pane) clear_reads(message string) {
	p.failure = message
	p.stack = roomgit.Stack{}
	p.span = roomgit.Range{}
	p.first, p.last = '', ''
	p.folder_reads.clear()
	p.folder_errors.clear()
	p.outbox.clear()
	p.loading = false
	p.listings.clear()
	p.sections.clear()
	p.forms.clear()
	p.notes.clear()
	p.visible.clear()
	p.pending.clear()
	p.reset_selection()
}

fn (mut p Pane) receive(e Event) ! {
	c := p.pending[e.id] or { return }
	p.pending.delete(e.id)
	if c.form > 0 {
		p.saved(c, e.failed)
		return
	}
	if c.generation != p.generation { return }
	match c.method {
		'stack' {
			if e.failed != '' {
				p.clear_reads(e.failed)
				return
			}
			if e.stack.revisions.len > 201 || e.stack.root == '' || e.notes.len > 3000
				|| e.stack.revisions.any(it.revision == '' || it.revision.len > 200) {
				return error(invalid)
			}
			if p.stack.root != '' && p.stack.root != e.stack.root { p.clear_reads('') }
			p.stack = e.stack
			p.notes = e.notes.clone()
			p.read_root()
		}
		'files' {
			if contracts.git_accept_event(p.generation, c.generation, p.folder_reads[c.folder], e.id) {
				p.receive_files(c.folder, e)!
			}
		}
		'patch' { p.receive_patch(c, e)! }
		else { return error(invalid) }
	}
}
