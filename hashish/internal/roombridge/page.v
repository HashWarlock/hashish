module roombridge

// Page handshake based on Pi's handshake.ts (MIT, docs/vroom/PI-LICENSE).
// The embedder supplies first content and each subsequent frame tick.
import encoding.utf8
import hashish.internal.contracts
import hashish.internal.model { encode, field, str_field }
import json2

@[noinit]
pub struct Page {
	lease &Lease
	state &PageState
}

struct PageState {
mut:
	open     bool
	visited  bool
	sequence i64
	owed     bool
	frames   int
	rendered bool
	route    bool
	sign_in  bool
}

pub struct PageBatch {
pub:
	status  string
	metrics string
	route   string
	entry   string
}

pub fn new_page(binding Binding) !Page {
	return Page{lease(binding)!, &PageState{}}
}

pub fn (p Page) arrive(preference string) !string {
	mut l := p.lease
	l.require()!
	mut s := p.state
	if s.open || !appearance(preference) { return error(unavailable) }
	s.open = true
	return framed('{"version":1,"kind":"hello","appearance":"${preference}"}')
}

pub fn (p Page) receive(origin string, parent bool, raw string) !PageBatch {
	mut l := p.lease
	l.require()!
	mut s := p.state
	r := envelope(raw, false, s.open, !l.closed, origin == l.binding.origin, parent)
	if r.status != 'take' { return PageBatch{ status: r.status } }
	if r.kind == 'navigate' && s.visited && s.route {
		key := str_field(r.msg, 'key')
		if !restorable(key) { return PageBatch{ status: 'report' } }
		return PageBatch{ status: 'take', route: key, entry: str_field(r.msg, 'entry') }
	}
	if r.kind !in ['hello', 'values'] { return PageBatch{ status: 'ignore' } }
	if !same_base(field(r.msg, 'values'), origin) { return PageBatch{ status: 'report' } }
	hello := r.kind == 'hello'
	apply := contracts.bridge_update(hello, s.visited, s.sequence, r.seq)
	if hello {
		caps := field(r.msg, 'capabilities').as_array().map(it.str())
		s.route = 'route' in caps
		s.sign_in = 'signIn' in caps
		s.visited = true
		s.owed = true
		s.frames = 0
	}
	if !apply { return PageBatch{ status: 'ignore' } }
	s.sequence = r.seq
	if s.owed { s.frames = 0 }
	return PageBatch{ status: 'take', metrics: encode(field(r.msg, 'values')) }
}

// One call per frame. New values restart a pending two-frame wait.
pub fn (p Page) frame(rendered bool) !string {
	mut l := p.lease
	l.require()!
	mut s := p.state
	if !s.open { return '' }
	s.rendered = s.rendered || rendered
	if s.owed && s.frames < 2 { s.frames++ }
	if !contracts.bridge_ready(s.visited, s.open, s.rendered, s.owed, s.frames, s.sequence) {
		return ''
	}
	s.owed = false
	return framed('{"version":1,"kind":"ready","sequence":${s.sequence}}')
}

pub fn (p Page) route(key string, title string, entry string) !string {
	mut l := p.lease
	l.require()!
	s := p.state
	if !s.open || !s.visited || !s.route || !restorable(key) || entry !in ['push', 'replace'] || !utf8.validate_str(title) || !text(json2.Any(title), 0, 256) {
		return error(unavailable)
	}
	return framed('{"version":1,"kind":"route","key":' + encode(key) + ',"title":' + encode(title) + ',"entry":"' + entry + '"}')
}

pub fn (p Page) leave(signed_out bool) !string {
	mut l := p.lease
	l.require()!
	mut s := p.state
	if !s.open { return '' }
	s.open = false
	s.owed = false
	s.visited = false
	if signed_out {
		l.closed = true
		if s.sign_in && s.sequence > 0 {
			return framed('{"version":1,"kind":"signedOut","sequence":${s.sequence}}')
		}
	}
	return framed('{"version":1,"kind":"bye"}')
}

pub fn (p Page) close() {
	mut l := p.lease
	l.closed = true
}
