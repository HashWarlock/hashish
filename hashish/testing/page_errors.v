module testing

import context
import encoding.utf8
import hashish.internal.contracts
import sync

// Feed public fixture messages here, never raw process output. The page
// itself, DOM objects and browser connections stay outside the case.
pub struct PageErrors {
	state &PageState @[required]
}

@[heap]
struct PageState {
	expected bool
	log      ?fn (string)
	allowed  bool
mut:
	gate      &sync.Mutex = sync.new_mutex()
	lines     []string
	crashes   []string
	warnings  []string
	listeners map[i64]CaseWait
	serial    i64
}

struct PageLink {
	page PageErrors
	id   i64
}

pub fn new_page_errors(expected bool, allow_warnings_reason string) PageErrors {
	return PageErrors{ state: &PageState{ expected: expected, allowed: allow_warnings_reason.trim_space() != '' } }
}

// Limit to 200 UTF-16 units without splitting a code point.
fn page_line(s string) string {
	mut units := 0
	mut bytes := 0
	for bytes < s.len {
		r, size := utf8.decode_rune_at(s, bytes)
		if r == 0xfffd && size == 1 { break }
		if r == `\n` { break }
		units += if r > 0xffff { 2 } else { 1 }
		if units > 200 { break }
		bytes += size
	}
	return s[..bytes].clone()
}

pub fn (p PageErrors) report(message string, crash bool) {
	line := page_line(message)
	if record := p.state.log { record(line) }
	mut s := p.state
	s.gate.lock()
	s.lines << line
	if !contracts.wait_crash(crash, s.expected) {
		s.gate.unlock()
		return
	}
	s.crashes << line
	waiters := s.listeners.values()
	s.gate.unlock()
	// Never call into the case with the page lock held.
	for w in waiters { w.page_failed() }
}

pub fn (p PageErrors) warn(message string) {
	p.receive_warning(message, false)
}

// A browser may allow future warnings without changing a sibling page.
fn (p PageErrors) receive_warning(message string, allowed bool) bool {
	mut s := p.state
	stamp := message.all_before(' warning: ')
	// ECMAScript \S rejects the byte order mark and permits U+0085.
	matches := stamp.len > 0 && stamp.len < message.len
		&& !stamp.runes().any(it == 0xfeff || (it != 0x85 && utf8.is_space(it)))
	action := contracts.wait_warning(matches, s.allowed || allowed)
	if action == 0 { return false }
	line := page_line(message)
	s.gate.lock()
	s.warnings << line
	if action == 2 { s.lines << line }
	s.gate.unlock()
	return true
}

pub fn (p PageErrors) warnings() []string {
	mut s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.warnings.clone()
}

pub fn (p PageErrors) check_warnings() ! {
	if !p.state.allowed && p.warnings().len > 0 { return error('Vroom test page warned') }
}

pub fn (p PageErrors) errors() []string {
	mut s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	return s.lines.clone()
}

fn (p PageErrors) description() string {
	lines := p.errors()
	prefix := 'pageStandIns: the page reported '
	if lines.len == 0 { return prefix + 'no error' }
	count := if lines.len == 1 { 'an error' } else { '${lines.len} errors' }
	return prefix + count + ':\n    ' + lines.join('\n    ')
}

// Registration and the initial crash check are atomic with respect to report.
fn (p PageErrors) listen(w CaseWait) (PageLink, bool) {
	mut s := p.state
	s.gate.lock()
	defer { s.gate.unlock() }
	s.serial++
	s.listeners[s.serial] = w
	return PageLink{p, s.serial}, s.crashes.len > 0
}

fn (link PageLink) stop() {
	mut s := link.page.state
	s.gate.lock()
	s.listeners.delete(link.id)
	s.gate.unlock()
}

fn (w CaseWait) page_failed() {
	slot := w.take() or { return }
	mut first := ''
	mut count := 0
	for link in slot.links {
		mut s := link.page.state
		s.gate.lock()
		if count == 0 && s.crashes.len > 0 { first = s.crashes[0] }
		count += s.crashes.len
		s.gate.unlock()
	}
	more := if count > 1 { ' (and ${count - 1} more)' } else { '' }
	slot.cancel(error('pageStandIns: a view crashed (React reported an error), so the wait fails at once: ' + first + more + '\n  ' + slot.what()))
}

// Each case notes a shared page once, regardless of display name.
pub fn (c CaseWaits) use_page(p PageErrors) ! {
	mut b := c.book
	b.gate.lock()
	defer { b.gate.unlock() }
	mut known := false
	for page in b.pages {
		if page.state == p.state {
			known = true
			break
		}
	}
	ok := contracts.wait_admit(b.ended, false, b.slots.len, b.serial) == 1
	action := contracts.wait_note(!b.ended, known, b.pages.len, ok)
	if action == 0 { return }
	if action == 2 { return error('Vroom case page limit reached') }
	mut parent := context.background()
	_, cancel := context.with_cancel_cause(mut parent)
	b.serial++
	b.pages << p
	b.slots[b.serial] = WaitSlot{
		what:   fn [p] () string { return p.description() }
		cancel: cancel
	}
}
