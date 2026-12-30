module roombridge

// Pi's page handshake (MIT, docs/vroom/PI-LICENSE). The owner loop
// attaches pageshow/pagehide and transports the returned frames.
import hashish.internal.contracts

// A minimal page acknowledges the latest number without applying any
// layout values. It never exposes an embedding prefix.
pub fn new_signal_page(binding Binding) !Page {
	return Page{lease(binding)!, &PageState{ signals_only: true }}
}

fn (mut s PageState) report_preference() string {
	if !contracts.bridge_preference(s.open, s.visited, s.preference != s.told) { return '' }
	s.told = s.preference
	return framed('{"version":1,"kind":"appearance","preference":"' + s.preference + '"}')
}

pub fn (p Page) set_appearance(preference string) !string {
	mut l := p.lease
	l.require()!
	if !appearance(preference) { return error(unavailable) }
	mut s := p.state
	s.preference = preference
	return s.report_preference()
}

// A cached document retains its paint, sequence and last accepted
// metrics. Hidden visits issue no actions, links or ready messages.
pub fn (p Page) hide() ! {
	mut l := p.lease
	l.require()!
	mut s := p.state
	if !s.open { return error(unavailable) }
	s.open = false
	s.visited = false
	s.owed = false
	s.hidden = true
}

pub fn (p Page) restore() !string {
	if !p.state.hidden { return error(unavailable) }
	return p.arrive(p.state.preference)
}

// No event from this document may be used again after stop.
pub fn (p Page) stop() !string {
	mut l := p.lease
	if l.closed { return '' }
	l.require()!
	mut s := p.state
	s.open = false
	s.owed = false
	s.hidden = false
	s.visited = false
	s.link_base = ''
	l.closed = true
	return framed('{"version":1,"kind":"bye"}')
}
