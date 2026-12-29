module testing

// Pi testing/page/media.ts and web/viewport.ts (MIT, docs/vroom/PI-LICENSE).
// One event loop per test host. Reuse its queries across page lifetimes
// without retaining the previous page's listeners.
import encoding.utf8
import hashish.internal.contracts
import strconv
import strings

pub struct MediaChange {
pub:
	media   string
	matches bool
}

pub type MediaListener = fn (MediaChange)

struct MediaBinding {
	key  string
	call MediaListener @[required]
}

@[heap]
struct MediaHost {
mut:
	view  Viewport
	heard []MediaQuery
}

@[heap]
struct QueryState {
	from  &MediaHost
	query string
mut:
	told      bool
	onchange  ?MediaListener
	listeners []MediaBinding
}

@[noinit]
pub struct MediaQuery {
	state &QueryState
}

@[noinit]
pub struct StandInMedia {
	host   &MediaHost
	narrow MediaQuery
}

pub fn stand_in_media(view Viewport) !StandInMedia {
	if !contracts.browser_start(true, view.width, view.height, true) {
		return error(page_unavailable)
	}
	host := &MediaHost{ view: view }
	return StandInMedia{host, MediaQuery{&QueryState{ from: host, query: '(width < 48rem)' }}}
}

pub fn (m StandInMedia) viewport() Viewport {
	return m.host.view
}

pub fn (m StandInMedia) narrow_query() MediaQuery {
	return m.narrow
}

pub fn (m StandInMedia) match_media(query string) !MediaQuery {
	if query.len > 2048 || !utf8.validate_str(query) || query.contains_u8(0) {
		return error(page_unavailable)
	}
	return MediaQuery{&QueryState{ from: m.host, query: query }}
}

pub fn (m StandInMedia) set_viewport(view Viewport) ! {
	if !contracts.browser_start(true, view.width, view.height, true) {
		return error(page_unavailable)
	}
	mut host := m.host
	host.view = view
	// A callback may register a new query or unsubscribe from a later list.
	heard := host.heard.clone()
	for list in heard {
		mut s := list.state
		current := list.matches()
		if !contracts.media_changed(s.listeners.len > 0, s.told, current) { continue }
		s.told = current
		change := MediaChange{s.query, current}
		if callback := s.onchange { callback(change) }
		listeners := s.listeners.clone()
		for item in listeners { item.call(change) }
	}
}

pub fn (m StandInMedia) end() {
	mut host := m.host
	for list in host.heard {
		mut s := list.state
		// Drop the backing storage as well as its length. A subscription
		// closure may own the entire previous page.
		s.listeners = []MediaBinding{}
		s.onchange = none
	}
	host.heard = []MediaQuery{}
}

pub fn (q MediaQuery) matches() bool {
	return media_answers(q.state.query, q.state.from.view)
}

// A named listener models JS callback identity. Re-registering the same
// key leaves the first callback and its position intact.
pub fn (q MediaQuery) listen(key string, listener MediaListener) ! {
	mut s := q.state
	mut host := s.from
	valid := key.len > 0 && key.len <= 128 && utf8.validate_str(key) && !key.contains_u8(0)
	exists := s.listeners.any(it.key == key)
	match contracts.media_subscribe(valid, exists, s.listeners.len, host.heard.len) {
		0 { return }
		1 {}
		else { return error(page_unavailable) }
	}
	if s.listeners.len == 0 {
		s.told = q.matches()
		host.heard << q
	}
	s.listeners << MediaBinding{key, listener}
}

pub fn (q MediaQuery) remove(key string) {
	mut s := q.state
	for i, item in s.listeners {
		if item.key != key { continue }
		s.listeners.delete(i)
		if s.listeners.len == 0 {
			mut host := s.from
			for j, list in host.heard {
				if list.state == q.state {
					host.heard.delete(j)
					break
				}
			}
		}
		return
	}
}

// This optional hook precedes the snapshot of the change listeners. As
// in Pi, only listen() subscribes a query to the host's update stream.
pub fn (q MediaQuery) on_change(callback ?MediaListener) {
	mut s := q.state
	s.onchange = callback
}

fn media_answers(query string, view Viewport) bool {
	mut normalized := strings.new_builder(query.len)
	mut space := false
	for ch in query.runes() {
		if ch == 0xfeff || (ch != 0x85 && utf8.is_space(ch)) {
			space = true
			continue
		}
		if ch > 127 { return false }
		if space && normalized.len > 0 { normalized.write_u8(32) }
		space = false
		normalized.write_u8(u8(ch))
	}
	for condition in normalized.str().split(' and ') {
		if condition.len < 3 || !condition.starts_with('(') || !condition.ends_with(')')
			|| !media_condition(condition[1..condition.len - 1].trim(' '), view) {
			return false
		}
	}
	return true
}

fn media_condition(body string, view Viewport) bool {
	if body.starts_with('width') {
		rest := body[5..].trim_left(' ')
		for i, op in ['<', '<=', '>', '>='] {
			if !rest.starts_with(op) || (op.len == 1 && rest.starts_with(op + '=')) { continue }
			return media_width(rest[op.len..].trim_left(' '), true, i + 1, view.width)
		}
		return false
	}
	if !body.contains(':') { return false }
	name := body.all_before(':').trim_right(' ')
	value := body.all_after_first(':').trim_left(' ')
	if value == '' || !value.bytes().all(it.is_digit() || (it >= 97 && it <= 122) || it in [
		u8(45),
		46,
	]) {
		return false
	}
	if name == 'min-width' { return media_width(value, false, 4, view.width) }
	if name == 'max-width' { return media_width(value, false, 2, view.width) }
	text := if value.ends_with('rem') && value.len > 3 {
		value[..value.len - 3]
	} else if value.ends_with('px') && value.len > 2 {
		value[..value.len - 2]
	} else {
		value
	}
	return match name {
		'prefers-color-scheme' { text == if view.dark { 'dark' } else { 'light' } }
		'pointer' { text == if view.phone { 'coarse' } else { 'fine' } }
		'hover' { text == if view.phone { 'none' } else { 'hover' } }
		else { false }
	}
}

fn media_width(value string, range bool, op int, width int) bool {
	rem := value.ends_with('rem') && value.len > 3
	pixels := value.ends_with('px') && value.len > 2
	if range && !rem && !pixels { return false }
	number := if rem {
		value[..value.len - 3]
	} else if pixels {
		value[..value.len - 2]
	} else {
		value
	}
	if range && !number.bytes().all(it.is_digit() || it == 46) { return false }
	if number.contains('inf') || number.contains('nan') { return false }
	mut bound := if number.starts_with('0x') || number.starts_with('0b') || number.starts_with('0o') {
		f64(strconv.parse_uint(number, 0, 64) or { return false })
	} else {
		strconv.atof64(number, allow_overflow: true) or { return false }
	}
	if rem { bound *= 16 }
	relation := if width < bound {
		-1
	} else if width > bound {
		1
	} else {
		0
	}
	return contracts.media_compare(op, relation)
}
