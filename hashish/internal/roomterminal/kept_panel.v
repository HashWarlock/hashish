module roomterminal

// Pi machine-terminals-part.tsx and location-words.ts (MIT, docs/vroom/PI-LICENSE).
// The host owns one panel per reader and machine. A row ID is an opaque,
// non-secret local reference. Machine handles stay in the trusted host.
import hashish.internal.chord
import hashish.internal.contracts
import rand

pub struct KeptProgram {
pub:
	id           string
	name         string
	number       int
	session      string
	session_name string
	archived     bool
	folder       string
	started      i64
	exit_code    ?int
}

pub struct KeptSnapshot {
pub:
	machine  string
	epoch    i64
	editable bool
	home     string
	programs []KeptProgram
}

pub struct KeptItem {
pub:
	id      string
	group   string
	name    string
	session string
	label   string
	full    string
	state   string
	kill    string
}

pub struct KeptView {
pub:
	heading     string
	empty       string
	sessions    string
	lost        string
	action      string
	items       []KeptItem
	asking      string
	ticket      string
	title       string
	explanation string
}

struct KeptRequest {
	id      string
	machine string
	session string
	started i64
	epoch   i64
	ticket  string
}

pub struct KeptPanel {
mut:
	request KeptRequest
}

fn place_parts(path string) (string, []string) {
	if path == '' { return '', []string{} }
	posix := path.starts_with('/')
	normalized := if posix { path } else { path.replace('\\', '/') }
	unc := !posix && normalized.starts_with('//')
	mut root := if posix { '/' } else { normalized.all_before('/') }
	mut names := []string{}
	for part in normalized.split('/') {
		if part in ['', '.'] { continue }
		if part == '..' {
			if names.len > 0 { names.pop() }
		} else {
			names << part
		}
	}
	if !posix {
		cut := if unc { 2 } else { 1 }
		if names.len < cut { return '', []string{} }
		if unc { root = '//' + names[..cut].join('/') }
		names = names[cut..].clone()
	}
	return root, names
}

fn kept_place(folder string, home string) (string, string) {
	root, names := place_parts(folder)
	base, outer := place_parts(home)
	sep := if folder.starts_with('/') { '/' } else { '\\' }
	below := base == root && outer.len > 0 && names.len >= outer.len && names[..outer.len] == outer
	parts := if below { names[outer.len..] } else { names }
	full := if !below {
		folder
	} else if parts.len == 0 {
		'~'
	} else {
		'~' + sep + parts.join(sep)
	}
	if parts.len <= 2 { return full, full }
	prefix := if below { '~' + sep } else { '' }
	return prefix + '…' + sep + parts[parts.len - 2..].join(sep), full
}

fn (s KeptSnapshot) resolve(id string) !KeptProgram {
	if s.epoch < 1 || s.machine == '' || !safe_label(s.machine, 256) || s.programs.len > 32768
		|| (s.home != '' && !valid_location(s.machine, s.home)) {
		return error(store_refused)
	}
	mut seen := map[string]bool{}
	mut picked := KeptProgram{}
	for r in s.programs {
		if !valid_terminal_id(r.id) || r.id in seen || !safe_label(r.name, 512) || r.started < 0
			|| r.number < 0 || !safe_label(r.session, 256) || !safe_label(r.session_name, 512)
			|| (r.folder != '' && !valid_location(s.machine, r.folder)) {
			return error(store_refused)
		}
		seen[r.id] = true
		if r.id == id { picked = r }
	}
	if picked.id != id { return error(store_refused) }
	return picked
}

fn (q KeptRequest) accepts(s KeptSnapshot, r KeptProgram, ticket string) bool {
	return contracts.kept_confirm(s.editable, s.machine == q.machine && r.session == q.session
		&& r.id == q.id, ticket != '' && ticket == q.ticket, q.epoch, s.epoch, q.started, r.started)
}

pub fn (mut p KeptPanel) ask_kept(s KeptSnapshot, id string) ! {
	p.cancel_kept()
	r := s.resolve(id)!
	if !s.editable || id == '' { return error(store_refused) }
	p.request = KeptRequest{id, s.machine, r.session, r.started, s.epoch, rand.uuid_v4()}
}

pub fn (mut p KeptPanel) cancel_kept() {
	p.request = KeptRequest{}
}

// Resolve the pending question against a fresh authorized listing, once.
// Call the device only after this succeeds. It must still verify access.
pub fn (mut p KeptPanel) confirm_kept(ticket string, s KeptSnapshot) !string {
	defer { p.cancel_kept() }
	r := s.resolve(p.request.id)!
	if !p.request.accepts(s, r, ticket) { return error(store_refused) }
	return r.id
}

fn kept_name(t TerminalMessages, r KeptProgram) !string {
	if r.number > 0 {
		if r.name != '' { return t.text('numbered', r.name, r.number.str())! }
		return t.text('untitled', r.number.str())!
	}
	if r.name == '' { return t.text('keptUnnamed')! }
	return r.name
}

fn kept_item(s KeptSnapshot, t TerminalMessages, r KeptProgram) !KeptItem {
	name := kept_name(t, r)!
	kind := contracts.kept_session(r.session != '', !r.archived, r.session_name != '')
	label := match kind {
		1 { r.session_name }
		2 { t.text('keptHiddenSession')! }
		3 { t.text('keptArchived', t.text('keptHiddenSession')!)! }
		else { '' }
	}
	state := if code := r.exit_code {
		t.text('exitedShort', code.str())!
	} else {
		t.text('keptSince', chord.format_time(t.locale, r.started)!)!
	}
	short, full := kept_place(r.folder, s.home)
	return KeptItem{
		id:      r.id
		group:   if kind == 0 { 'lost' } else { 'session' }
		name:    name
		session: if kind == 1 { r.session } else { '' }
		label:   label
		full:    full
		state:   if short == '' { state } else { t.text('keptWhere', short, state)! }
		kill:    if s.editable { t.text('killKept', name)! } else { '' }
	}
}

pub fn (mut p KeptPanel) kept_view(s KeptSnapshot, t TerminalMessages) !KeptView {
	q := p.request
	p.cancel_kept()
	s.resolve('')!
	mut items := []KeptItem{}
	mut title := ''
	mut detail := ''
	for owned in [true, false] {
		for r in s.programs {
			if owned != (r.session != '') { continue }
			item := kept_item(s, t, r)!
			items << item
			if r.id == q.id && q.accepts(s, r, q.ticket) {
				title = t.text('killKeptTitle', item.name)!
				detail = if item.session != '' {
					t.text('killKeptSession', item.label)!
				} else {
					t.text('killKeptText')!
				}
			}
		}
	}
	if title != '' { p.request = q }
	return KeptView{
		heading:     t.text('terminals')!
		empty:       if items.len == 0 { t.text('noKept')! } else { '' }
		sessions:    t.text('keptInSessions')!
		lost:        t.text('keptLost')!
		action:      t.text('killAct')!
		items:       items
		asking:      p.request.id
		ticket:      p.request.ticket
		title:       title
		explanation: detail
	}
}
