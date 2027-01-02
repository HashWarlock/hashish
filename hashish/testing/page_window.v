module testing

// Pi testing/page/window.ts (MIT, docs/vroom/PI-LICENSE). A single test
// loop owns these handles. They never install global listeners or evaluate
// selectors. A fixture supplies the selectors an element already matches.
import hashish.internal.contracts

pub struct ElementSize {
pub:
	selector string
	height   int
	width    int
}

pub struct ClientSize {
pub:
	height int
	width  int
}

pub struct WindowEvent {
pub:
	kind       string
	pointer_id int
	bubbles    bool
}

// True stops propagation after the current target's listeners.
pub type WindowListener = fn (WindowEvent) !bool

pub struct WindowOptions {
pub:
	once   bool
	signal ?WindowSignal
}

@[heap]
struct AbortState {
mut:
	aborted bool
	hosts   []&WindowState
}

@[noinit]
pub struct WindowSignal {
	state &AbortState
}

pub fn window_signal() WindowSignal {
	return WindowSignal{ state: &AbortState{} }
}

pub fn (s WindowSignal) aborted() bool {
	return s.state.aborted
}

pub fn (s WindowSignal) abort() {
	mut state := s.state
	if state.aborted { return }
	state.aborted = true
	for mut host in state.hosts {
		host.listeners = host.listeners.filter(!it.uses(s))
		host.signals = host.signals.filter(it.state != state)
	}
	state.hosts = []&WindowState{}
}

@[heap]
struct EventBinding {
	target  i64
	kind    string
	key     string
	listen  WindowListener @[required]
	options WindowOptions
}

fn (b EventBinding) uses(signal WindowSignal) bool {
	if attached := b.options.signal { return attached.state == signal.state }
	return false
}

@[heap]
struct WindowState {
mut:
	closed    bool
	ids       i64
	sizes     []ElementSize
	pointers  map[int]i64
	listeners []&EventBinding
	signals   []WindowSignal
}

@[noinit]
pub struct WindowDOM {
	state &WindowState
}

@[noinit]
pub struct WindowTarget {
	dom WindowDOM
	id  i64
}

pub fn (w RecordedWindow) dom() WindowDOM {
	return w.dom
}

pub fn (d WindowDOM) window() WindowTarget {
	return WindowTarget{d, 0}
}

pub fn (d WindowDOM) document() WindowTarget {
	return WindowTarget{d, -1}
}

pub fn (d WindowDOM) element() !WindowTarget {
	mut state := d.state
	if state.closed || state.ids == max_i64 { return error(page_unavailable) }
	state.ids++
	return WindowTarget{d, state.ids}
}

pub fn (d WindowDOM) set_sizes(sizes []ElementSize) ! {
	mut state := d.state
	if state.closed || sizes.any(it.selector == '' || it.width < 0 || it.height < 0) {
		return error(page_unavailable)
	}
	state.sizes = sizes.clone()
}

// As in the layout-free page host, the first matching rule determines
// both sides. Parent size, scroll position and layout never enter the result.
pub fn (target WindowTarget) client_size(matches []string) ClientSize {
	if target.id > 0 {
		for rule in target.dom.state.sizes {
			if rule.selector in matches { return ClientSize{rule.height, rule.width} }
		}
	}
	return ClientSize{}
}

pub fn (target WindowTarget) has_pointer_capture(id int) bool {
	return target.id > 0 && target.dom.state.pointers[id] == target.id
}

fn (target WindowTarget) change_pointer(id int, terminal bool, take bool) {
	mut state := target.dom.state
	open := !state.closed && (terminal || target.id > 0)
	match contracts.page_pointer_change(open, terminal, take, target.has_pointer_capture(id)) {
		1 { state.pointers[id] = target.id }
		2 { state.pointers.delete(id) }
		else {}
	}
}

pub fn (target WindowTarget) set_pointer_capture(id int) {
	target.change_pointer(id, false, true)
}

pub fn (target WindowTarget) release_pointer_capture(id int) {
	target.change_pointer(id, false, false)
}

pub fn (target WindowTarget) listen(kind string, key string, options WindowOptions, listener WindowListener) ! {
	mut state := target.dom.state
	duplicate := state.listeners.any(it.target == target.id && it.kind == kind && it.key == key)
	valid := kind.len in 1 .. 129 && key.len in 1 .. 129
	aborted := if signal := options.signal { signal.aborted() } else { false }
	match contracts.page_listener_action(!state.closed, valid, aborted, duplicate, state.listeners.len) {
		0 { return }
		1 {}
		else { return error(page_unavailable) }
	}
	if signal := options.signal {
		mut origin := signal.state
		if !origin.hosts.any(it == state) {
			origin.hosts << state
			state.signals << signal
		}
	}
	state.listeners << &EventBinding{target.id, kind, key, listener, options}
}

pub fn (target WindowTarget) remove(kind string, key string) {
	mut state := target.dom.state
	state.listeners = state.listeners.filter(it.target != target.id || it.kind != kind || it.key != key)
}

// Snapshot identities per target, skipping listeners removed or replaced
// before their turn. Remove once callbacks before a nested dispatch.
fn (target WindowTarget) fire(event WindowEvent) !bool {
	mut state := target.dom.state
	pending := state.listeners.filter(it.target == target.id && it.kind == event.kind)
	mut stop := false
	for entry in pending {
		if state.closed { break }
		if !state.listeners.any(it == entry) { continue }
		if entry.options.once { target.remove(entry.kind, entry.key) }
		if entry.listen(event)! { stop = true }
	}
	return stop
}

pub fn (target WindowTarget) dispatch(event WindowEvent) ! {
	if target.dom.state.closed || event.kind == '' { return error(page_unavailable) }
	defer {
		if event.kind in ['pointerup', 'pointercancel'] {
			target.change_pointer(event.pointer_id, true, false)
		}
	}
	stopped := target.fire(event)!
	if stopped || !event.bubbles || target.id == 0 { return }
	if target.id > 0 && target.dom.document().fire(event)! { return }
	target.dom.window().fire(event)!
}

fn (d WindowDOM) close() {
	mut state := d.state
	state.closed = true
	state.listeners = []&EventBinding{}
	state.pointers = map[int]i64{}
	state.sizes = []ElementSize{}
	for signal in state.signals {
		mut origin := signal.state
		origin.hosts = origin.hosts.filter(it != state)
	}
	state.signals = []WindowSignal{}
}
