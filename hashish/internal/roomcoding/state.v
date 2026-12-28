module roomcoding

import encoding.base64
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.durable
import hashish.internal.model
import json2

// File declarations stay with the first prompt. Only a matching upload
// can satisfy a declaration, and its bytes live in this session alone.
pub struct Attachment {
pub:
	name   string
	bytes  int
	digest string
}

pub fn attachment(name string, data []u8) Attachment {
	return Attachment{name, data.len, model.sha(data.bytestr())}
}

pub struct Start {
pub:
	project    string
	revision   int
	prompt     string
	model      string
	folder     string
	restricted bool
	files      []Attachment
}

pub struct Upload {
pub:
	file   Attachment
	status string
}

pub struct View {
pub:
	address Address
	phase   string
	first   string
	files   []Upload
	waiting int
	placed  bool
	count   int
}

struct Message {
	request string
	text    string
}

struct Conversation {
	address  Address
	pin      string
	first    string
	original string
mut:
	turn    durable.EmbeddedTurn
	files   []Upload
	bytes   map[string]string
	waiting []Message
	placed  bool
	retry   bool
	count   int
	reads   []string
}

fn (s Conversation) gate() int {
	return contracts.coding_gate(s.files.len, s.files.filter(it.status == 'ready').len,
		s.files.any(it.status == 'failed'), s.retry)
}

fn (s Conversation) view() View {
	phase := if s.placed {
		['idle', 'model', 'tools'][s.turn.phase()]
	} else if s.gate() == 1 {
		'uploading'
	} else {
		'draft'
	}
	return View{s.address, phase, s.first, s.files.clone(), s.waiting.len, s.placed, s.count}
}

fn valid_prompt(text string) bool {
	return text.len in 1 .. 1025 && utf8.validate_str(text) && text.trim_space() != ''
		&& !text.contains_u8(0) && model.encode(text).len <= 1024
}

fn valid_settings(settings Defaults) bool {
	return settings.folder.len in 1 .. 4097 && (settings.model == '' || label(settings.model))
		&& (settings.opens_with == '' || label(settings.opens_with))
}

fn prepare(files []Attachment) ![]Upload {
	if files.len > 8 { return error(unavailable) }
	mut seen := map[string]bool{}
	mut slots := []Upload{}
	for file in files {
		if !title(file.name) || file.name.contains_any('/\\:') || file.name in ['.', '..']
			|| file.name.to_lower() in seen || file.bytes !in 0 .. 65537 || !model.valid_digest(file.digest) {
			return error(unavailable)
		}
		seen[file.name.to_lower()] = true
		slots << Upload{file, 'pending'}
	}
	return slots
}

fn (mut s Conversation) place() ! {
	if s.placed || s.gate() != 3 { return }
	host := s.turn_host(none)
	s.turn = s.turn.submit(host, s.address.session, s.first)!
	for msg in s.waiting {
		s.turn = s.turn.submit(host, msg.request, msg.text)!
	}
	s.placed = true
	s.waiting = []
}

fn (mut s Conversation) file(e Event) ! {
	index := s.files.map(it.file.name).index(e.name)
	if index < 0 || s.placed || e.data.len > 87384 { return error(unavailable) }
	row := s.files[index]
	failed := e.op == 'failure'
	data := base64.decode(e.data)
	matches := base64.encode(data) == e.data && attachment(e.name, data) == row.file
	if !contracts.coding_upload(true, row.status == 'ready', failed, data.len, matches)
		|| (failed && (e.data != '' || row.status == 'failed')) {
		return error(unavailable)
	}
	s.files = s.files.clone()
	s.files[index] = Upload{row.file, if failed { 'failed' } else { 'ready' }}
	if failed {
		s.retry = true
	} else {
		s.bytes = s.bytes.clone()
		s.bytes[e.name] = e.data
	}
	if e.hold && s.gate() == 3 { s.retry = true }
	s.place()!
}

