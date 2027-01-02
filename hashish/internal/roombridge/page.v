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
	open         bool
	hidden       bool
	signals_only bool
	preference   string = 'system'
	told         string
	visited      bool
	sequence     i64
	owed         bool
	frames       int
	rendered     bool
	route        bool
	sign_in      bool
	link_base    string
	connection   i64
}

pub struct PageBatch {
pub:
	status     string
	metrics    string
	route      string
	entry      string
	answered   bool // hello, including one with stale metrics
	capability string
	outbound   string // optional appearance reply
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
	s.hidden = false
	s.preference = preference
	s.told = preference
	s.sign_in = false
	s.route = false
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
	if r.kind !in ['hello', 'values'] {
		if contracts.bridge_capability(s.open, s.visited, r.kind in ['pointer', 'download', 'over',
			'drop']) {
			return PageBatch{ status: 'take', capability: r.kind }
		}
		return PageBatch{ status: 'ignore' }
	}
	if !same_base(field(r.msg, 'values'), origin) { return PageBatch{ status: 'report' } }
	hello := r.kind == 'hello'
	apply := contracts.bridge_update(hello, s.visited, s.sequence, r.seq)
	if hello {
		caps := field(r.msg, 'capabilities').as_array().map(it.str())
		s.route = 'route' in caps
		s.sign_in = 'signIn' in caps
		s.visited = true
		s.owed = true
	}
	if contracts.bridge_settle(hello, s.owed, apply, !s.signals_only) { s.frames = 0 }
	// The visit and its capabilities change even on a repeated hello.
	// The high-water mark and last accepted metrics survive an ordinary hide.
	base := str_field(field(r.msg, 'values').as_map(), 'linkBase').trim_right('/')
	if hello || (apply && s.link_base != base) {
		if s.connection == max_i64 {
			l.closed = true
			return error(unavailable)
		}
		s.connection++
	}
	reply := if hello { s.report_preference() } else { '' }
	if !apply { return PageBatch{ status: 'ignore', answered: hello, outbound: reply } }
	s.sequence = r.seq
	if s.signals_only { return PageBatch{ status: 'take', answered: hello, outbound: reply } }
	s.link_base = base
	return PageBatch{ status: 'take', answered: hello, outbound: reply, metrics: encode(field(r.msg, 'values')) }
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
		s.link_base = ''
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

// The embedding origin and link base come from a live handshake, never a
// plugin or a URL. A new hello or a changed prefix retires prior links,
// even when the host subsequently restores the same prefix.
pub fn (p Page) link_base(person string, product string, room string, issued i64) !(string, i64) {
	mut l := p.lease
	l.require()!
	b := l.binding
	s := p.state
	current := s.connection
	if !contracts.page_link_bound(s.open && s.visited && s.route && !s.owed && !s.signals_only, person == b.principal,
		product == b.product, room == b.room, if issued == 0 { current } else { issued }, current) {
		return error(unavailable)
	}
	return s.link_base, current
}
