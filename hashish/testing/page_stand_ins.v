module testing

// Single-case fixtures. JSON snapshots avoid retaining caller-owned maps.
// Nothing in a recorded window contacts a browser or opens its URLs.
import context
import hashish.internal.contracts
import hashish.internal.model

pub struct StandInCall {
pub:
	contract string
	method   string
	params   string = '{}'
	args     string = 'null'
}

pub struct StandInCalls {
	answers fn (StandInCall, context.Context) !string @[required]
mut:
	log []StandInCall
}

pub fn stand_in_calls(answers fn (StandInCall, context.Context) !string) StandInCalls {
	return StandInCalls{ answers: answers }
}

pub fn (s StandInCalls) calls() []StandInCall {
	return s.log.clone()
}

pub fn (mut s StandInCalls) record(call StandInCall) {
	s.log << call
}

// A missing answer is different from the explicit JSON value null.
pub fn (s StandInCalls) respond(call StandInCall, ctx context.Context) !string {
	reply := s.answers(call, ctx)!
	if reply == '' {
		return error("stand-ins: no answer for ${call.contract}.${call.method} (pageStandIns' answers gives none)")
	}
	model.parse_json(reply)!
	return reply
}

pub fn (mut s StandInCalls) answer(call StandInCall, ctx context.Context) !string {
	s.record(call)
	return s.respond(call, ctx)!
}

pub struct PageLocation {
pub:
	path          string
	state         string = 'null'
	same_document bool   = true
}

pub struct HistorySlot {
pub:
	location PageLocation
	key      string
	id       string
}

pub struct PageEvent {
pub:
	kind       string
	navigation string
	url        string
	index      int
	key        string
	id         string
	info       string
}

pub struct RecordedWindow {
	dom WindowDOM = WindowDOM{state: &WindowState{}}
mut:
	slots    []HistorySlot
	layers   []&SheetLease
	position int
	ids      i64
	keys     i64
	pending  bool
	target   string
	info     string
	closed   bool
	calls    []string
	events   []PageEvent
}

fn check_location(entry PageLocation) ! {
	if !recorded_page(entry.path) { return error('Invalid test page address') }
	model.parse_json(entry.state)!
}

pub fn recorded_window(start []PageLocation, position int) !RecordedWindow {
	if position < 0 || position >= start.len { return error('Invalid history position') }
	mut w := RecordedWindow{ position: position }
	for entry in start {
		check_location(entry)!
		w.slots << HistorySlot{entry, 'e${w.keys}', 'id${w.ids}'}
		w.ids++
		w.keys++
	}
	return w
}

pub fn (w RecordedWindow) entries() []HistorySlot {
	return w.slots.clone()
}

pub fn (w RecordedWindow) current() !HistorySlot {
	return w.slots[w.position] or { return error('Empty history') }
}

pub fn (w RecordedWindow) calls() []string {
	return w.calls.clone()
}

pub fn (mut w RecordedWindow) drain() []PageEvent {
	out := w.events.clone()
	w.events.clear()
	return out
}

fn (mut w RecordedWindow) emit(kind string, nav string, idx int, entry HistorySlot, info string) {
	w.events << PageEvent{kind, nav, entry.location.path, idx, entry.key, entry.id, info}
}

fn (mut w RecordedWindow) land(nav string, from int, left HistorySlot, pop_only bool) {
	w.release_layers()
	current := w.slots[w.position]
	w.emit('land', nav, w.position, current, '')
	if !pop_only { w.emit('change', nav, from, left, '') }
	if nav == 'traverse' { w.emit('popstate', nav, w.position, current, '') }
}

fn (mut w RecordedWindow) write_entry(nav string, path string, state string) ! {
	if w.closed { return }
	left := w.current()!
	push := nav == 'push'
	entry := PageLocation{
		path:          if path == '' { left.location.path } else { path }
		state:         state
		same_document: push || left.location.same_document
	}
	check_location(entry)!
	w.calls << nav + 'State'
	w.emit('navigate', nav, w.position, left, '')
	prior := w.position
	slot := HistorySlot{entry, if push { 'e${w.keys}' } else { left.key }, 'id${w.ids}'}
	w.ids++
	if push {
		w.keys++
		w.position++
		w.slots.trim(w.position)
		w.slots << slot
	} else {
		w.slots[w.position] = slot
	}
	w.emit('move', nav, w.position, slot, '')
	w.land(nav, if push { prior } else { -1 }, left, false)
}

pub fn (mut w RecordedWindow) push_state(path string, state string) ! {
	w.write_entry('push', path, state)!
}

pub fn (mut w RecordedWindow) replace_state(path string, state string) ! {
	w.write_entry('replace', path, state)!
}

// Schedule one owner traversal. The test chooses when the next turn lands.
pub fn (mut w RecordedWindow) traverse_to(key string, info string) ! {
	if w.closed { return error('AbortError') }
	if w.pending { return error('Traversal pending') }
	w.calls << 'traverseTo ' + key
	w.pending = true
	w.target = key
	w.info = info
}

pub fn (mut w RecordedWindow) turn() ! {
	mut to := -1
	if w.pending {
		for i, slot in w.slots {
			if slot.key == w.target {
				to = i
				break
			}
		}
	}
	action := contracts.page_commit(!w.closed, w.pending, to >= 0)
	w.pending = false
	if action == 0 { return }
	if action == 2 { return error('InvalidStateError') }
	left := w.current()!
	from := w.position
	w.emit('navigate', 'traverse', from, left, w.info)
	w.position = to
	w.emit('move', 'traverse', to, w.slots[to], '')
	w.land('traverse', from, left, false)
}

fn (mut w RecordedWindow) abort() {
	if !w.pending { return }
	w.pending = false
	w.emit('abort', 'traverse', w.position, w.slots[w.position], w.target)
}

pub fn (mut w RecordedWindow) traverse(delta int, pop_only bool) {
	to := contracts.page_destination(!w.closed, w.slots.len, w.position, delta)
	if to < 0 { return }
	w.abort()
	left := w.slots[w.position]
	from := w.position
	w.emit('navigate', 'traverse', from, left, '')
	w.position = to
	w.land('traverse', from, left, pop_only)
}

pub fn (mut w RecordedWindow) update_navigation_state() ! {
	if w.closed { return }
	left := w.current()!
	w.land('', w.position, left, false)
}

pub fn (mut w RecordedWindow) end() {
	w.closed = true
	w.dom.close()
	w.abort()
	w.release_layers()
}