fn (mut s Conversation) follow(e Event) ! {
	if !valid_prompt(e.data) { return error(unavailable) }
	match contracts.coding_follow(s.placed, s.waiting.len) {
		1 {
			s.waiting = s.waiting.clone()
			s.waiting << Message{e.request, e.data}
		}
		2 { s.turn = s.turn.submit(s.turn_host(none), e.request, e.data)! }
		else { return error(unavailable) }
	}
	s.count++
}

struct Event {
	op            string
	original      string
	request       string
	session       string
	expected      int
	settings      Defaults
	pin           string
	name          string
	private_place bool
	hold          bool
	data          string
	files         []Attachment
	run           i64
	phase         int
}

// Hold is a decision made by the host. A retry must match the user's
// input, even if permission to send has since changed. The Chord receipt
// and journal include the original decision in full.
fn (e Event) intent() string {
	return model.sha(json2.encode(Event{ ...e, hold: false }))
}

struct State {
mut:
	revision int
	project  Project
	pin      string
	sessions map[string]Conversation
	receipts map[string]string
}

fn (s State) get(id string) !Conversation {
	return s.sessions[id] or { return error(unavailable) }
}

fn (mut s State) apply_event(b Binding, e Event) ! {
	if e.op in ['create', 'edit', 'start'] && (!valid_settings(e.settings) || !model.valid_digest(e.pin)) {
		return error(unavailable)
	}
	if e.op == 'create' {
		if s.revision != 1 || e.data != b.manifest || !title(e.name) { return error(unavailable) }
		s.project = Project{e.name, e.private_place, e.settings, 1}
		s.pin = e.pin
		return
	}
	if s.revision <= 1 { return error(unavailable) }
	if e.op == 'edit' {
		if !contracts.coding_edit(s.project.revision, e.expected, true, true) {
			return error(unavailable)
		}
		s.project = Project{ ...s.project, defaults: e.settings, revision: e.expected + 1 }
		s.pin = e.pin
		return
	}
	if e.op == 'start' {
		if !model.valid_digest(e.original) || e.session != e.request || !valid_prompt(e.data) || e.session in s.sessions
			|| e.settings.opens_with != s.project.defaults.opens_with
			|| (e.settings.shared && (!s.project.defaults.shared || s.project.private_project))
			|| (e.settings.folder == s.project.defaults.folder && e.pin != s.pin)
			|| contracts.coding_start(3, s.project.revision == e.expected, e.settings.model != '', true,
				s.sessions.len) != 2 {
			return error(unavailable)
		}
		mut next := Conversation{
			address:  b.address(e.session, e.settings)
			pin:      e.pin
			first:    e.data
			original: e.original
			turn:     durable.embedded_turn()!
			files:    prepare(e.files)!
			count:    1
		}
		if e.hold && next.gate() == 3 { next.retry = true }
		next.place()!
		s.sessions[e.session] = next
		return
	}
	mut session := s.get(e.session)!
	match e.op {
		'send' { session.follow(e)! }
		'upload', 'failure' { session.file(e)! }
		'resume' {
			if !session.retry || session.placed || session.files.any(it.status != 'ready') {
				return error(unavailable)
			}
			session.retry = false
			session.place()!
		}
		'step' {
			if !session.placed || !contracts.coding_publish(true, true, session.pin == e.pin, e.run,
				session.turn.run(), e.phase, session.turn.phase()) {
				return error(unavailable)
			}
			session.reduce_step(e.data)!
		}
		else { return error(unavailable) }
	}
	s.sessions[e.session] = session
}

// Every modification stages a new projection. A refused transaction
// leaves the previous messages, file bytes and receipts untouched.
fn (s State) reduce(b Binding, e Event) !State {
	if s.revision >= 4096 || (e.hold && e.op !in ['start', 'upload']) { return error(unavailable) }
	mut next := State{ ...s, revision: s.revision + 1, sessions: s.sessions.clone(), receipts: s.receipts.clone() }
	if e.op in ['create', 'step'] && e.request != '' { return error(unavailable) }
	if e.op !in ['create', 'step'] {
		if !label(e.request) || e.request in s.receipts { return error(unavailable) }
		next.receipts[e.request] = e.intent()
	}
	next.apply_event(b, e)!
	return next
}
